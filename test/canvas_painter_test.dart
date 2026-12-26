import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screen_capturer/screen_capturer.dart';
import 'package:snap_craft/models/annotation.dart';
import 'package:snap_craft/models/capture_item.dart';
import 'package:snap_craft/widgets/canvas_painter.dart';

Future<CaptureItem> _createCapture() async {
  final recorder = ui.PictureRecorder();
  Canvas(
    recorder,
  ).drawRect(const Rect.fromLTWH(0, 0, 20, 20), Paint()..color = Colors.black);
  final picture = recorder.endRecording();
  final image = await picture.toImage(20, 20);
  picture.dispose();
  return CaptureItem(
    id: 'painter_test',
    filePath: '/tmp/painter_test.png',
    originalBytes: Uint8List(0),
    decodedImage: image,
    capturedAt: DateTime.now(),
    mode: CaptureMode.region,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('CaptureCanvasPainter.shouldRepaint skips identical state and repaints on changes', () async {
    final item = await _createCapture();
    addTearDown(item.dispose);

    CaptureCanvasPainter buildPainter({
      AnnotationItem? active,
      String? selectedId,
      Offset origin = Offset.zero,
      double scale = 1.0,
      bool isCropping = false,
      Rect? cropRect,
    }) => CaptureCanvasPainter(
      captureItem: item,
      activeAnnotation: active,
      draggingPreview: null,
      selectedAnnotationId: selectedId,
      imageOrigin: origin,
      scale: scale,
      isCropping: isCropping,
      cropRect: cropRect,
    );

    final base = buildPainter();
    final identicalState = buildPainter();
    expect(identicalState.shouldRepaint(base), isFalse);

    item.annotations.add(
      const AnnotationItem(
        id: 'a1',
        tool: AnnotationTool.pen,
        color: Colors.red,
        strokeWidth: 3,
        points: [Offset(1, 1)],
      ),
    );
    final afterAnnotation = buildPainter();
    expect(afterAnnotation.shouldRepaint(base), isTrue);
    expect(buildPainter().shouldRepaint(afterAnnotation), isFalse);

    expect(
      buildPainter(selectedId: 'a1').shouldRepaint(afterAnnotation),
      isTrue,
    );
    expect(
      buildPainter(origin: const Offset(10, 5)).shouldRepaint(afterAnnotation),
      isTrue,
    );
    expect(buildPainter(scale: 1.5).shouldRepaint(afterAnnotation), isTrue);
    expect(
      buildPainter(
        isCropping: true,
        cropRect: const Rect.fromLTWH(1, 1, 10, 10),
      ).shouldRepaint(afterAnnotation),
      isTrue,
    );
  });
}
