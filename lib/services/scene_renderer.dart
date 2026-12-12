import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../models/annotation.dart';

/// 원본 이미지와 모든 마크업(보안 가림 포함)을 Canvas에 렌더링합니다.
/// 실시간 캔버스와 PNG 내보내기가 동일한 렌더링 결과를 보장하기 위해 공용으로 사용됩니다.
class SceneRenderer {
  SceneRenderer._();

  static void paintCaptureScene({
    required Canvas canvas,
    required ui.Image image,
    required List<AnnotationItem> annotations,
    AnnotationItem? activeAnnotation,
  }) {
    final imageRect = Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );

    // 1. 기본 이미지 렌더링
    canvas.drawImage(
      image,
      Offset.zero,
      Paint()..filterQuality = FilterQuality.high,
    );

    final allItems = <AnnotationItem>[...annotations, ?activeAnnotation];

    // 2. 일반 주석은 추가한 순서대로 렌더링합니다.
    for (final item in allItems) {
      switch (item.tool) {
        case AnnotationTool.select:
          break;
        case AnnotationTool.pen:
          _drawFreehand(canvas, item, isHighlighter: false);
          break;
        case AnnotationTool.highlighter:
          _drawFreehand(canvas, item, isHighlighter: true);
          break;
        case AnnotationTool.rectangle:
          _drawRectangle(canvas, item);
          break;
        case AnnotationTool.ellipse:
          _drawEllipse(canvas, item);
          break;
        case AnnotationTool.arrow:
          _drawArrow(canvas, item);
          break;
        case AnnotationTool.text:
          _drawText(canvas, item);
          break;
        case AnnotationTool.stepCounter:
          _drawStepCounter(canvas, item);
          break;
        case AnnotationTool.blur:
          _drawBlur(canvas, image, imageRect, item);
          break;
        case AnnotationTool.redaction:
          // Apply last so the mask remains opaque above all other annotations.
          break;
      }
    }

    // 3. 보안 가림은 항상 마지막에 적용하여 다른 주석이 원본을 다시 드러내지 못하게 합니다.
    for (final item in allItems) {
      if (item.tool != AnnotationTool.redaction) continue;
      final rect = item.boundingRect.intersect(imageRect);
      if (rect.isEmpty) continue;
      // Cover every touched source pixel, including fractional drag boundaries.
      final pixelRect = Rect.fromLTRB(
        rect.left.floorToDouble(),
        rect.top.floorToDouble(),
        rect.right.ceilToDouble(),
        rect.bottom.ceilToDouble(),
      );
      canvas.drawRect(
        pixelRect,
        Paint()
          ..color = Colors.black
          ..style = PaintingStyle.fill
          ..isAntiAlias = false
          ..blendMode = BlendMode.src,
      );
    }
  }

  static void _drawBlur(
    Canvas canvas,
    ui.Image image,
    Rect imageRect,
    AnnotationItem item,
  ) {
    final rect = item.boundingRect.intersect(imageRect);
    if (rect.isEmpty) return;

    final pixelRect = Rect.fromLTRB(
      rect.left.floorToDouble(),
      rect.top.floorToDouble(),
      rect.right.ceilToDouble(),
      rect.bottom.ceilToDouble(),
    );
    final sigma = item.blurSigma;
    final paddedRect = pixelRect.inflate(sigma * 3).intersect(imageRect);
    if (paddedRect.isEmpty) return;

    canvas.save();
    canvas.clipRect(pixelRect);
    canvas.drawImageRect(
      image,
      paddedRect,
      paddedRect,
      Paint()
        ..filterQuality = FilterQuality.high
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: sigma,
          sigmaY: sigma,
          tileMode: ui.TileMode.clamp,
        ),
    );
    canvas.restore();
  }

  static void _drawFreehand(
    Canvas canvas,
    AnnotationItem item, {
    required bool isHighlighter,
  }) {
    if (item.points.isEmpty) return;

    final paint = Paint()
      ..color = isHighlighter ? item.color.withValues(alpha: 0.36) : item.color
      ..strokeWidth = isHighlighter ? item.strokeWidth * 3.2 : item.strokeWidth
      ..strokeCap = isHighlighter ? StrokeCap.square : StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    if (item.points.length == 1) {
      canvas.drawPoints(ui.PointMode.points, item.points, paint);
      return;
    }

    final path = Path()..moveTo(item.points.first.dx, item.points.first.dy);
    for (int i = 1; i < item.points.length; i++) {
      final p0 = item.points[i - 1];
      final p1 = item.points[i];
      final mid = Offset((p0.dx + p1.dx) / 2, (p0.dy + p1.dy) / 2);
      path.quadraticBezierTo(p0.dx, p0.dy, mid.dx, mid.dy);
    }
    path.lineTo(item.points.last.dx, item.points.last.dy);
    canvas.drawPath(path, paint);
  }

  static void _drawRectangle(Canvas canvas, AnnotationItem item) {
    if (item.points.length < 2) return;
    final rect = item.boundingRect;
    final paint = Paint()
      ..color = item.color
      ..strokeWidth = item.strokeWidth
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;

    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(4));
    canvas.drawRRect(rrect, paint);
  }

  static void _drawEllipse(Canvas canvas, AnnotationItem item) {
    if (item.points.length < 2) return;
    final rect = item.boundingRect;
    final paint = Paint()
      ..color = item.color
      ..strokeWidth = item.strokeWidth
      ..style = PaintingStyle.stroke;

    canvas.drawOval(rect, paint);
  }

  static void _drawArrow(Canvas canvas, AnnotationItem item) {
    if (item.points.length < 2) return;
    final start = item.points.first;
    final end = item.points.last;
    final delta = end - start;
    if (delta.distance < 4) return;

    final strokePaint = Paint()
      ..color = item.color
      ..strokeWidth = item.strokeWidth
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final fillPaint = Paint()
      ..color = item.color
      ..style = PaintingStyle.fill;

    final angle = delta.direction;
    final headLength = (item.strokeWidth * 4.2).clamp(14.0, 38.0);
    const headAngle = 0.48; // 약 27.5도

    final shaftEnd = Offset(
      end.dx - headLength * 0.7 * math.cos(angle),
      end.dy - headLength * 0.7 * math.sin(angle),
    );
    canvas.drawLine(start, shaftEnd, strokePaint);

    final p1 = Offset(
      end.dx - headLength * math.cos(angle - headAngle),
      end.dy - headLength * math.sin(angle - headAngle),
    );
    final p2 = Offset(
      end.dx - headLength * math.cos(angle + headAngle),
      end.dy - headLength * math.sin(angle + headAngle),
    );

    final headPath = Path()
      ..moveTo(end.dx, end.dy)
      ..lineTo(p1.dx, p1.dy)
      ..lineTo(p2.dx, p2.dy)
      ..close();

    canvas.drawPath(headPath, fillPaint);
  }

  static void _drawText(Canvas canvas, AnnotationItem item) {
    final text = item.text;
    if (text == null || text.trim().isEmpty || item.points.isEmpty) return;

    final position = item.points.first;
    final fontSize = item.textFontSize;

    final textSpan = TextSpan(
      text: text,
      style: TextStyle(
        color: item.color,
        fontSize: fontSize,
        fontWeight: FontWeight.w700,
        height: 1.2,
        shadows: const [
          Shadow(
            color: Colors.black54,
            offset: Offset(1.0, 1.0),
            blurRadius: 3.0,
          ),
        ],
      ),
    );

    final textPainter = TextPainter(
      text: textSpan,
      textDirection: TextDirection.ltr,
    );
    try {
      textPainter.layout();
      final bgRect = Rect.fromLTWH(
        position.dx - 8,
        position.dy - 4,
        textPainter.width + 16,
        textPainter.height + 8,
      );

      canvas.drawRRect(
        RRect.fromRectAndRadius(bgRect, const Radius.circular(6)),
        Paint()..color = Colors.black.withValues(alpha: 0.48),
      );

      textPainter.paint(canvas, position);
    } finally {
      textPainter.dispose();
    }
  }

  static void _drawStepCounter(Canvas canvas, AnnotationItem item) {
    if (item.points.isEmpty) return;
    final center = item.points.first;
    final text = item.text ?? '1';
    final radius = item.stepCounterRadius;

    // 1. 외곽 그림자
    canvas.drawCircle(
      center + const Offset(0, 1.5),
      radius,
      Paint()
        ..color = Colors.black45
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );

    // 2. 메인 채우기 원 (선택된 색상)
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = item.color
        ..style = PaintingStyle.fill,
    );

    // 3. 흰색 윤곽 테두리 (어떤 배경에서도 구분 가능)
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.92)
        ..strokeWidth = (radius * 0.12).clamp(1.5, 3.0)
        ..style = PaintingStyle.stroke,
    );

    // 4. 숫자 텍스트 (색상 밝기에 따라 텍스트 색상 자동 결정)
    final textColor = item.color.computeLuminance() > 0.55
        ? Colors.black87
        : Colors.white;

    final fontSize = (radius * 1.15).clamp(12.0, 32.0);
    final textSpan = TextSpan(
      text: text,
      style: TextStyle(
        color: textColor,
        fontSize: fontSize,
        fontWeight: FontWeight.w800,
        height: 1.0,
      ),
    );

    final textPainter = TextPainter(
      text: textSpan,
      textDirection: TextDirection.ltr,
    );
    try {
      textPainter.layout();
      final textOffset = Offset(
        center.dx - textPainter.width / 2,
        center.dy - textPainter.height / 2,
      );
      textPainter.paint(canvas, textOffset);
    } finally {
      textPainter.dispose();
    }
  }

  /// 내보내기 꾸미기(배경 패딩 · 둥근 모서리 · 드롭 섀도우)를 적용해 캔버스에 렌더링합니다.
  static void paintBeautifiedScene({
    required Canvas canvas,
    required ui.Image contentImage,
    double padding = 36.0,
    double borderRadius = 14.0,
  }) {
    final totalWidth = contentImage.width + padding * 2;
    final totalHeight = contentImage.height + padding * 2;
    final bgRect = Rect.fromLTWH(0, 0, totalWidth, totalHeight);

    final bgPaint = Paint()
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(totalWidth, totalHeight),
        const [Color(0xFF1E293B), Color(0xFF0F172A)],
      );
    canvas.drawRect(bgRect, bgPaint);

    final contentRect = Rect.fromLTWH(
      padding,
      padding,
      contentImage.width.toDouble(),
      contentImage.height.toDouble(),
    );
    final rrect = RRect.fromRectAndRadius(
      contentRect,
      Radius.circular(borderRadius),
    );

    canvas.drawRRect(
      rrect.shift(const Offset(0, 10)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.48)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18),
    );

    canvas.save();
    canvas.clipRRect(rrect);
    canvas.drawImage(
      contentImage,
      Offset(padding, padding),
      Paint()..filterQuality = FilterQuality.high,
    );
    canvas.restore();

    canvas.drawRRect(
      rrect,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.14)
        ..strokeWidth = 1.0
        ..style = PaintingStyle.stroke,
    );
  }
}
