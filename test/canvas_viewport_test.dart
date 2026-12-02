import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snap_craft/widgets/canvas_viewport.dart';

void main() {
  group('CanvasViewportTransform', () {
    test('baseScale과 toImageCoordinates가 뷰포트 좌표를 원본 이미지 좌표로 변환·클램핑한다', () {
      const transform = CanvasViewportTransform(
        imageWidth: 1000,
        imageHeight: 500,
        viewportSize: Size(540, 540),
        zoom: 1.0,
        panOffset: Offset.zero,
      );

      // availW = 500, availH = 500 -> baseScale = min(500/1000, 500/500) = 0.5
      expect(transform.baseScale, closeTo(0.5, 0.001));
      expect(transform.imageOrigin, const Offset(20, 145));

      expect(
        transform.toImageCoordinates(const Offset(20, 145)),
        const Offset(0, 0),
      );
      expect(
        transform.toImageCoordinates(const Offset(270, 270)),
        const Offset(500, 250),
      );
      // 범위 밖 좌표는 0..width, 0..height로 클램핑
      expect(
        transform.toImageCoordinates(const Offset(-100, -100)),
        const Offset(0, 0),
      );
      expect(
        transform.toImageCoordinates(const Offset(2000, 2000)),
        const Offset(1000, 500),
      );
    });

    test('zoomAround는 focalViewportPoint 아래의 이미지 좌표를 유지한다', () {
      const transform = CanvasViewportTransform(
        imageWidth: 1000,
        imageHeight: 500,
        viewportSize: Size(540, 540),
        zoom: 1.0,
        panOffset: Offset.zero,
      );

      const focal = Offset(120, 220);
      final beforeImagePt = transform.toImageCoordinates(focal);

      final result = transform.zoomAround(2.0, focalViewportPoint: focal);
      final zoomed = CanvasViewportTransform(
        imageWidth: 1000,
        imageHeight: 500,
        viewportSize: const Size(540, 540),
        zoom: result.zoom,
        panOffset: result.panOffset,
      );

      final afterImagePt = zoomed.toImageCoordinates(focal);
      expect(afterImagePt.dx, closeTo(beforeImagePt.dx, 0.01));
      expect(afterImagePt.dy, closeTo(beforeImagePt.dy, 0.01));
    });

    test('zoomAround는 minZoom..maxZoom 범위로 제한한다', () {
      const transform = CanvasViewportTransform(
        imageWidth: 1000,
        imageHeight: 500,
        viewportSize: Size(540, 540),
        zoom: 1.0,
        panOffset: Offset.zero,
      );

      expect(
        transform.zoomAround(0.1).zoom,
        CanvasViewportTransform.minZoom,
      );
      expect(
        transform.zoomAround(10.0).zoom,
        CanvasViewportTransform.maxZoom,
      );
    });
  });
}
