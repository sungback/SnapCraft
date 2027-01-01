import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pasteboard/pasteboard.dart';

import 'capture_files.dart';
import 'scene_renderer.dart';
import '../models/annotation.dart';
import '../models/capture_item.dart';

/// 마크업이 반영된 이미지 렌더링, 자르기, 클립보드 복사, 에이전트용 프롬프트 복사, PNG 파일 저장을 담당합니다.
class ExportService {
  ExportService._();
  static final ExportService instance = ExportService._();

  static const MethodChannel _clipboardChannel = MethodChannel(
    'snap_craft/clipboard',
  );

  /// 원본 이미지와 모든 마크업(보안 가림 포함)을 지정된 Canvas에 렌더링합니다.
  /// 화면 캔버스(CustomPainter)와 최종 PNG 내보내기 양쪽에서 동일하게 사용됩니다.
  static void paintCaptureScene({
    required Canvas canvas,
    required ui.Image image,
    required List<AnnotationItem> annotations,
    AnnotationItem? activeAnnotation,
  }) => SceneRenderer.paintCaptureScene(
    canvas: canvas,
    image: image,
    annotations: annotations,
    activeAnnotation: activeAnnotation,
  );

  Future<Uint8List> _readOriginalBytes(CaptureItem item) async {
    if (item.hasOriginalBytesInMemory) {
      return item.originalBytes;
    }
    final file = File(item.effectiveFilePath);
    if (await file.exists()) {
      return await file.readAsBytes();
    }
    throw StateError('원본 이미지 파일을 찾을 수 없습니다: ${item.effectiveFilePath}');
  }

  /// Keep an independent handle while the capture may be removed from history.
  Future<ui.Image> _acquireImageForRender(CaptureItem item) async {
    final existingImage = item.decodedImageOrNull;
    if (existingImage != null) {
      return existingImage.clone();
    }
    if (item.hasOriginalBytesInMemory) {
      return CaptureFiles.decodeImage(item.originalBytes);
    }
    final file = File(item.effectiveFilePath);
    if (!await file.exists()) {
      throw StateError('원본 이미지 파일을 찾을 수 없습니다: ${item.effectiveFilePath}');
    }
    return CaptureFiles.decodeImage(await file.readAsBytes());
  }

  /// 마크업이 포함된 CaptureItem을 PNG 바이트로 렌더링합니다.
  /// [halfScale]이 true이면 50%(Retina 1x) 해상도로 축소하고, [beautify]가 true이면 배경 패딩·그림자·둥근 모서리를 적용합니다.
  Future<Uint8List> renderAnnotatedPng(
    CaptureItem item, {
    bool halfScale = false,
    bool beautify = false,
  }) async {
    if (item.annotations.isEmpty && !halfScale && !beautify) {
      return _readOriginalBytes(item);
    }

    final ui.Image image = await _acquireImageForRender(item);
    ui.Image? baseImage;
    ui.Image? beautifiedImage;
    ui.Image? finalImage;
    try {
      if (item.annotations.isNotEmpty) {
        final recorder = ui.PictureRecorder();
        ui.Picture? picture;
        try {
          final canvas = Canvas(recorder);
          paintCaptureScene(
            canvas: canvas,
            image: image,
            annotations: List.of(item.annotations),
          );
          picture = recorder.endRecording();
          baseImage = await picture.toImage(image.width, image.height);
        } finally {
          if (recorder.isRecording) recorder.endRecording().dispose();
          picture?.dispose();
        }
      } else {
        baseImage = image.clone();
      }

      ui.Image currentImage = baseImage;
      if (beautify) {
        const padding = 36.0;
        final recorder = ui.PictureRecorder();
        ui.Picture? picture;
        try {
          final canvas = Canvas(recorder);
          SceneRenderer.paintBeautifiedScene(
            canvas: canvas,
            contentImage: currentImage,
          );
          picture = recorder.endRecording();
          beautifiedImage = await picture.toImage(
            currentImage.width + (padding * 2).round(),
            currentImage.height + (padding * 2).round(),
          );
          currentImage = beautifiedImage;
        } finally {
          if (recorder.isRecording) recorder.endRecording().dispose();
          picture?.dispose();
        }
      }

      if (halfScale) {
        final targetW = (currentImage.width / 2).round().clamp(
          1,
          currentImage.width,
        );
        final targetH = (currentImage.height / 2).round().clamp(
          1,
          currentImage.height,
        );
        final recorder = ui.PictureRecorder();
        ui.Picture? picture;
        try {
          final canvas = Canvas(recorder);
          canvas.scale(
            targetW / currentImage.width,
            targetH / currentImage.height,
          );
          canvas.drawImage(
            currentImage,
            Offset.zero,
            Paint()..filterQuality = FilterQuality.high,
          );
          picture = recorder.endRecording();
          finalImage = await picture.toImage(targetW, targetH);
          currentImage = finalImage;
        } finally {
          if (recorder.isRecording) recorder.endRecording().dispose();
          picture?.dispose();
        }
      }

      final byteData = await currentImage.toByteData(
        format: ui.ImageByteFormat.png,
      );
      if (byteData == null) throw StateError('PNG 인코딩 실패');
      return byteData.buffer.asUint8List();
    } finally {
      finalImage?.dispose();
      beautifiedImage?.dispose();
      baseImage?.dispose();
      image.dispose();
    }
  }

  /// 보안 가림(redaction)·블러(blur)만 원본 픽셀에 병합(flatten)한 PNG 바이트를 생성합니다.
  /// 히스토리 영속화 시 가리기 전 원본이 디스크에 남지 않도록 하는 데 사용됩니다.
  Future<Uint8List> renderSanitizedPng(CaptureItem item) async {
    final sensitiveOnly = item.annotations
        .where(
          (a) =>
              a.tool == AnnotationTool.redaction ||
              a.tool == AnnotationTool.blur,
        )
        .toList(growable: false);
    if (sensitiveOnly.isEmpty) {
      return _readOriginalBytes(item);
    }

    final ui.Image image = await _acquireImageForRender(item);

    final recorder = ui.PictureRecorder();
    ui.Picture? picture;
    ui.Image? renderedImage;
    try {
      final canvas = Canvas(recorder);
      paintCaptureScene(
        canvas: canvas,
        image: image,
        annotations: sensitiveOnly,
      );
      picture = recorder.endRecording();
      renderedImage = await picture.toImage(image.width, image.height);
      final byteData = await renderedImage.toByteData(
        format: ui.ImageByteFormat.png,
      );
      if (byteData == null) throw StateError('PNG 인코딩 실패');
      return byteData.buffer.asUint8List();
    } finally {
      if (recorder.isRecording) recorder.endRecording().dispose();
      picture?.dispose();
      renderedImage?.dispose();
      image.dispose();
    }
  }

  /// 원본 캡처본과 현재 마크업을 지정된 Rect 영역(원본 픽셀 좌표계)으로 잘라내어 새 CaptureItem을 반환합니다.
  Future<CaptureItem> cropCapture({
    required CaptureItem item,
    required Rect cropRect,
  }) async {
    final imageRect = Rect.fromLTWH(
      0,
      0,
      item.width.toDouble(),
      item.height.toDouble(),
    );
    final clampedRect = cropRect.intersect(imageRect);
    if (clampedRect.width < 10 || clampedRect.height < 10) {
      throw ArgumentError('자르기 영역이 너무 작습니다 (최소 10x10 px 필요).');
    }

    final cropLeft = clampedRect.left.round().clamp(0, item.width - 1);
    final cropTop = clampedRect.top.round().clamp(0, item.height - 1);
    final cropWidth = (clampedRect.right.round() - cropLeft).clamp(
      1,
      item.width - cropLeft,
    );
    final cropHeight = (clampedRect.bottom.round() - cropTop).clamp(
      1,
      item.height - cropTop,
    );

    final ui.Image image = await _acquireImageForRender(item);
    final recorder = ui.PictureRecorder();
    ui.Picture? picture;
    ui.Image? croppedImage;
    try {
      final canvas = Canvas(recorder);
      canvas.translate(-cropLeft.toDouble(), -cropTop.toDouble());

      paintCaptureScene(
        canvas: canvas,
        image: image,
        annotations: List.of(item.annotations),
      );

      picture = recorder.endRecording();
      croppedImage = await picture.toImage(cropWidth, cropHeight);
      final byteData = await croppedImage.toByteData(
        format: ui.ImageByteFormat.png,
      );
      if (byteData == null) {
        throw StateError('PNG 인코딩 실패');
      }
      final croppedBytes = byteData.buffer.asUint8List();

      final capturesDir = await CaptureFiles.ensureCapturesDir();
      final timestamp = DateTime.now().microsecondsSinceEpoch;
      final filePath = '${capturesDir.path}/snap_crop_$timestamp.png';
      await File(filePath).writeAsBytes(croppedBytes, flush: true);

      // Clone a retained image for the new CaptureItem
      final returnedImage = croppedImage.clone();

      return CaptureItem(
        id: 'crop_$timestamp',
        filePath: filePath,
        originalBytes: croppedBytes,
        decodedImage: returnedImage,
        capturedAt: DateTime.now(),
        mode: item.mode,
      );
    } finally {
      croppedImage?.dispose();
      if (recorder.isRecording) recorder.endRecording().dispose();
      picture?.dispose();
      image.dispose();
    }
  }

  /// 앱 시작 시 현재 클립보드에 참조 중인 파일만 남기고 오래된 임시 파일을 정리합니다.
  Future<void> cleanStaleFiles() async {
    try {
      String? clipboardPath;
      if (Platform.isMacOS || Platform.isWindows) {
        clipboardPath = await _clipboardChannel.invokeMethod<String>(
          'currentFilePath',
        );
      }
      await CaptureFiles.cleanStale(clipboardPath: clipboardPath);
    } catch (_) {
      // Never let cleanup prevent capture or startup.
    }
  }

  /// 에이전트(터미널 AI, Claude CLI, agy 등)에게 전달하기 적합한 템플릿 형태로 클립보드에 복사합니다.
  /// `copyToClipboard`와 동일한 세대·쓰기 큐를 공유해 최신 복사 요청만 반영합니다.
  Future<String?> copyForAgent(
    CaptureItem item, {
    String template = '[image: {path}] 이 스크린샷을 분석해서 설명해줘.',
    bool Function()? shouldCopy,
    bool halfScale = false,
    bool beautify = false,
  }) async {
    final request = ++_clipboardRequest;
    bool isCurrent() =>
        request == _clipboardRequest && (shouldCopy?.call() ?? true);

    final pngBytes = await renderAnnotatedPng(
      item,
      halfScale: halfScale,
      beautify: beautify,
    );
    if (!isCurrent()) return null;

    final previousWrite = _clipboardWrites;
    Future<String?> writeLatest() async {
      if (previousWrite != null) await previousWrite;
      if (!isCurrent()) return null;

      final folder = await CaptureFiles.ensureClipboardDir();
      if (!isCurrent()) return null;

      final clipboardFile = File(
        '${folder.path}/agent_${DateTime.now().microsecondsSinceEpoch}.png',
      );
      await clipboardFile.writeAsBytes(pngBytes, flush: true);
      if (!isCurrent()) {
        await CaptureFiles.deleteOriginal(clipboardFile.path);
        return null;
      }

      final text = template.replaceAll('{path}', clipboardFile.path);
      try {
        await Clipboard.setData(ClipboardData(text: text));
      } catch (_) {
        await CaptureFiles.deleteOriginal(clipboardFile.path);
        rethrow;
      }

      final previousAgent = _lastAgentFilePath;
      _lastAgentFilePath = clipboardFile.path;
      _trackTempFile(item.id, clipboardFile.path);
      if (previousAgent != null && previousAgent != clipboardFile.path) {
        await _untrackAndDelete(previousAgent);
      }
      return text;
    }

    final write = writeLatest();
    _clipboardWrites = write.then<void>((_) {}, onError: (Object _) {});
    return await write;
  }

  int _clipboardRequest = 0;
  Future<void>? _clipboardWrites;
  String? _lastClipboardFilePath;
  String? _lastAgentFilePath;
  final Map<String, Set<String>> _itemTempFiles = <String, Set<String>>{};

  void _trackTempFile(String itemId, String path) {
    _itemTempFiles.putIfAbsent(itemId, () => <String>{}).add(path);
  }

  Future<void> _untrackAndDelete(String path) async {
    for (final paths in _itemTempFiles.values) {
      paths.remove(path);
    }
    _itemTempFiles.removeWhere((_, paths) => paths.isEmpty);
    if (_lastClipboardFilePath == path) _lastClipboardFilePath = null;
    if (_lastAgentFilePath == path) _lastAgentFilePath = null;
    await CaptureFiles.deleteOriginal(path);
  }

  /// 특정 캡처 항목과 연결된 클립보드/에이전트 임시 PNG 파일을 즉시 정리합니다.
  Future<void> purgeClipboardFilesForItem(String itemId) async {
    final paths = _itemTempFiles.remove(itemId);
    if (paths == null || paths.isEmpty) return;
    for (final path in paths.toList(growable: false)) {
      if (_lastClipboardFilePath == path) _lastClipboardFilePath = null;
      if (_lastAgentFilePath == path) _lastAgentFilePath = null;
      await CaptureFiles.deleteOriginal(path);
    }
  }

  @visibleForTesting
  void resetClipboardTracking() {
    _lastClipboardFilePath = null;
    _lastAgentFilePath = null;
    _itemTempFiles.clear();
  }

  /// 마크업이 반영된 최종 이미지를 시스템 클립보드에 복사합니다.
  /// 최신 요청만 기록하고 네이티브 쓰기는 직렬화합니다.
  /// [shouldCopy]가 false이면 대기 중인 요청을 취소합니다.
  /// macOS에서는 이미지(PNG/TIFF)와 임시 파일 경로(fileURL/string)를 동시에 등록하여
  /// 일반 메신저/Claude Code(이미지 붙여넣기)와 터미널 CLI(agy 등 경로 붙여넣기) 모두에서 작동합니다.
  Future<bool> copyToClipboard(
    CaptureItem item, {
    bool Function()? shouldCopy,
    bool halfScale = false,
    bool beautify = false,
  }) async {
    final request = ++_clipboardRequest;
    bool isCurrent() =>
        request == _clipboardRequest && (shouldCopy?.call() ?? true);
    try {
      // Snapshot and clone synchronously, before edits or disposal can occur.
      final pngBytes = await renderAnnotatedPng(
        item,
        halfScale: halfScale,
        beautify: beautify,
      );
      if (!isCurrent()) return false;
      final previousWrite = _clipboardWrites;
      Future<bool> writeLatest() async {
        if (previousWrite != null) await previousWrite;
        if (!isCurrent()) return false;
        if (Platform.isMacOS || Platform.isWindows) {
          final folder = await CaptureFiles.ensureClipboardDir();
          if (!isCurrent()) return false;
          final clipboardFile = File(
            '${folder.path}/clipboard_${DateTime.now().microsecondsSinceEpoch}.png',
          );
          await clipboardFile.writeAsBytes(pngBytes, flush: true);
          if (!isCurrent()) {
            await CaptureFiles.deleteOriginal(clipboardFile.path);
            return false;
          }
          try {
            final ok = await _clipboardChannel.invokeMethod<bool>(
              'copyImageAndFile',
              {'bytes': pngBytes, 'path': clipboardFile.path},
            );
            final succeeded = ok ?? true;
            if (succeeded) {
              final previousClipboard = _lastClipboardFilePath;
              _lastClipboardFilePath = clipboardFile.path;
              _trackTempFile(item.id, clipboardFile.path);
              if (previousClipboard != null &&
                  previousClipboard != clipboardFile.path) {
                await _untrackAndDelete(previousClipboard);
              }
            } else {
              await CaptureFiles.deleteOriginal(clipboardFile.path);
            }
            return succeeded;
          } on MissingPluginException {
            // Fallback to Pasteboard when running without native channel handler.
            await CaptureFiles.deleteOriginal(clipboardFile.path);
          } catch (_) {
            await CaptureFiles.deleteOriginal(clipboardFile.path);
            rethrow;
          }
        }

        await Pasteboard.writeImage(pngBytes);
        final previousClipboard = _lastClipboardFilePath;
        if (previousClipboard != null) {
          await _untrackAndDelete(previousClipboard);
        }
        return true;
      }

      final write = writeLatest();
      // A failed write must not poison the queue for subsequent requests.
      _clipboardWrites = write.then<void>((_) {}, onError: (Object _) {});
      return await write;
    } catch (_) {
      return false;
    }
  }

  /// 마크업이 반영된 최종 이미지를 PNG 파일로 저장합니다.
  Future<String?> saveToFile(
    CaptureItem item, {
    String? directory,
    bool halfScale = false,
    bool beautify = false,
    @visibleForTesting Future<void> Function(File, Uint8List)? writeFile,
  }) async {
    final pngBytes = await renderAnnotatedPng(
      item,
      halfScale: halfScale,
      beautify: beautify,
    );
    if (directory == null && Platform.isMacOS) {
      await FilePicker.skipEntitlementsChecks();
    }

    final defaultFileName =
        'SnapCraft_${item.capturedAt.year}${_twoDigits(item.capturedAt.month)}${_twoDigits(item.capturedAt.day)}_'
        '${_twoDigits(item.capturedAt.hour)}${_twoDigits(item.capturedAt.minute)}${_twoDigits(item.capturedAt.second)}.png';

    if (directory != null) {
      final folder = Directory(directory);
      if (!await folder.exists()) {
        throw FileSystemException('저장 폴더를 찾을 수 없습니다', directory);
      }
      final stem = defaultFileName.substring(0, defaultFileName.length - 4);
      for (var suffix = 0; ; suffix++) {
        final name = suffix == 0 ? defaultFileName : '${stem}_$suffix.png';
        final file = File.fromUri(folder.absolute.uri.resolve(name));
        try {
          await file.create(exclusive: true);
        } on FileSystemException {
          if (await FileSystemEntity.type(file.path, followLinks: false) !=
              FileSystemEntityType.notFound) {
            continue;
          }
          rethrow;
        }
        try {
          if (writeFile != null) {
            await writeFile(file, pngBytes);
          } else {
            await file.writeAsBytes(pngBytes, flush: true);
          }
          return file.path;
        } catch (_) {
          try {
            await file.delete();
          } on FileSystemException {
            // Preserve the write error if cleanup also fails.
          }
          rethrow;
        }
      }
    }

    final savePath = await FilePicker.saveFile(
      dialogTitle: '캡처 이미지 저장',
      fileName: defaultFileName,
      type: FileType.custom,
      allowedExtensions: ['png'],
      bytes: pngBytes,
    );

    if (savePath == null || savePath.isEmpty) {
      return null;
    }

    final finalPath = savePath.toLowerCase().endsWith('.png')
        ? savePath
        : '$savePath.png';
    final file = File(finalPath);
    await file.writeAsBytes(pngBytes, flush: true);
    return finalPath;
  }

  String _twoDigits(int n) => n.toString().padLeft(2, '0');
}
