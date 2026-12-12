import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/annotation.dart';
import '../models/capture_item.dart';
import 'canvas_overlays.dart';
import 'canvas_painter.dart';
import 'canvas_viewport.dart';
import 'text_annotation_dialog.dart';

enum _CropDragMode {
  create,
  move,
  topLeft,
  topRight,
  bottomLeft,
  bottomRight,
  top,
  bottom,
  left,
  right,
}

/// 캡처 이미지와 마크업을 화면에 표시하고, 그리기·선택·이동·리사이즈·자르기·줌/팬 제스처를 처리하는 캔버스 위젯
class AnnotationCanvas extends StatefulWidget {
  final CaptureItem captureItem;
  final AnnotationTool selectedTool;
  final Color selectedColor;
  final double strokeWidth;
  final ValueChanged<AnnotationItem> onAddAnnotation;
  final String? selectedAnnotationId;
  final ValueChanged<String?>? onSelectAnnotation;
  final ValueChanged<AnnotationItem>? onUpdateAnnotation;
  final ValueChanged<String>? onDeleteAnnotation;
  final bool isCropping;
  final Rect? cropRect;
  final ValueChanged<Rect?>? onCropRectChanged;
  final VoidCallback? onApplyCrop;
  final VoidCallback? onCancelCrop;

  const AnnotationCanvas({
    super.key,
    required this.captureItem,
    required this.selectedTool,
    required this.selectedColor,
    required this.strokeWidth,
    required this.onAddAnnotation,
    this.selectedAnnotationId,
    this.onSelectAnnotation,
    this.onUpdateAnnotation,
    this.onDeleteAnnotation,
    this.isCropping = false,
    this.cropRect,
    this.onCropRectChanged,
    this.onApplyCrop,
    this.onCancelCrop,
  });

  @override
  State<AnnotationCanvas> createState() => AnnotationCanvasState();
}

class AnnotationCanvasState extends State<AnnotationCanvas> {
  AnnotationItem? _activeDraft;
  AnnotationItem? _draggingAnnotationOriginal;
  AnnotationItem? _draggingAnnotationPreview;
  AnnotationResizeHandle? _activeResizeHandle;
  Offset? _dragStartImagePoint;
  bool _isPanningCanvas = false;
  Offset? _cropStartPoint;
  Rect? _cropInitialRect;
  _CropDragMode _cropDragMode = _CropDragMode.create;
  DateTime? _lastTapTime;
  Offset? _lastTapImagePoint;
  String? _lastTappedAnnotationId;
  Size _lastViewportSize = const Size(800, 600);

  double _zoom = 1.0;
  Offset _panOffset = Offset.zero;

  void zoomIn() {
    final viewport = _viewportForSize(_lastViewportSize);
    _setZoom(_zoom * 1.25, viewport);
  }

  void zoomOut() {
    final viewport = _viewportForSize(_lastViewportSize);
    _setZoom(_zoom / 1.25, viewport);
  }

  void resetZoom() => _resetZoom();

  void _resetTransientInteractionState() {
    if (_activeDraft == null &&
        _draggingAnnotationOriginal == null &&
        _draggingAnnotationPreview == null &&
        _activeResizeHandle == null &&
        _dragStartImagePoint == null &&
        !_isPanningCanvas &&
        _cropStartPoint == null &&
        _cropInitialRect == null) {
      return;
    }
    setState(() {
      _activeDraft = null;
      _draggingAnnotationOriginal = null;
      _draggingAnnotationPreview = null;
      _activeResizeHandle = null;
      _dragStartImagePoint = null;
      _isPanningCanvas = false;
      _cropStartPoint = null;
      _cropInitialRect = null;
      _cropDragMode = _CropDragMode.create;
    });
  }

  @override
  void didUpdateWidget(covariant AnnotationCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.captureItem.id != widget.captureItem.id) {
      _zoom = 1.0;
      _panOffset = Offset.zero;
      _activeDraft = null;
      _draggingAnnotationOriginal = null;
      _draggingAnnotationPreview = null;
      _activeResizeHandle = null;
      _dragStartImagePoint = null;
      _isPanningCanvas = false;
      _cropStartPoint = null;
      _cropInitialRect = null;
      _cropDragMode = _CropDragMode.create;
    } else if (oldWidget.selectedTool != widget.selectedTool ||
        oldWidget.isCropping != widget.isCropping) {
      _activeDraft = null;
      _draggingAnnotationOriginal = null;
      _draggingAnnotationPreview = null;
      _activeResizeHandle = null;
      _dragStartImagePoint = null;
      _isPanningCanvas = false;
      _cropStartPoint = null;
      _cropInitialRect = null;
      _cropDragMode = _CropDragMode.create;
    }
  }

  CanvasViewportTransform _viewportForSize(Size viewportSize) {
    return CanvasViewportTransform(
      imageWidth: widget.captureItem.width,
      imageHeight: widget.captureItem.height,
      viewportSize: viewportSize,
      zoom: _zoom,
      panOffset: _panOffset,
    );
  }

  CanvasViewportTransform _viewportFor(BoxConstraints constraints) {
    _lastViewportSize = Size(constraints.maxWidth, constraints.maxHeight);
    return _viewportForSize(_lastViewportSize);
  }

  void _setZoom(
    double nextZoom,
    CanvasViewportTransform viewport, {
    Offset? focalViewportPoint,
  }) {
    final result = viewport.zoomAround(
      nextZoom,
      focalViewportPoint: focalViewportPoint,
    );
    if (result.zoom == _zoom && result.panOffset == _panOffset) return;

    setState(() {
      _zoom = result.zoom;
      _panOffset = result.panOffset;
    });
  }

  void _resetZoom() {
    setState(() {
      _zoom = 1.0;
      _panOffset = Offset.zero;
    });
  }

  /// 드래그 중인 주석의 `id`와 일치하는 항목을 우선 찾아 선택을 우선시합니다.
  /// 겹쳐 있는 주석 중 가장 위에 그려진(리스트 뒤쪽) 항목부터 hitTest 합니다.
  AnnotationItem? _hitTestTopAnnotation(Offset imagePoint, double scale) {
    final tolerance = 14.0 / scale.clamp(0.3, 2.0);
    final list = widget.captureItem.annotations;
    for (var i = list.length - 1; i >= 0; i--) {
      if (list[i].hitTest(imagePoint, tolerance: tolerance)) {
        return list[i];
      }
    }
    return null;
  }

  AnnotationResizeHandle? _hitTestSelectedResizeHandle(
    Offset imagePoint,
    double scale,
  ) {
    final selectedId = widget.selectedAnnotationId;
    if (selectedId == null) return null;
    AnnotationItem? selected;
    for (final item in widget.captureItem.annotations) {
      if (item.id == selectedId) {
        selected = item;
        break;
      }
    }
    if (selected == null || !selected.isResizable) return null;
    final tolerance = 14.0 / scale.clamp(0.3, 2.0);
    for (final entry in selected.resizeHandles.entries) {
      if ((imagePoint - entry.value).distance <= tolerance) {
        return entry.key;
      }
    }
    return null;
  }

  AnnotationItem? _findSelectedAnnotation() {
    final selectedId = widget.selectedAnnotationId;
    if (selectedId == null) return null;
    for (final item in widget.captureItem.annotations) {
      if (item.id == selectedId) return item;
    }
    return null;
  }

  _CropDragMode _resolveCropDragMode(
    Offset imagePoint,
    Rect existing,
    double scale,
  ) {
    final tol = 14.0 / scale.clamp(0.3, 2.0);
    if ((imagePoint - existing.topLeft).distance <= tol) {
      return _CropDragMode.topLeft;
    }
    if ((imagePoint - existing.topRight).distance <= tol) {
      return _CropDragMode.topRight;
    }
    if ((imagePoint - existing.bottomLeft).distance <= tol) {
      return _CropDragMode.bottomLeft;
    }
    if ((imagePoint - existing.bottomRight).distance <= tol) {
      return _CropDragMode.bottomRight;
    }
    if ((imagePoint - existing.topCenter).distance <= tol) {
      return _CropDragMode.top;
    }
    if ((imagePoint - existing.bottomCenter).distance <= tol) {
      return _CropDragMode.bottom;
    }
    if ((imagePoint - existing.centerLeft).distance <= tol) {
      return _CropDragMode.left;
    }
    if ((imagePoint - existing.centerRight).distance <= tol) {
      return _CropDragMode.right;
    }
    if (existing.contains(imagePoint)) {
      return _CropDragMode.move;
    }
    return _CropDragMode.create;
  }

  Offset _clampToImage(Offset pt) {
    return Offset(
      pt.dx.clamp(0.0, widget.captureItem.width.toDouble()),
      pt.dy.clamp(0.0, widget.captureItem.height.toDouble()),
    );
  }

  /// 드래그 시작 처리:
  /// 자르기 모드 → 선택 도구(핸들 리사이즈, 주석 이동 또는 캔버스 팬) → 자유곡선/도형 그리기 순으로 분기합니다.
  void _handlePanStart(
    DragStartDetails details,
    CanvasViewportTransform viewport,
  ) {
    final startPt = viewport.toImageCoordinates(details.localPosition);

    if (widget.isCropping) {
      final clampedStart = _clampToImage(startPt);
      _cropStartPoint = clampedStart;
      final existing = widget.cropRect;
      if (existing != null && !existing.isEmpty) {
        _cropDragMode = _resolveCropDragMode(
          clampedStart,
          existing,
          viewport.scale,
        );
        _cropInitialRect = existing;
      } else {
        _cropDragMode = _CropDragMode.create;
        _cropInitialRect = null;
      }
      if (_cropDragMode == _CropDragMode.create) {
        widget.onCropRectChanged?.call(
          Rect.fromPoints(clampedStart, clampedStart),
        );
      }
      return;
    }

    if (widget.selectedTool == AnnotationTool.select) {
      final handle = _hitTestSelectedResizeHandle(startPt, viewport.scale);
      if (handle != null) {
        final selected = _findSelectedAnnotation();
        if (selected != null) {
          setState(() {
            _activeResizeHandle = handle;
            _draggingAnnotationOriginal = selected;
            _draggingAnnotationPreview = selected;
            _dragStartImagePoint = startPt;
            _isPanningCanvas = false;
          });
          return;
        }
      }

      final hit = _hitTestTopAnnotation(startPt, viewport.scale);
      if (hit != null) {
        widget.onSelectAnnotation?.call(hit.id);
        setState(() {
          _activeResizeHandle = null;
          _draggingAnnotationOriginal = hit;
          _draggingAnnotationPreview = hit;
          _dragStartImagePoint = startPt;
          _isPanningCanvas = false;
        });
      } else {
        widget.onSelectAnnotation?.call(null);
        setState(() {
          _activeResizeHandle = null;
          _draggingAnnotationOriginal = null;
          _draggingAnnotationPreview = null;
          _dragStartImagePoint = null;
          _isPanningCanvas = true;
        });
      }
      return;
    }

    if (widget.selectedTool == AnnotationTool.text ||
        widget.selectedTool == AnnotationTool.stepCounter) {
      return;
    }

    final effectiveStroke =
        widget.strokeWidth / viewport.scale.clamp(0.25, 1.5);

    setState(() {
      _activeDraft = AnnotationItem(
        id: 'ann_${DateTime.now().microsecondsSinceEpoch}',
        tool: widget.selectedTool,
        color: widget.selectedColor,
        strokeWidth: effectiveStroke,
        points: [startPt],
      );
    });
  }

  Rect _updateCropRect(Offset current) {
    final imgW = widget.captureItem.width.toDouble();
    final imgH = widget.captureItem.height.toDouble();
    final clamped = _clampToImage(current);
    final start = _cropStartPoint!;
    final initial = _cropInitialRect;
    const minSize = 10.0;

    if (_cropDragMode == _CropDragMode.create || initial == null) {
      return Rect.fromPoints(start, clamped);
    }

    if (_cropDragMode == _CropDragMode.move) {
      final delta = clamped - start;
      final maxLeft = math.max(0.0, imgW - initial.width);
      final maxTop = math.max(0.0, imgH - initial.height);
      final nextLeft = (initial.left + delta.dx).clamp(0.0, maxLeft);
      final nextTop = (initial.top + delta.dy).clamp(0.0, maxTop);
      return Rect.fromLTWH(nextLeft, nextTop, initial.width, initial.height);
    }

    var left = initial.left;
    var top = initial.top;
    var right = initial.right;
    var bottom = initial.bottom;

    switch (_cropDragMode) {
      case _CropDragMode.topLeft:
        left = clamped.dx.clamp(0.0, right - minSize);
        top = clamped.dy.clamp(0.0, bottom - minSize);
        break;
      case _CropDragMode.topRight:
        right = clamped.dx.clamp(left + minSize, imgW);
        top = clamped.dy.clamp(0.0, bottom - minSize);
        break;
      case _CropDragMode.bottomLeft:
        left = clamped.dx.clamp(0.0, right - minSize);
        bottom = clamped.dy.clamp(top + minSize, imgH);
        break;
      case _CropDragMode.bottomRight:
        right = clamped.dx.clamp(left + minSize, imgW);
        bottom = clamped.dy.clamp(top + minSize, imgH);
        break;
      case _CropDragMode.top:
        top = clamped.dy.clamp(0.0, bottom - minSize);
        break;
      case _CropDragMode.bottom:
        bottom = clamped.dy.clamp(top + minSize, imgH);
        break;
      case _CropDragMode.left:
        left = clamped.dx.clamp(0.0, right - minSize);
        break;
      case _CropDragMode.right:
        right = clamped.dx.clamp(left + minSize, imgW);
        break;
      case _CropDragMode.create:
      case _CropDragMode.move:
        break;
    }
    return Rect.fromLTRB(left, top, right, bottom);
  }

  Offset _applyShiftSnap(AnnotationTool tool, Offset start, Offset current) {
    if (!HardwareKeyboard.instance.isShiftPressed) return current;
    final dx = current.dx - start.dx;
    final dy = current.dy - start.dy;
    switch (tool) {
      case AnnotationTool.rectangle:
      case AnnotationTool.ellipse:
      case AnnotationTool.redaction:
      case AnnotationTool.blur:
        final size = math.max(dx.abs(), dy.abs());
        return Offset(
          start.dx + (dx >= 0 ? size : -size),
          start.dy + (dy >= 0 ? size : -size),
        );
      case AnnotationTool.arrow:
        final dist = math.sqrt(dx * dx + dy * dy);
        if (dist < 1) return current;
        final rawAngle = math.atan2(dy, dx);
        const step = math.pi / 4;
        final snappedAngle = (rawAngle / step).round() * step;
        return Offset(
          start.dx + dist * math.cos(snappedAngle),
          start.dy + dist * math.sin(snappedAngle),
        );
      case AnnotationTool.select:
      case AnnotationTool.pen:
      case AnnotationTool.highlighter:
      case AnnotationTool.text:
      case AnnotationTool.stepCounter:
        return current;
    }
  }

  /// 드래그 진행 처리:
  /// 펜/형광펜은 모든 경유점을 누적하고, 사각형·타원·화살표·보안 가림·블러는 시작점과 현재 끝점만 유지합니다.
  void _handlePanUpdate(
    DragUpdateDetails details,
    CanvasViewportTransform viewport,
  ) {
    if (widget.isCropping) {
      if (_cropStartPoint == null) return;
      final current = viewport.toImageCoordinates(details.localPosition);
      widget.onCropRectChanged?.call(_updateCropRect(current));
      return;
    }

    if (widget.selectedTool == AnnotationTool.select) {
      if (_draggingAnnotationOriginal != null && _dragStartImagePoint != null) {
        final current = viewport.toImageCoordinates(details.localPosition);
        if (_activeResizeHandle != null) {
          setState(() {
            _draggingAnnotationPreview = _draggingAnnotationOriginal!.resized(
              _activeResizeHandle!,
              current,
            );
          });
        } else {
          final delta = current - _dragStartImagePoint!;
          setState(() {
            _draggingAnnotationPreview = _draggingAnnotationOriginal!
                .translated(delta);
          });
        }
      } else if (_isPanningCanvas) {
        setState(() {
          _panOffset = viewport.clampPan(_panOffset + details.delta);
        });
      }
      return;
    }

    final draft = _activeDraft;
    if (draft == null) return;

    final rawPt = viewport.toImageCoordinates(details.localPosition);
    final pt = _applyShiftSnap(draft.tool, draft.points.first, rawPt);
    setState(() {
      if (draft.tool == AnnotationTool.pen ||
          draft.tool == AnnotationTool.highlighter) {
        _activeDraft = draft.copyWith(points: [...draft.points, pt]);
      } else {
        _activeDraft = draft.copyWith(points: [draft.points.first, pt]);
      }
    });
  }

  /// 드래그 종료 시 임시 초안(`_activeDraft`)이나 이동/리사이즈 미리보기를 확정해 상위 컨트롤러로 전달합니다.
  void _handlePanEnd(DragEndDetails details) {
    if (widget.isCropping) {
      _cropStartPoint = null;
      _cropInitialRect = null;
      _cropDragMode = _CropDragMode.create;
      return;
    }

    if (widget.selectedTool == AnnotationTool.select) {
      final preview = _draggingAnnotationPreview;
      final original = _draggingAnnotationOriginal;
      setState(() {
        _activeResizeHandle = null;
        _draggingAnnotationOriginal = null;
        _draggingAnnotationPreview = null;
        _dragStartImagePoint = null;
        _isPanningCanvas = false;
      });
      if (preview != null &&
          original != null &&
          !identical(preview, original) &&
          !listEquals(preview.points, original.points)) {
        widget.onUpdateAnnotation?.call(preview);
      }
      return;
    }

    final draft = _activeDraft;
    if (draft == null) return;

    setState(() => _activeDraft = null);
    if (draft.points.isNotEmpty) {
      widget.onAddAnnotation(draft);
    }
  }

  /// 단순 클릭(탭) 처리:
  /// 선택 도구는 해당 위치 주석을 선택하고(텍스트 주석 더블클릭 시 재편집), 번호/텍스트 도구는 클릭 위치에 스탬프나 입력창을 띄웁니다.
  Future<void> _handleTapUp(
    TapUpDetails details,
    CanvasViewportTransform viewport,
  ) async {
    if (widget.isCropping) return;

    final imagePt = viewport.toImageCoordinates(details.localPosition);
    final now = DateTime.now();
    final hit = _hitTestTopAnnotation(imagePt, viewport.scale);
    final isDoubleTap =
        hit != null &&
        hit.tool == AnnotationTool.text &&
        _lastTapTime != null &&
        _lastTapImagePoint != null &&
        _lastTappedAnnotationId == hit.id &&
        now.difference(_lastTapTime!) <= const Duration(milliseconds: 450) &&
        (imagePt - _lastTapImagePoint!).distance <= 24.0;

    _lastTapTime = now;
    _lastTapImagePoint = imagePt;
    _lastTappedAnnotationId = hit?.id;

    if (isDoubleTap &&
        (widget.selectedTool == AnnotationTool.select ||
            widget.selectedTool == AnnotationTool.text)) {
      _lastTapTime = null;
      final editedText = await showTextAnnotationDialog(
        context,
        initialText: hit.text ?? '',
      );
      if (!mounted) return;
      if (editedText != null &&
          editedText.trim().isNotEmpty &&
          editedText.trim() != (hit.text ?? '')) {
        widget.onUpdateAnnotation?.call(hit.copyWith(text: editedText.trim()));
      }
      return;
    }

    if (widget.selectedTool == AnnotationTool.select) {
      widget.onSelectAnnotation?.call(hit?.id);
      return;
    }

    if (widget.selectedTool == AnnotationTool.stepCounter) {
      final effectiveStroke =
          widget.strokeWidth / viewport.scale.clamp(0.25, 1.5);
      var maxStep = 0;
      for (final ann in widget.captureItem.annotations) {
        if (ann.tool == AnnotationTool.stepCounter) {
          final parsed = int.tryParse(ann.text ?? '') ?? 0;
          if (parsed > maxStep) maxStep = parsed;
        }
      }

      widget.onAddAnnotation(
        AnnotationItem(
          id: 'ann_${DateTime.now().microsecondsSinceEpoch}',
          tool: AnnotationTool.stepCounter,
          color: widget.selectedColor,
          strokeWidth: effectiveStroke,
          points: [imagePt],
          text: '${maxStep + 1}',
        ),
      );
      return;
    }

    if (widget.selectedTool != AnnotationTool.text) return;

    final effectiveStroke =
        widget.strokeWidth / viewport.scale.clamp(0.25, 1.5);
    final enteredText = await showTextAnnotationDialog(context);
    if (!mounted) return;
    if (enteredText != null && enteredText.trim().isNotEmpty) {
      widget.onAddAnnotation(
        AnnotationItem(
          id: 'ann_${DateTime.now().microsecondsSinceEpoch}',
          tool: AnnotationTool.text,
          color: widget.selectedColor,
          strokeWidth: effectiveStroke,
          points: [imagePt],
          text: enteredText.trim(),
        ),
      );
    }
  }

  MouseCursor _resolveCursor() {
    if (widget.isCropping) {
      return SystemMouseCursors.precise;
    }
    switch (widget.selectedTool) {
      case AnnotationTool.select:
        return _draggingAnnotationPreview != null
            ? SystemMouseCursors.grabbing
            : SystemMouseCursors.grab;
      case AnnotationTool.stepCounter:
        return SystemMouseCursors.click;
      case AnnotationTool.text:
        return SystemMouseCursors.text;
      case AnnotationTool.pen:
      case AnnotationTool.highlighter:
      case AnnotationTool.rectangle:
      case AnnotationTool.ellipse:
      case AnnotationTool.arrow:
      case AnnotationTool.redaction:
      case AnnotationTool.blur:
        return SystemMouseCursors.precise;
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = _viewportFor(constraints);

        return Stack(
          children: [
            Listener(
              onPointerSignal: (event) {
                if (event is! PointerScrollEvent) return;
                final keys = HardwareKeyboard.instance;
                if (keys.isControlPressed || keys.isMetaPressed) {
                  if (event.scrollDelta.dy == 0) return;
                  final factor = event.scrollDelta.dy < 0 ? 1.12 : 1 / 1.12;
                  _setZoom(
                    _zoom * factor,
                    viewport,
                    focalViewportPoint: event.localPosition,
                  );
                } else if (_zoom > 1.0) {
                  setState(() {
                    _panOffset = viewport.clampPan(
                      _panOffset - event.scrollDelta,
                    );
                  });
                }
              },
              child: MouseRegion(
                cursor: _resolveCursor(),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {},
                  onTapUp: (d) => _handleTapUp(d, viewport),
                  onPanStart: (d) => _handlePanStart(d, viewport),
                  onPanUpdate: (d) => _handlePanUpdate(d, viewport),
                  onPanEnd: _handlePanEnd,
                  onPanCancel: _resetTransientInteractionState,
                  child: ClipRect(
                    child: CustomPaint(
                      size: Size(constraints.maxWidth, constraints.maxHeight),
                      painter: CaptureCanvasPainter(
                        captureItem: widget.captureItem,
                        activeAnnotation: _activeDraft,
                        draggingPreview: _draggingAnnotationPreview,
                        selectedAnnotationId: widget.selectedAnnotationId,
                        imageOrigin: viewport.imageOrigin,
                        scale: viewport.scale,
                        isCropping: widget.isCropping,
                        cropRect: widget.cropRect,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (!widget.isCropping)
              Positioned(
                right: 16,
                bottom: 16,
                child: CanvasZoomControls(
                  zoom: _zoom,
                  minZoom: CanvasViewportTransform.minZoom,
                  maxZoom: CanvasViewportTransform.maxZoom,
                  showDeleteSelected:
                      widget.selectedTool == AnnotationTool.select &&
                      widget.selectedAnnotationId != null,
                  onDeleteSelected: widget.selectedAnnotationId == null
                      ? null
                      : () => widget.onDeleteAnnotation?.call(
                          widget.selectedAnnotationId!,
                        ),
                  onZoomOut: () => _setZoom(_zoom / 1.25, viewport),
                  onResetZoom: _resetZoom,
                  onZoomIn: () => _setZoom(_zoom * 1.25, viewport),
                ),
              ),
            if (widget.isCropping)
              Positioned(
                left: 0,
                right: 0,
                bottom: 16,
                child: Center(
                  child: CanvasCropBar(
                    cropRect: widget.cropRect,
                    onApplyCrop: widget.onApplyCrop,
                    onCancelCrop: widget.onCancelCrop,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
