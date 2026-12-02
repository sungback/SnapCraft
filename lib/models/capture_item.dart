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

/// 캡쳐된 단일 스크린샷 항목과 마크업 편집 히스토리 모델
class CaptureItem {
  static const int maxUndoSteps = 100;

  final String id;
  final String filePath;
  final Uint8List originalBytes;
  final ui.Image decodedImage;
  final DateTime capturedAt;
  final CaptureMode mode;
  bool copiedToClipboard = false;
  bool _disposed = false;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    decodedImage.dispose();
  }

  final List<AnnotationItem> annotations;
  final List<AnnotationHistoryEntry> undoStack;
  final List<AnnotationHistoryEntry> redoStack;

  CaptureItem({
    required this.id,
    required this.filePath,
    required this.originalBytes,
    required this.decodedImage,
    required this.capturedAt,
    required this.mode,
    List<AnnotationItem>? annotations,
    List<AnnotationHistoryEntry>? undoStack,
    List<AnnotationHistoryEntry>? redoStack,
  }) : annotations = annotations ?? [],
       undoStack = undoStack ?? [],
       redoStack = redoStack ?? [];

  bool get canUndo => undoStack.isNotEmpty;
  bool get canRedo => redoStack.isNotEmpty;

  int get width => decodedImage.width;
  int get height => decodedImage.height;

  String get resolutionLabel => '${width}x$height';

  String get modeLabel {
    switch (mode) {
      case CaptureMode.region:
        return '영역 캡쳐';
      case CaptureMode.screen:
        return '전체 화면';
      case CaptureMode.window:
        return '창 캡쳐';
    }
  }
}
