import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:screen_capturer/screen_capturer.dart';
import 'package:snap_craft/controllers/workspace_controller.dart';
import 'package:snap_craft/models/annotation.dart';
import 'package:snap_craft/models/capture_item.dart';
import 'package:snap_craft/services/export_service.dart';
import 'package:snap_craft/widgets/annotation_canvas.dart';

class _TestPaths extends PathProviderPlatform {
  _TestPaths(this.path);
  final String path;
  @override
  Future<String?> getTemporaryPath() async => path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CaptureItem item;

  setUp(() async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawColor(Colors.white, BlendMode.src);
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, 16, 24),
      Paint()..color = const Color(0xFFFF0000),
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(32, 24);
    picture.dispose();
    item = CaptureItem(
      id: 'blur-test',
      filePath: 'unused.png',
      originalBytes: (await image.toByteData(format: ui.ImageByteFormat.png))!
          .buffer
          .asUint8List(),
      decodedImage: image,
      capturedAt: DateTime(2026),
      mode: CaptureMode.region,
    );
  });

  tearDown(() => item.dispose());

  AnnotationItem makeBlur(
    List<Offset> points, {
    double strokeWidth = 5.0,
  }) => AnnotationItem(
    id: 'blur-1',
    tool: AnnotationTool.blur,
    color: Colors.red,
    strokeWidth: strokeWidth,
    points: points,
  );

  Future<Uint8List> decodePngRgba(Uint8List pngBytes) async {
    final codec = await ui.instantiateImageCodec(pngBytes);
    final image = (await codec.getNextFrame()).image;
    try {
      return (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!.buffer.asUint8List();
    } finally {
      image.dispose();
      codec.dispose();
    }
  }

  Future<Uint8List> baselineRgba() async {
    final recorder = ui.PictureRecorder();
    ExportService.paintCaptureScene(
      canvas: Canvas(recorder),
      image: item.decodedImage,
      annotations: const [],
    );
    final picture = recorder.endRecording();
    final baseline = await picture.toImage(32, 24);
    try {
      return (await baseline.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!.buffer.asUint8List();
    } finally {
      baseline.dispose();
      picture.dispose();
    }
  }

  List<int> pixelAt(Uint8List rgba, int x, int y, {int width = 32}) {
    final offset = (y * width + x) * 4;
    return rgba.sublist(offset, offset + 4);
  }

  test('blur blends pixels inside rect and leaves outside untouched', () async {
    item.annotations.add(
      makeBlur([const Offset(8, 6), const Offset(24, 18)]),
    );
    final rendered = await decodePngRgba(
      await ExportService.instance.renderAnnotatedPng(item),
    );
    final original = await baselineRgba();

    // Near the red/white boundary (x = 16) inside the blur rect (y = 12),
    // red (255, 0, 0) and white (255, 255, 255) should blend so G and B are > 0 and < 255.
    final boundaryLeft = pixelAt(rendered, 15, 12);
    expect(boundaryLeft[1], greaterThan(0));
    expect(boundaryLeft[1], lessThan(255));
    expect(boundaryLeft[2], greaterThan(0));
    expect(boundaryLeft[2], lessThan(255));

    final boundaryRight = pixelAt(rendered, 16, 12);
    expect(boundaryRight[1], greaterThan(0));
    expect(boundaryRight[1], lessThan(255));

    // Pixels outside the blur rect must remain identical to baseline.
    const blurRect = Rect.fromLTRB(8, 6, 24, 18);
    for (var y = 0; y < 24; y++) {
      for (var x = 0; x < 32; x++) {
        if (blurRect.contains(Offset(x.toDouble(), y.toDouble()))) continue;
        expect(
          pixelAt(rendered, x, y),
          pixelAt(original, x, y),
          reason: 'outside pixel ($x, $y) should stay untouched',
        );
      }
    }
  });

  test('blur handles reversed fractional and out-of-bounds coordinates', () async {
    for (final points in [
      const [Offset(25.4, 19.2), Offset(7.8, 5.6)],
      const [Offset(-10, -5), Offset(40, 30)],
      const [Offset(40, 30), Offset(50, 40)],
      const [Offset(16, 12)],
    ]) {
      item.annotations
        ..clear()
        ..add(makeBlur(points));
      final bytes = await ExportService.instance.renderAnnotatedPng(item);
      expect(bytes, isNotEmpty);
    }
  });

  test('larger strokeWidth increases blurSigma and spread', () async {
    final lightBlur = makeBlur(
      [const Offset(4, 4), const Offset(28, 20)],
      strokeWidth: 3.0,
    );
    final heavyBlur = makeBlur(
      [const Offset(4, 4), const Offset(28, 20)],
      strokeWidth: 9.0,
    );
    expect(heavyBlur.blurSigma, greaterThan(lightBlur.blurSigma));

    item.annotations
      ..clear()
      ..add(lightBlur);
    final lightRgba = await decodePngRgba(
      await ExportService.instance.renderAnnotatedPng(item),
    );

    item.annotations
      ..clear()
      ..add(heavyBlur);
    final heavyRgba = await decodePngRgba(
      await ExportService.instance.renderAnnotatedPng(item),
    );

    // At x = 6 (10 px into the red side from the boundary at x = 16),
    // stronger blur spreads more white (higher green/blue channel) than light blur.
    final lightPixel = pixelAt(lightRgba, 6, 12);
    final heavyPixel = pixelAt(heavyRgba, 6, 12);
    expect(heavyPixel[1], greaterThan(lightPixel[1]));
  });

  test('redaction stays opaque above overlapping blur', () async {
    item.annotations.addAll([
      makeBlur([const Offset(0, 0), const Offset(32, 24)]),
      const AnnotationItem(
        id: 'mask',
        tool: AnnotationTool.redaction,
        color: Colors.transparent,
        strokeWidth: 1,
        points: [Offset(8, 6), Offset(24, 18)],
      ),
    ]);
    final rendered = await decodePngRgba(
      await ExportService.instance.renderAnnotatedPng(item),
    );
    expect(pixelAt(rendered, 15, 12), [0, 0, 0, 255]);
    expect(pixelAt(rendered, 16, 12), [0, 0, 0, 255]);
  });

  testWidgets('canvas drag creates blur annotation with working hitTest', (
    tester,
  ) async {
    final annotations = <AnnotationItem>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnnotationCanvas(
            captureItem: item,
            selectedTool: AnnotationTool.blur,
            selectedColor: Colors.red,
            strokeWidth: 5,
            onAddAnnotation: annotations.add,
          ),
        ),
      ),
    );
    final canvas = find.descendant(
      of: find.byType(AnnotationCanvas),
      matching: find.byType(GestureDetector),
    );
    await tester.drag(canvas, const Offset(60, 40));
    await tester.pump();
    expect(annotations, hasLength(1));
    final created = annotations.single;
    expect(created.tool, AnnotationTool.blur);
    expect(created.points, hasLength(2));
    expect(created.boundingRect.isEmpty, isFalse);
    expect(created.hitTest(created.boundingRect.center), isTrue);
    expect(created.hitBounds.contains(created.boundingRect.center), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('WorkspaceController.addAnnotation triggers auto-copy for blur', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const clipboard = MethodChannel('snap_craft/clipboard');
    const pasteboard = MethodChannel('pasteboard');
    final temp = await Directory.systemTemp.createTemp('snapcraft_blur_ctrl_');
    final previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TestPaths(temp.path);

    var copyCalls = 0;
    Future<Object?> handle(MethodCall call) async {
      if (call.method == 'copyImageAndFile' || call.method == 'writeImage') {
        copyCalls++;
        return true;
      }
      return null;
    }

    messenger.setMockMethodCallHandler(clipboard, handle);
    messenger.setMockMethodCallHandler(pasteboard, handle);

    final controller = WorkspaceController();
    controller.addCaptureItem(
      CaptureItem(
        id: 'blur-ctrl-item',
        filePath: '${temp.path}/source.png',
        originalBytes: item.originalBytes,
        decodedImage: item.decodedImage.clone(),
        capturedAt: DateTime(2026),
        mode: CaptureMode.region,
      ),
    );

    try {
      const doneMessage = '블러가 반영된 이미지를 클립보드에 자동 복사했습니다.';
      final completed = Completer<void>();
      void onUpdate() {
        if (!completed.isCompleted && controller.statusMessage == doneMessage) {
          completed.complete();
        }
      }

      controller.addListener(onUpdate);
      controller.addAnnotation(
        makeBlur([const Offset(4, 4), const Offset(20, 16)]),
      );
      await completed.future.timeout(const Duration(seconds: 5));
      controller.removeListener(onUpdate);
      expect(copyCalls, greaterThanOrEqualTo(1));
      expect(controller.statusMessage, doneMessage);
    } finally {
      controller.dispose();
      PathProviderPlatform.instance = previousPaths;
      messenger.setMockMethodCallHandler(clipboard, null);
      messenger.setMockMethodCallHandler(pasteboard, null);
      await temp.delete(recursive: true);
    }
  });
}
