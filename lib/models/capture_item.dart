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
  final Uint8List originalBytes;
  final ui.Image decodedImage;
  final DateTime capturedAt;
  final CaptureMode mode;
  bool copiedToClipboard = false;
  bool _disposed = false;

  /// 디코딩된 네이티브 이미지(`ui.Image`)를 해제합니다. 여러 번 호출해도 안전하도록 중복 해제를 막습니다.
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

  int get width => decodedImage.width;
  int get height => decodedImage.height;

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
