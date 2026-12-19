import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:screen_capturer/screen_capturer.dart';
import 'package:window_manager/window_manager.dart';

import '../models/capture_item.dart';
import 'capture_files.dart';
import 'export_service.dart';
import 'windows_region_capture.dart';

/// 화면 캡처 실행, 외부 이미지 열기, 클립보드 바이트 불러오기를 담당하는 서비스
class CaptureService {
  CaptureService._();
  static final CaptureService instance = CaptureService._();

  static const MethodChannel _windowsCaptureChannel = MethodChannel(
    'snap_craft/windows_capture',
  );

  bool _isCapturing = false;
  bool get isCapturing => _isCapturing;

  /// macOS 화면 기록 권한 설정 창 수동 열기
  Future<void> openMacScreenRecordingSettings() async {
    if (!Platform.isMacOS) return;
    try {
      await screenCapturer.requestAccess(onlyOpenPrefPane: true);
    } catch (_) {}
  }

  /// 외부 이미지 파일에서 CaptureItem 생성
  Future<CaptureItem?> createFromFile(String sourcePath) async {
    final sourceFile = File(sourcePath);
    if (!await sourceFile.exists()) return null;
    final bytes = await sourceFile.readAsBytes();
    return createFromBytes(bytes, prefix: 'import');
  }

  /// 바이트 데이터(클립보드/파일)로부터 PNG 정규화된 CaptureItem 생성
  Future<CaptureItem?> createFromBytes(
    Uint8List bytes, {
    String prefix = 'import',
  }) async {
    if (bytes.isEmpty) return null;

    final decodedImage = await CaptureFiles.decodeImage(bytes);

    // PNG로 다시 인코딩해 메타데이터·포맷 차이를 없애고 디스크 임시 파일에도 동일하게 저장
    var imageDisposed = false;
    try {
      final pngData = await decodedImage.toByteData(
        format: ui.ImageByteFormat.png,
      );
      if (pngData == null) {
        throw StateError('이미지 PNG 변환 실패');
      }
      final pngBytes = pngData.buffer.asUint8List();

      final capturesDir = await CaptureFiles.ensureCapturesDir();

      final timestamp = DateTime.now().microsecondsSinceEpoch;
      final filePath = '${capturesDir.path}/snap_${prefix}_$timestamp.png';
      await File(filePath).writeAsBytes(pngBytes, flush: true);

      final item = CaptureItem(
        id: '${prefix}_$timestamp',
        filePath: filePath,
        originalBytes: pngBytes,
        decodedImage: decodedImage,
        capturedAt: DateTime.now(),
        mode: CaptureMode.region,
      );
      imageDisposed = true;
      return item;
    } finally {
      if (!imageDisposed) {
        decodedImage.dispose();
      }
    }
  }

  /// 지정된 모드로 화면 캡처 실행
  Future<CaptureItem?> capture(
    CaptureMode mode, {
    bool hideAppWindow = true,
    bool halfScale = false,
    bool beautify = false,
  }) async {
    // 실행 중인 다른 캡처가 있으면 중복 실행을 막음
    if (_isCapturing) return null;
    _isCapturing = true;

    bool wasVisible = false;
    CaptureItem? item;
    bool completed = false;
    String? pendingPath;
    try {
      if (hideAppWindow) {
        wasVisible = await windowManager.isVisible();
        if (wasVisible) {
          await windowManager.hide();
          // 창 숨김 애니메이션이 완전히 끝날 때까지 대기
          await Future.delayed(const Duration(milliseconds: 240));
        }
      }

      final capturesDir = await CaptureFiles.ensureCapturesDir();

      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final filePath = '${capturesDir.path}/snap_$timestamp.png';
      pendingPath = filePath;

      Uint8List? imageBytes;
      if (Platform.isWindows &&
          mode == CaptureMode.region &&
          !Platform.environment.containsKey('FLUTTER_TEST')) {
        await captureWindowsRegion(filePath);
      } else if (Platform.isWindows && mode == CaptureMode.window) {
        // Windows에서 기본 ms-screenclip 창 모드는 다른 창에 가려진 영역이 그대로 찍히고
        // 7px 투명 테두리가 포함되는 문제가 있으므로 네이티브 Win32 창 선택/전면화 캡처 채널 사용
        final ok = await _windowsCaptureChannel.invokeMethod<bool>(
          'captureWindow',
          {'path': filePath},
        );
        if (ok != true) {
          return null;
        }
      } else {
        // The convenience wrapper decodes another image without exposing its
        // lifetime. Capture the file directly and decode exactly once below.
        await ScreenCapturerPlatform.instance.systemScreenCapturer.capture(
          mode: mode,
          imagePath: filePath,
          copyToClipboard: false,
          silent: true,
        );
      }

      final file = File(filePath);
      if (await file.exists()) {
        final length = await file.length();
        if (length > 0) {
          imageBytes = await file.readAsBytes();
        }
      }

      if (imageBytes == null || imageBytes.isEmpty) {
        // 사용자가 ESC 등으로 캡처를 취소한 경우
        return null;
      }

      final decodedImage = await CaptureFiles.decodeImage(imageBytes);

      item = CaptureItem(
        id: 'snap_$timestamp',
        filePath: filePath,
        originalBytes: imageBytes,
        decodedImage: decodedImage,
        capturedAt: DateTime.now(),
        mode: mode,
      );

      // 캡처 직후 클립보드에 이미지 + 파일 경로 자동 복사
      item.copiedToClipboard = await ExportService.instance.copyToClipboard(
        item,
        halfScale: halfScale,
        beautify: beautify,
      );
      completed = true;

      return item;
    } finally {
      try {
        if (!completed) item?.dispose();
        if (!completed && pendingPath != null) {
          try {
            final file = File(pendingPath);
            if (await file.exists()) await file.delete();
          } catch (_) {}
        }
        if (hideAppWindow && wasVisible) {
          try {
            await windowManager.show();
            await windowManager.focus();
          } catch (error) {
            // A restoration failure must not discard a successful capture.
            debugPrint('캡처 후 창 복원 실패: $error');
          }
        }
      } finally {
        _isCapturing = false;
      }
    }
  }
}
