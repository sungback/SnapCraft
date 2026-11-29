import 'package:flutter/material.dart';

import '../models/annotation.dart';
import '../models/capture_item.dart';
import '../services/scene_renderer.dart';

class CaptureCanvasPainter extends CustomPainter {
  final CaptureItem captureItem;
  final AnnotationItem? activeAnnotation;
  final AnnotationItem? draggingPreview;
  final String? selectedAnnotationId;
  final Offset imageOrigin;
  final double scale;
  final bool isCropping;
  final Rect? cropRect;

  CaptureCanvasPainter({
    required this.captureItem,
    required this.activeAnnotation,
    required this.draggingPreview,
    required this.selectedAnnotationId,
    required this.imageOrigin,
    required this.scale,
    this.isCropping = false,
    this.cropRect,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final scaledRect = Rect.fromLTWH(
      imageOrigin.dx,
      imageOrigin.dy,
      captureItem.width * scale,
      captureItem.height * scale,
    );

    canvas.drawRect(
      scaledRect.shift(const Offset(0, 8)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.45)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18),
    );

    canvas.save();
    canvas.translate(imageOrigin.dx, imageOrigin.dy);
    canvas.scale(scale, scale);

    final renderedAnnotations = draggingPreview == null
        ? captureItem.annotations
        : captureItem.annotations
              .map((a) => a.id == draggingPreview!.id ? draggingPreview! : a)
              .toList(growable: false);

    SceneRenderer.paintCaptureScene(
      canvas: canvas,
      image: captureItem.decodedImage,
      annotations: renderedAnnotations,
      activeAnnotation: activeAnnotation,
    );

    if (!isCropping && selectedAnnotationId != null) {
      _paintSelectionBox(canvas, renderedAnnotations);
    }

    if (isCropping && cropRect != null && !cropRect!.isEmpty) {
      _paintCropOverlay(canvas);
    }

    canvas.restore();

    canvas.drawRect(
      scaledRect,
      Paint()
        ..color = Colors.white24
        ..strokeWidth = 1.0
        ..style = PaintingStyle.stroke,
    );
  }

  void _paintSelectionBox(
    Canvas canvas,
    List<AnnotationItem> renderedAnnotations,
  ) {
    AnnotationItem? selected;
    for (final a in renderedAnnotations) {
      if (a.id == selectedAnnotationId) {
        selected = a;
        break;
      }
    }
    if (selected == null) return;

    final bounds = selected.hitBounds;
    final selectPaint = Paint()
      ..color = const Color(0xFF3B82F6)
      ..strokeWidth = 2.0 / scale
      ..style = PaintingStyle.stroke;
    canvas.drawRect(bounds, selectPaint);

    final handleSize = 6.0 / scale;
    final handlePaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    for (final corner in [
      bounds.topLeft,
      bounds.topRight,
      bounds.bottomLeft,
      bounds.bottomRight,
    ]) {
      final handleRect = Rect.fromCenter(
        center: corner,
        width: handleSize,
        height: handleSize,
      );
      canvas.drawRect(handleRect, handlePaint);
      canvas.drawRect(handleRect, selectPaint);
    }
  }

  void _paintCropOverlay(Canvas canvas) {
    final imageRect = Rect.fromLTWH(
      0,
      0,
      captureItem.width.toDouble(),
      captureItem.height.toDouble(),
    );
    final clamped = cropRect!.intersect(imageRect);
    if (clamped.isEmpty) return;

    final dimPath = Path.combine(
      PathOperation.difference,
      Path()..addRect(imageRect),
      Path()..addRect(clamped),
    );
    canvas.drawPath(
      dimPath,
      Paint()..color = Colors.black.withValues(alpha: 0.65),
    );

    final borderPaint = Paint()
      ..color = const Color(0xFF3B82F6)
      ..strokeWidth = 2.0 / scale
      ..style = PaintingStyle.stroke;
    canvas.drawRect(clamped, borderPaint);

    final handleLength = 16.0 / scale;
    final handlePaint = Paint()
      ..color = Colors.white
      ..strokeWidth = 3.5 / scale
      ..strokeCap = StrokeCap.square
      ..style = PaintingStyle.stroke;

    canvas.drawLine(
      clamped.topLeft,
      clamped.topLeft + Offset(handleLength, 0),
      handlePaint,
    );
    canvas.drawLine(
      clamped.topLeft,
      clamped.topLeft + Offset(0, handleLength),
      handlePaint,
    );
    canvas.drawLine(
      clamped.topRight,
      clamped.topRight - Offset(handleLength, 0),
      handlePaint,
    );
    canvas.drawLine(
      clamped.topRight,
      clamped.topRight + Offset(0, handleLength),
      handlePaint,
    );
    canvas.drawLine(
      clamped.bottomLeft,
      clamped.bottomLeft + Offset(handleLength, 0),
      handlePaint,
    );
    canvas.drawLine(
      clamped.bottomLeft,
      clamped.bottomLeft - Offset(0, handleLength),
      handlePaint,
    );
    canvas.drawLine(
      clamped.bottomRight,
      clamped.bottomRight - Offset(handleLength, 0),
      handlePaint,
    );
    canvas.drawLine(
      clamped.bottomRight,
      clamped.bottomRight - Offset(0, handleLength),
      handlePaint,
    );
  }

  @override
  bool shouldRepaint(covariant CaptureCanvasPainter oldDelegate) => true;
}
