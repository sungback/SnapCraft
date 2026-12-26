import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 캔버스 뷰포트의 줌/팬 상태와 화면-원본 이미지 좌표계 간 변환을 담당하는 순수 값 객체
class CanvasViewportTransform {
  static const double minZoom = 0.5;
  static const double maxZoom = 5.0;

  final int imageWidth;
  final int imageHeight;
  final Size viewportSize;
  final double zoom;
  final Offset panOffset;

  const CanvasViewportTransform({
    required this.imageWidth,
    required this.imageHeight,
    required this.viewportSize,
    required this.zoom,
    required this.panOffset,
  });

  double get baseScale {
    if (imageWidth <= 0 || imageHeight <= 0) return 1.0;
    final availW = math.max(100.0, viewportSize.width - 40);
    final availH = math.max(100.0, viewportSize.height - 40);
    return math.min(availW / imageWidth, availH / imageHeight);
  }

  double get scale => baseScale * zoom;

  Offset originForScale(double targetScale, {Offset? pan}) {
    final activePan = pan ?? panOffset;
    final scaledW = imageWidth * targetScale;
    final scaledH = imageHeight * targetScale;
    return Offset(
      (viewportSize.width - scaledW) / 2 + activePan.dx,
      (viewportSize.height - scaledH) / 2 + activePan.dy,
    );
  }

  Offset get imageOrigin => originForScale(scale);

  Offset clampPan(Offset pan, {double? targetScale}) {
    final s = targetScale ?? scale;
    final scaledW = imageWidth * s;
    final scaledH = imageHeight * s;
    final maxPanX = math.max(0.0, scaledW * 0.5 + viewportSize.width * 0.25);
    final maxPanY = math.max(0.0, scaledH * 0.5 + viewportSize.height * 0.25);
    return Offset(
      pan.dx.clamp(-maxPanX, maxPanX),
      pan.dy.clamp(-maxPanY, maxPanY),
    );
  }

  Offset toImageCoordinates(Offset localPosition) {
    if (imageWidth <= 0 || imageHeight <= 0 || scale <= 0) return Offset.zero;
    final origin = imageOrigin;
    final x = ((localPosition.dx - origin.dx) / scale).clamp(
      0.0,
      imageWidth.toDouble(),
    );
    final y = ((localPosition.dy - origin.dy) / scale).clamp(
      0.0,
      imageHeight.toDouble(),
    );
    return Offset(x, y);
  }

  ({double zoom, Offset panOffset}) zoomAround(
    double nextZoom, {
    Offset? focalViewportPoint,
  }) {
    final clampedZoom = nextZoom.clamp(minZoom, maxZoom);
    if ((clampedZoom - zoom).abs() < 0.001) {
      return (zoom: zoom, panOffset: panOffset);
    }

    final oldScale = scale;
    final newScale = baseScale * clampedZoom;

    var nextPan = panOffset;
    if (focalViewportPoint != null) {
      final oldOrigin = originForScale(oldScale);
      final imagePt = (focalViewportPoint - oldOrigin) / oldScale;
      final newCenterOrigin = originForScale(newScale, pan: Offset.zero);
      nextPan = focalViewportPoint - newCenterOrigin - imagePt * newScale;
    }

    return (
      zoom: clampedZoom,
      panOffset: clampPan(nextPan, targetScale: newScale),
    );
  }
}
