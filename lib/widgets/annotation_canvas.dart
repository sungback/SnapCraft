import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/annotation.dart';
import '../models/capture_item.dart';
import 'canvas_overlays.dart';
import 'canvas_painter.dart';
import 'canvas_viewport.dart';
import 'text_annotation_dialog.dart';

/// 캡처 이미지와 마크업을 화면에 표시하고, 그리기·선택·이동·자르기·줌/팬 제스처를 처리하는 캔버스 위젯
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
  State<AnnotationCanvas> createState() => _AnnotationCanvasState();
}

class _AnnotationCanvasState extends State<AnnotationCanvas> {
  AnnotationItem? _activeDraft;
  AnnotationItem? _draggingAnnotationOriginal;
  AnnotationItem? _draggingAnnotationPreview;
  Offset? _dragStartImagePoint;
  bool _isPanningCanvas = false;
  Offset? _cropStartPoint;

  double _zoom = 1.0;
  Offset _panOffset = Offset.zero;

  void _resetTransientInteractionState() {
    if (_activeDraft == null &&
        _draggingAnnotationOriginal == null &&
        _draggingAnnotationPreview == null &&
        _dragStartImagePoint == null &&
        !_isPanningCanvas &&
        _cropStartPoint == null) {
      return;
    }
    setState(() {
      _activeDraft = null;
      _draggingAnnotationOriginal = null;
      _draggingAnnotationPreview = null;
      _dragStartImagePoint = null;
      _isPanningCanvas = false;
      _cropStartPoint = null;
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
      _dragStartImagePoint = null;
      _isPanningCanvas = false;
      _cropStartPoint = null;
    } else if (oldWidget.selectedTool != widget.selectedTool ||
        oldWidget.isCropping != widget.isCropping) {
      _activeDraft = null;
      _draggingAnnotationOriginal = null;
      _draggingAnnotationPreview = null;
      _dragStartImagePoint = null;
      _isPanningCanvas = false;
      _cropStartPoint = null;
    }
  }

  CanvasViewportTransform _viewportFor(BoxConstraints constraints) {
    return CanvasViewportTransform(
      imageWidth: widget.captureItem.width,
      imageHeight: widget.captureItem.height,
      viewportSize: Size(constraints.maxWidth, constraints.maxHeight),
      zoom: _zoom,
      panOffset: _panOffset,
    );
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

  /// 드래그 시작 처리:
  /// 자르기 모드 → 선택 도구(주석 이동 또는 캔버스 팬) → 자유곡선/도형 그리기 순으로 분기합니다.
  void _handlePanStart(
    DragStartDetails details,
    CanvasViewportTransform viewport,
  ) {
    final startPt = viewport.toImageCoordinates(details.localPosition);

    if (widget.isCropping) {
      _cropStartPoint = startPt;
      widget.onCropRectChanged?.call(Rect.fromPoints(startPt, startPt));
      return;
    }

    if (widget.selectedTool == AnnotationTool.select) {
      final hit = _hitTestTopAnnotation(startPt, viewport.scale);
      if (hit != null) {
        widget.onSelectAnnotation?.call(hit.id);
        setState(() {
          _draggingAnnotationOriginal = hit;
          _draggingAnnotationPreview = hit;
          _dragStartImagePoint = startPt;
          _isPanningCanvas = false;
        });
      } else {
        widget.onSelectAnnotation?.call(null);
        setState(() {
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

  /// 드래그 진행 처리:
  /// 펜/형광펜은 모든 경유점을 누적하고, 사각형·화살표·보안 가림·블러는 시작점과 현재 끝점만 유지합니다.
  void _handlePanUpdate(
    DragUpdateDetails details,
    CanvasViewportTransform viewport,
  ) {
    if (widget.isCropping) {
      final start = _cropStartPoint;
      if (start == null) return;
      final current = viewport.toImageCoordinates(details.localPosition);
      widget.onCropRectChanged?.call(Rect.fromPoints(start, current));
      return;
    }

    if (widget.selectedTool == AnnotationTool.select) {
      if (_draggingAnnotationOriginal != null && _dragStartImagePoint != null) {
        final current = viewport.toImageCoordinates(details.localPosition);
        final delta = current - _dragStartImagePoint!;
        setState(() {
          _draggingAnnotationPreview = _draggingAnnotationOriginal!.translated(
            delta,
          );
        });
      } else if (_isPanningCanvas) {
        setState(() {
          _panOffset = viewport.clampPan(_panOffset + details.delta);
        });
      }
      return;
    }

    final draft = _activeDraft;
    if (draft == null) return;

    final pt = viewport.toImageCoordinates(details.localPosition);
    setState(() {
      if (draft.tool == AnnotationTool.pen ||
          draft.tool == AnnotationTool.highlighter) {
        _activeDraft = draft.copyWith(points: [...draft.points, pt]);
      } else {
        _activeDraft = draft.copyWith(points: [draft.points.first, pt]);
      }
    });
  }

  /// 드래그 종료 시 임시 초안(`_activeDraft`)이나 이동 미리보기를 확정해 상위 컨트롤러로 전달합니다.
  void _handlePanEnd(DragEndDetails details) {
    if (widget.isCropping) {
      _cropStartPoint = null;
      return;
    }

    if (widget.selectedTool == AnnotationTool.select) {
      final preview = _draggingAnnotationPreview;
      final original = _draggingAnnotationOriginal;
      setState(() {
        _draggingAnnotationOriginal = null;
        _draggingAnnotationPreview = null;
        _dragStartImagePoint = null;
        _isPanningCanvas = false;
      });
      if (preview != null &&
          original != null &&
          !identical(preview, original) &&
          preview.points.isNotEmpty &&
          original.points.isNotEmpty &&
          preview.points.first != original.points.first) {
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
  /// 선택 도구는 해당 위치 주석을 선택하고, 번호/텍스트 도구는 클릭 위치에 스탬프나 입력창을 띄웁니다.
  Future<void> _handleTapUp(
    TapUpDetails details,
    CanvasViewportTransform viewport,
  ) async {
    if (widget.isCropping) return;

    final imagePt = viewport.toImageCoordinates(details.localPosition);

    if (widget.selectedTool == AnnotationTool.select) {
      final hit = _hitTestTopAnnotation(imagePt, viewport.scale);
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
