import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/annotation.dart';
import '../models/capture_item.dart';
import 'canvas_overlays.dart';
import 'canvas_painter.dart';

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
  static const double _minZoom = 0.5;
  static const double _maxZoom = 5.0;

  AnnotationItem? _activeDraft;
  AnnotationItem? _draggingAnnotationOriginal;
  AnnotationItem? _draggingAnnotationPreview;
  Offset? _dragStartImagePoint;
  bool _isPanningCanvas = false;
  Offset? _cropStartPoint;

  double _zoom = 1.0;
  Offset _panOffset = Offset.zero;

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
    }
  }

  double _baseScaleFor(BoxConstraints constraints) {
    final availW = math.max(100.0, constraints.maxWidth - 40);
    final availH = math.max(100.0, constraints.maxHeight - 40);
    return math.min(
      availW / widget.captureItem.width,
      availH / widget.captureItem.height,
    );
  }

  Offset _imageOriginInViewport(BoxConstraints constraints, double scale) {
    final scaledW = widget.captureItem.width * scale;
    final scaledH = widget.captureItem.height * scale;
    return Offset(
      (constraints.maxWidth - scaledW) / 2 + _panOffset.dx,
      (constraints.maxHeight - scaledH) / 2 + _panOffset.dy,
    );
  }

  Offset _clampPan(Offset pan, BoxConstraints constraints, double scale) {
    final scaledW = widget.captureItem.width * scale;
    final scaledH = widget.captureItem.height * scale;
    final maxPanX = math.max(0.0, scaledW * 0.5 + constraints.maxWidth * 0.25);
    final maxPanY = math.max(0.0, scaledH * 0.5 + constraints.maxHeight * 0.25);
    return Offset(
      pan.dx.clamp(-maxPanX, maxPanX),
      pan.dy.clamp(-maxPanY, maxPanY),
    );
  }

  void _setZoom(
    double nextZoom,
    BoxConstraints constraints, {
    Offset? focalViewportPoint,
  }) {
    final clampedZoom = nextZoom.clamp(_minZoom, _maxZoom);
    if ((clampedZoom - _zoom).abs() < 0.001) return;

    final baseScale = _baseScaleFor(constraints);
    final oldScale = baseScale * _zoom;
    final newScale = baseScale * clampedZoom;

    var nextPan = _panOffset;
    if (focalViewportPoint != null) {
      final oldOrigin = _imageOriginInViewport(constraints, oldScale);
      final imagePt = (focalViewportPoint - oldOrigin) / oldScale;
      final newCenterOrigin = Offset(
        (constraints.maxWidth - widget.captureItem.width * newScale) / 2,
        (constraints.maxHeight - widget.captureItem.height * newScale) / 2,
      );
      nextPan = focalViewportPoint - newCenterOrigin - imagePt * newScale;
    }

    setState(() {
      _zoom = clampedZoom;
      _panOffset = _clampPan(nextPan, constraints, newScale);
    });
  }

  void _resetZoom() {
    setState(() {
      _zoom = 1.0;
      _panOffset = Offset.zero;
    });
  }

  Offset _toImageCoordinates(
    Offset localPosition,
    Offset imageOrigin,
    double scale,
  ) {
    final x = ((localPosition.dx - imageOrigin.dx) / scale).clamp(
      0.0,
      widget.captureItem.width.toDouble(),
    );
    final y = ((localPosition.dy - imageOrigin.dy) / scale).clamp(
      0.0,
      widget.captureItem.height.toDouble(),
    );
    return Offset(x, y);
  }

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

  void _handlePanStart(
    DragStartDetails details,
    Offset imageOrigin,
    double scale,
  ) {
    if (widget.isCropping) {
      final startPt = _toImageCoordinates(
        details.localPosition,
        imageOrigin,
        scale,
      );
      _cropStartPoint = startPt;
      widget.onCropRectChanged?.call(Rect.fromPoints(startPt, startPt));
      return;
    }

    if (widget.selectedTool == AnnotationTool.select) {
      final startPt = _toImageCoordinates(
        details.localPosition,
        imageOrigin,
        scale,
      );
      final hit = _hitTestTopAnnotation(startPt, scale);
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

    final startPt = _toImageCoordinates(
      details.localPosition,
      imageOrigin,
      scale,
    );
    final effectiveStroke = widget.strokeWidth / scale.clamp(0.25, 1.5);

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

  void _handlePanUpdate(
    DragUpdateDetails details,
    Offset imageOrigin,
    double scale,
    BoxConstraints constraints,
  ) {
    if (widget.isCropping) {
      final start = _cropStartPoint;
      if (start == null) return;
      final current = _toImageCoordinates(
        details.localPosition,
        imageOrigin,
        scale,
      );
      widget.onCropRectChanged?.call(Rect.fromPoints(start, current));
      return;
    }

    if (widget.selectedTool == AnnotationTool.select) {
      if (_draggingAnnotationOriginal != null && _dragStartImagePoint != null) {
        final current = _toImageCoordinates(
          details.localPosition,
          imageOrigin,
          scale,
        );
        final delta = current - _dragStartImagePoint!;
        setState(() {
          _draggingAnnotationPreview = _draggingAnnotationOriginal!.translated(
            delta,
          );
        });
      } else if (_isPanningCanvas) {
        setState(() {
          _panOffset = _clampPan(
            _panOffset + details.delta,
            constraints,
            scale,
          );
        });
      }
      return;
    }

    final draft = _activeDraft;
    if (draft == null) return;

    final pt = _toImageCoordinates(details.localPosition, imageOrigin, scale);
    setState(() {
      if (draft.tool == AnnotationTool.pen ||
          draft.tool == AnnotationTool.highlighter) {
        _activeDraft = draft.copyWith(points: [...draft.points, pt]);
      } else {
        _activeDraft = draft.copyWith(points: [draft.points.first, pt]);
      }
    });
  }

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
      if (preview != null && original != null) {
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

  Future<void> _handleTapUp(
    TapUpDetails details,
    Offset imageOrigin,
    double scale,
  ) async {
    if (widget.isCropping) return;

    final imagePt = _toImageCoordinates(
      details.localPosition,
      imageOrigin,
      scale,
    );

    if (widget.selectedTool == AnnotationTool.select) {
      final hit = _hitTestTopAnnotation(imagePt, scale);
      widget.onSelectAnnotation?.call(hit?.id);
      return;
    }

    if (widget.selectedTool == AnnotationTool.stepCounter) {
      final effectiveStroke = widget.strokeWidth / scale.clamp(0.25, 1.5);
      final count = widget.captureItem.annotations
          .where((a) => a.tool == AnnotationTool.stepCounter)
          .length;

      widget.onAddAnnotation(
        AnnotationItem(
          id: 'ann_${DateTime.now().microsecondsSinceEpoch}',
          tool: AnnotationTool.stepCounter,
          color: widget.selectedColor,
          strokeWidth: effectiveStroke,
          points: [imagePt],
          text: '${count + 1}',
        ),
      );
      return;
    }

    if (widget.selectedTool != AnnotationTool.text) return;

    final effectiveStroke = widget.strokeWidth / scale.clamp(0.25, 1.5);
    final controller = TextEditingController();
    final enteredText = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF222530),
        title: const Text(
          '텍스트 주석 추가',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 3,
          minLines: 1,
          decoration: const InputDecoration(
            hintText: '이미지에 표시할 텍스트를 입력하세요',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (value) => Navigator.of(context).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('추가'),
          ),
        ],
      ),
    );

    // Wait for the dialog route to release its text field before disposal.
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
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
        return SystemMouseCursors.precise;
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final baseScale = _baseScaleFor(constraints);
        final scale = baseScale * _zoom;
        final imageOrigin = _imageOriginInViewport(constraints, scale);

        return Stack(
          children: [
            Listener(
              onPointerSignal: (event) {
                if (event is! PointerScrollEvent) return;
                final keys = HardwareKeyboard.instance;
                if (keys.isControlPressed || keys.isMetaPressed) {
                  final factor = event.scrollDelta.dy < 0 ? 1.12 : 1 / 1.12;
                  _setZoom(
                    _zoom * factor,
                    constraints,
                    focalViewportPoint: event.localPosition,
                  );
                } else if (_zoom > 1.0) {
                  setState(() {
                    _panOffset = _clampPan(
                      _panOffset - event.scrollDelta,
                      constraints,
                      scale,
                    );
                  });
                }
              },
              child: MouseRegion(
                cursor: _resolveCursor(),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {},
                  onTapUp: (d) => _handleTapUp(d, imageOrigin, scale),
                  onPanStart: (d) => _handlePanStart(d, imageOrigin, scale),
                  onPanUpdate: (d) =>
                      _handlePanUpdate(d, imageOrigin, scale, constraints),
                  onPanEnd: _handlePanEnd,
                  child: ClipRect(
                    child: CustomPaint(
                      size: Size(constraints.maxWidth, constraints.maxHeight),
                      painter: CaptureCanvasPainter(
                        captureItem: widget.captureItem,
                        activeAnnotation: _activeDraft,
                        draggingPreview: _draggingAnnotationPreview,
                        selectedAnnotationId: widget.selectedAnnotationId,
                        imageOrigin: imageOrigin,
                        scale: scale,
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
                  minZoom: _minZoom,
                  maxZoom: _maxZoom,
                  showDeleteSelected:
                      widget.selectedTool == AnnotationTool.select &&
                      widget.selectedAnnotationId != null,
                  onDeleteSelected: widget.selectedAnnotationId == null
                      ? null
                      : () => widget.onDeleteAnnotation?.call(
                          widget.selectedAnnotationId!,
                        ),
                  onZoomOut: () => _setZoom(_zoom / 1.25, constraints),
                  onResetZoom: _resetZoom,
                  onZoomIn: () => _setZoom(_zoom * 1.25, constraints),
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
