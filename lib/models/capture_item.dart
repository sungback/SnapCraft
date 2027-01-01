import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:screen_capturer/screen_capturer.dart';

import 'annotation.dart';

/// 마크업 편집 이력의 단일 스냅샷 항목
class AnnotationHistoryEntry {
  final List<AnnotationItem> annotations;
  final String actionLabel;

  AnnotationHistoryEntry({
    required List<AnnotationItem> annotations,
    required this.actionLabel,
  }) : annotations = List<AnnotationItem>.unmodifiable(annotations);
}

/// 캡처된 단일 스크린샷 항목과 마크업 편집 히스토리 모델
class CaptureItem {
  static const int maxUndoSteps = 100;

  final String id;
  final String filePath;
  String? persistedPath;
  String? thumbnailPath;
  final int width;
  final int height;
  Uint8List? _originalBytes;
  ui.Image? _decodedImage;
  ui.Image? _thumbnailImage;
  final DateTime capturedAt;
  final CaptureMode mode;
  bool copiedToClipboard = false;
  bool _disposed = false;

  String get effectiveFilePath => persistedPath ?? filePath;
  bool get isDisposed => _disposed;
  bool get isImageLoaded => !_disposed && _decodedImage != null;
  ui.Image? get decodedImageOrNull => _disposed ? null : _decodedImage;
  ui.Image get decodedImage => _decodedImage!;
  ui.Image? get thumbnailImage =>
      _disposed ? null : (_thumbnailImage ?? _decodedImage);
  bool get hasOriginalBytesInMemory =>
      _originalBytes != null && _originalBytes!.isNotEmpty;
  Uint8List get originalBytes => _originalBytes ?? Uint8List(0);

  /// 지연 로딩으로 디코딩된 풀해상도 이미지와 바이트를 연결합니다.
  void attachDecodedImage(ui.Image image, {Uint8List? originalBytes}) {
    if (_disposed) {
      image.dispose();
      return;
    }
    final previous = _decodedImage;
    if (previous != null &&
        !identical(previous, image) &&
        !identical(previous, _thumbnailImage)) {
      previous.dispose();
    }
    _decodedImage = image;
    if (originalBytes != null) {
      _originalBytes = originalBytes;
    }
  }

  /// 사이드바용 경량 썸네일 이미지를 연결합니다.
  void attachThumbnailImage(ui.Image image) {
    if (_disposed) {
      image.dispose();
      return;
    }
    final previous = _thumbnailImage;
    if (previous != null &&
        !identical(previous, image) &&
        !identical(previous, _decodedImage)) {
      previous.dispose();
    }
    _thumbnailImage = image;
  }

  /// LRU 축출 시 풀해상도 `ui.Image`와 메모리 바이트만 분리합니다.
  /// [preserveOriginalBytes]가 true이면(민감 주석 항목 등) 세션 내 Undo 원본 복원을 위해 `_originalBytes`를 유지합니다.
  /// 썸네일과 동일한 인스턴스가 아닌 경우에만 반환하여 호출자가 안전하게 post-frame 해제할 수 있게 합니다.
  ui.Image? detachFullImage({bool preserveOriginalBytes = false}) {
    final full = _decodedImage;
    _decodedImage = null;
    if (!preserveOriginalBytes) {
      _originalBytes = null;
    }
    if (full == null || identical(full, _thumbnailImage)) {
      return null;
    }
    return full;
  }

  /// 디코딩된 네이티브 이미지(`ui.Image`)를 해제합니다. 여러 번 호출해도 안전하도록 중복 해제를 막습니다.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    final full = _decodedImage;
    final thumb = _thumbnailImage;
    _decodedImage = null;
    _thumbnailImage = null;
    full?.dispose();
    if (thumb != null && !identical(thumb, full)) {
      thumb.dispose();
    }
  }

  final List<AnnotationItem> annotations;
  final List<AnnotationHistoryEntry> undoStack;
  final List<AnnotationHistoryEntry> redoStack;

  CaptureItem({
    required this.id,
    required this.filePath,
    this.persistedPath,
    this.thumbnailPath,
    Uint8List? originalBytes,
    ui.Image? decodedImage,
    ui.Image? thumbnailImage,
    int? width,
    int? height,
    required this.capturedAt,
    required this.mode,
    List<AnnotationItem>? annotations,
    List<AnnotationHistoryEntry>? undoStack,
    List<AnnotationHistoryEntry>? redoStack,
  }) : width = width ?? decodedImage?.width ?? 0,
       height = height ?? decodedImage?.height ?? 0,
       annotations = annotations ?? [],
       undoStack = undoStack ?? [],
       redoStack = redoStack ?? [] {
    _originalBytes = originalBytes;
    _decodedImage = decodedImage;
    _thumbnailImage = thumbnailImage;
  }

  bool get canUndo => undoStack.isNotEmpty;
  bool get canRedo => redoStack.isNotEmpty;

  /// 보안 가림(redaction) 또는 블러(blur) 등 원본을 차폐하는 민감 주석 포함 여부
  bool get hasSensitiveAnnotations => annotations.any(
    (a) => a.tool == AnnotationTool.redaction || a.tool == AnnotationTool.blur,
  );

  /// 현재 주석 목록을 실행 취소 스냅샷으로 저장하고 redo 스택을 비웁니다.
  void pushUndoSnapshot(String actionLabel) {
    undoStack.add(
      AnnotationHistoryEntry(
        annotations: annotations,
        actionLabel: actionLabel,
      ),
    );
    if (undoStack.length > maxUndoSteps) {
      undoStack.removeAt(0);
    }
    redoStack.clear();
  }

  /// 직전 스냅샷으로 되돌리고 복원된 스냅샷을 반환합니다.
  AnnotationHistoryEntry? undo() {
    if (!canUndo) return null;
    final previous = undoStack.removeLast();
    redoStack.add(
      AnnotationHistoryEntry(
        annotations: annotations,
        actionLabel: previous.actionLabel,
      ),
    );
    annotations
      ..clear()
      ..addAll(previous.annotations);
    return previous;
  }

  /// 취소했던 작업을 다시 적용하고 적용된 스냅샷을 반환합니다.
  AnnotationHistoryEntry? redo() {
    if (!canRedo) return null;
    final next = redoStack.removeLast();
    undoStack.add(
      AnnotationHistoryEntry(
        annotations: annotations,
        actionLabel: next.actionLabel,
      ),
    );
    annotations
      ..clear()
      ..addAll(next.annotations);
    return next;
  }

  String get resolutionLabel => '${width}x$height';

  String get modeLabel {
    switch (mode) {
      case CaptureMode.region:
        return '영역 캡처';
      case CaptureMode.screen:
        return '전체 화면';
      case CaptureMode.window:
        return '창 캡처';
    }
  }
}
