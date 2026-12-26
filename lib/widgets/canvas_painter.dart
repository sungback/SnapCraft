import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/annotation.dart';
import '../models/capture_item.dart';
import '../services/scene_renderer.dart';
import '../theme/app_colors.dart';

/// 캡처 이미지, 마크업 초안/드래그 미리보기, 선택 박스, 자르기 영역을 그리는 `CustomPainter`
class CaptureCanvasPainter extends CustomPainter {
  final CaptureItem captureItem;
  final AnnotationItem? activeAnnotation;
  final AnnotationItem? draggingPreview;
  final String? selectedAnnotationId;
  final Offset imageOrigin;
  final double scale;
  final bool isCropping;
  final Rect? cropRect;
  final List<AnnotationItem> _annotationsSnapshot;

  CaptureCanvasPainter({
    required this.captureItem,
    required this.activeAnnotation,
    required this.draggingPreview,
    required this.selectedAnnotationId,
    required this.imageOrigin,
    required this.scale,
    this.isCropping = false,
    this.cropRect,
  }) : _annotationsSnapshot = List<AnnotationItem>.unmodifiable(
         captureItem.annotations,
       );

  @override
  void paint(Canvas canvas, Size size) {
    final image = captureItem.decodedImageOrNull;
    if (image == null) return;

    final scaledRect = Rect.fromLTWH(
      imageOrigin.dx,
      imageOrigin.dy,
      captureItem.width * scale,
      captureItem.height * scale,
    );

    // 1. 캔버스 배경 위 이미지 그림자(화면 좌표 기준)
    canvas.drawRect(
      scaledRect.shift(const Offset(0, 8)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.45)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18),
    );

    // 2. 원본 이미지 픽셀 좌표계로 변환한 뒤 이미지 + 모든 마크업을 공용 렌더러로 그립니다.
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
      image: image,
      annotations: renderedAnnotations,
      activeAnnotation: activeAnnotation,
    );

    if (!isCropping && activeAnnotation?.tool == AnnotationTool.blur) {
      final imageRect = Rect.fromLTWH(
        0,
        0,
        captureItem.width.toDouble(),
        captureItem.height.toDouble(),
      );
      final previewRect = activeAnnotation!.boundingRect.intersect(imageRect);
      if (!previewRect.isEmpty) {
        canvas.drawRect(
          previewRect,
          Paint()
            ..color = AppColors.accent.withValues(alpha: 0.85)
            ..strokeWidth = 1.5 / scale
            ..style = PaintingStyle.stroke,
        );
      }
    }

    // 3. 선택된 주석 주변에 파란색 테두리와 네 모서리 핸들을 그립니다.
    if (!isCropping && selectedAnnotationId != null) {
      _paintSelectionBox(canvas, renderedAnnotations);
    }

    // 4. 자르기 영역 바깥을 어둡게 가리고 흰색 ㄱ자 모서리 가이드를 그립니다.
    if (isCropping && cropRect != null && !cropRect!.isEmpty) {
      _paintCropOverlay(canvas);
    }

    canvas.restore();

    // 5. 이미지 외곽 테두리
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
      ..color = AppColors.primary
      ..strokeWidth = 2.0 / scale
      ..style = PaintingStyle.stroke;
    canvas.drawRect(bounds, selectPaint);

    final handleSize = 6.0 / scale;
    final handlePaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    final handleCenters = selected.isResizable
        ? selected.resizeHandles.values
        : [
            bounds.topLeft,
            bounds.topRight,
            bounds.bottomLeft,
            bounds.bottomRight,
          ];
    for (final corner in handleCenters) {
      if (selected.tool == AnnotationTool.arrow) {
        canvas.drawCircle(corner, handleSize * 0.65, handlePaint);
        canvas.drawCircle(corner, handleSize * 0.65, selectPaint);
      } else {
        final handleRect = Rect.fromCenter(
          center: corner,
          width: handleSize,
          height: handleSize,
        );
        canvas.drawRect(handleRect, handlePaint);
        canvas.drawRect(handleRect, selectPaint);
      }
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
      ..color = AppColors.primary
      ..strokeWidth = 2.0 / scale
      ..style = PaintingStyle.stroke;
    canvas.drawRect(clamped, borderPaint);

    final handleLength = math.min(
      16.0 / scale,
      math.min(clamped.width, clamped.height) / 2,
    );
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

    final edgeHandleSize = 5.0 / scale;
    final edgeHandleFill = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    for (final center in [
      clamped.topCenter,
      clamped.bottomCenter,
      clamped.centerLeft,
      clamped.centerRight,
    ]) {
      final r = Rect.fromCenter(
        center: center,
        width: edgeHandleSize,
        height: edgeHandleSize,
      );
      canvas.drawRect(r, edgeHandleFill);
      canvas.drawRect(r, borderPaint);
    }
  }

  @override
  bool shouldRepaint(covariant CaptureCanvasPainter oldDelegate) {
    return !identical(oldDelegate.captureItem, captureItem) ||
        !listEquals(oldDelegate._annotationsSnapshot, _annotationsSnapshot) ||
        !identical(oldDelegate.activeAnnotation, activeAnnotation) ||
        !identical(oldDelegate.draggingPreview, draggingPreview) ||
        oldDelegate.selectedAnnotationId != selectedAnnotationId ||
        oldDelegate.imageOrigin != imageOrigin ||
        oldDelegate.scale != scale ||
        oldDelegate.isCropping != isCropping ||
        oldDelegate.cropRect != cropRect;
  }
}
