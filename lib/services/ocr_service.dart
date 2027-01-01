import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/capture_item.dart';
import 'capture_files.dart';
import 'export_service.dart';

typedef ProcessRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments, {
  Map<String, String>? environment,
});

class OcrService {
  OcrService._();
  static final OcrService instance = OcrService._();

  static const MethodChannel _channel = MethodChannel('snap_craft/ocr');
  static const String _windowsImagePathEnv = 'SNAPCRAFT_OCR_IMAGE_PATH';

  @visibleForTesting
  static String normalizeWindowsPath(String filePath) =>
      filePath.replaceAll('/', '\\');

  @visibleForTesting
  static String buildWindowsOcrScript() {
    return '''
\$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
\$imagePath = \$env:$_windowsImagePathEnv
if ([string]::IsNullOrWhiteSpace(\$imagePath)) {
  throw 'OCR image path environment variable is missing.'
}
Add-Type -AssemblyName System.Runtime.WindowsRuntime
\$asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
  \$_.Name -eq 'AsTask' -and \$_.GetParameters().Count -eq 1 -and \$_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
})[0]
function Await(\$WinRtTask, \$ResultType) {
  \$asTask = \$asTaskGeneric.MakeGenericMethod(\$ResultType)
  \$netTask = \$asTask.Invoke(\$null, @(\$WinRtTask))
  if (-not \$netTask.Wait(30000)) {
    throw 'Windows OCR timed out.'
  }
  \$netTask.Result
}
\$null = [Windows.Storage.StorageFile,Windows.Storage,ContentType=WindowsRuntime]
\$null = [Windows.Graphics.Imaging.BitmapDecoder,Windows.Graphics.Imaging,ContentType=WindowsRuntime]
\$null = [Windows.Media.Ocr.OcrEngine,Windows.Media.Ocr,ContentType=WindowsRuntime]
\$file = Await ([Windows.Storage.StorageFile]::GetFileFromPathAsync(\$imagePath)) ([Windows.Storage.StorageFile])
\$stream = Await (\$file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
\$bitmap = \$null
try {
  \$decoder = Await ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync(\$stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
  \$bitmap = Await (\$decoder.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])
  \$engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
  if (\$null -eq \$engine) {
    throw 'No OCR language pack available for user profile languages.'
  }
  \$ocrResult = Await (\$engine.RecognizeAsync(\$bitmap)) ([Windows.Media.Ocr.OcrResult])
  (\$ocrResult.Lines | ForEach-Object { \$_.Text }) -join "`n"
} finally {
  if (\$null -ne \$bitmap) { \$bitmap.Dispose() }
  if (\$null -ne \$stream) { \$stream.Dispose() }
}
''';
  }

  /// macOS/Windows 네이티브 OCR을 호출해 지정한 이미지 파일에서 텍스트를 추출합니다.
  Future<String?> extractTextFromPath(String filePath) async {
    if (Platform.isMacOS) {
      try {
        final text = await _channel.invokeMethod<String>('recognizeText', {
          'path': filePath,
        });
        return text?.trim();
      } on PlatformException catch (e) {
        throw StateError('텍스트 추출 실패: ${e.message ?? e.code}');
      }
    }

    if (Platform.isWindows) {
      return extractWindowsTextWithChannelOrFallback(
        filePath,
        runProcess: Process.run,
      );
    }

    throw UnsupportedError('화면 텍스트 추출(로컬 OCR)은 macOS 및 Windows에서 지원됩니다.');
  }

  /// Windows에서 네이티브 WinRT OCR 채널(`snap_craft/ocr`)을 우선 호출하고,
  /// 채널 미구현(`MissingPluginException`) 환경에서는 PowerShell 스크립트로 폴백합니다.
  @visibleForTesting
  Future<String?> extractWindowsTextWithChannelOrFallback(
    String filePath, {
    ProcessRunner? runProcess,
  }) async {
    final normalizedPath = normalizeWindowsPath(filePath);
    try {
      final text = await _channel.invokeMethod<String>('recognizeText', {
        'path': normalizedPath,
      });
      return text?.trim();
    } on PlatformException catch (e) {
      throw StateError('텍스트 추출 실패: ${e.message ?? e.code}');
    } on MissingPluginException {
      return extractWindowsTextWithRunner(filePath, runProcess ?? Process.run);
    }
  }

  @visibleForTesting
  Future<String?> extractWindowsTextWithRunner(
    String filePath,
    ProcessRunner runProcess, {
    Duration timeout = const Duration(seconds: 35),
  }) async {
    final normalizedPath = normalizeWindowsPath(filePath);
    final script = buildWindowsOcrScript();
    final result =
        await runProcess(
          'powershell.exe',
          [
            '-NoProfile',
            '-NonInteractive',
            '-ExecutionPolicy',
            'Bypass',
            '-Command',
            script,
          ],
          environment: {_windowsImagePathEnv: normalizedPath},
        ).timeout(
          timeout,
          onTimeout: () => throw StateError('Windows OCR 실행 시간이 초과되었습니다.'),
        );
    if (result.exitCode != 0) {
      final err = (result.stderr ?? '').toString().trim();
      throw StateError(
        err.isEmpty ? 'Windows OCR 실행 실패 (exitCode: ${result.exitCode})' : err,
      );
    }
    return (result.stdout ?? '').toString().trim();
  }

  /// `CaptureItem`(현재 편집된 마크업 포함)에서 텍스트를 추출합니다.
  /// 주석이 그려져 있거나 원본 파일이 삭제될 수 있는 경우 임시 스냅샷 PNG를 만들어 분석한 뒤 `finally`에서 삭제합니다.
  Future<String?> recognizeText(CaptureItem item) async {
    String imagePathToUse = item.effectiveFilePath;
    File? tempOcrFile;

    try {
      final ocrDir = await CaptureFiles.ensureOcrDir();
      final sep = Platform.pathSeparator;
      if (item.annotations.isNotEmpty) {
        final pngBytes = await ExportService.instance.renderAnnotatedPng(item);
        tempOcrFile = File(
          '${ocrDir.path}${sep}snap_ocr_${DateTime.now().microsecondsSinceEpoch}.png',
        );
        await tempOcrFile.writeAsBytes(pngBytes, flush: true);
        imagePathToUse = tempOcrFile.path;
      } else if (item.hasOriginalBytesInMemory) {
        // 원본 항목이 OCR 도중 삭제/크롭되더라도 안전하게 읽을 수 있도록 스냅샷을 사용한다.
        tempOcrFile = File(
          '${ocrDir.path}${sep}snap_ocr_${DateTime.now().microsecondsSinceEpoch}.png',
        );
        await tempOcrFile.writeAsBytes(item.originalBytes, flush: true);
        imagePathToUse = tempOcrFile.path;
      } else {
        final sourceFile = File(item.effectiveFilePath);
        if (await sourceFile.exists()) {
          tempOcrFile = File(
            '${ocrDir.path}${sep}snap_ocr_${DateTime.now().microsecondsSinceEpoch}.png',
          );
          await tempOcrFile.writeAsBytes(
            await sourceFile.readAsBytes(),
            flush: true,
          );
          imagePathToUse = tempOcrFile.path;
        }
      }

      return await extractTextFromPath(imagePathToUse);
    } finally {
      if (tempOcrFile != null && await tempOcrFile.exists()) {
        try {
          await tempOcrFile.delete();
        } catch (_) {}
      }
    }
  }
}
