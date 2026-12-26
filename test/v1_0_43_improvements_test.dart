import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screen_capturer/screen_capturer.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snap_craft/controllers/workspace_controller.dart';
import 'package:snap_craft/models/annotation.dart';
import 'package:snap_craft/models/capture_item.dart';
import 'package:snap_craft/services/agent_template_service.dart';
import 'package:snap_craft/services/export_service.dart';
import 'package:snap_craft/services/export_settings_service.dart';
import 'package:snap_craft/widgets/annotation_canvas.dart';
import 'package:snap_craft/widgets/history_sidebar.dart';
import 'package:snap_craft/widgets/pinned_capture_view.dart';

Future<CaptureItem> _createTestCaptureItem({
  String id = 'test-item',
  int width = 100,
  int height = 80,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawColor(Colors.white, BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer
      .asUint8List();
  return CaptureItem(
    id: id,
    filePath: 'unused.png',
    originalBytes: bytes,
    decodedImage: image,
    capturedAt: DateTime(2026, 12, 13),
    mode: CaptureMode.region,
  );
}

Future<({int width, int height, Uint8List rgba})> _decodePng(
  Uint8List pngBytes,
) async {
  final codec = await ui.instantiateImageCodec(pngBytes);
  final image = (await codec.getNextFrame()).image;
  try {
    final rgba = (await image.toByteData())!.buffer.asUint8List();
    return (width: image.width, height: image.height, rgba: rgba);
  } finally {
    image.dispose();
    codec.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('AnnotationTool.ellipse & AnnotationItem.resized', () {
    test(
      'ellipse hitTest and renderAnnotatedPng produce visible pixels',
      () async {
        final item = await _createTestCaptureItem(width: 80, height: 60);
        addTearDown(item.dispose);

        const ellipse = AnnotationItem(
          id: 'e1',
          tool: AnnotationTool.ellipse,
          color: Colors.red,
          strokeWidth: 4,
          points: [Offset(10, 10), Offset(70, 50)],
        );
        expect(ellipse.hitTest(const Offset(40, 30)), isTrue);
        expect(ellipse.hitTest(const Offset(0, 0), tolerance: 5), isFalse);

        item.annotations.add(ellipse);
        final png = await ExportService.instance.renderAnnotatedPng(item);
        final decoded = await _decodePng(png);
        expect(decoded.width, 80);
        expect(decoded.height, 60);

        // Should differ from pure white background.
        var hasNonWhite = false;
        for (var i = 0; i < decoded.rgba.length; i += 4) {
          if (decoded.rgba[i] != 255 ||
              decoded.rgba[i + 1] != 255 ||
              decoded.rgba[i + 2] != 255) {
            hasNonWhite = true;
            break;
          }
        }
        expect(hasNonWhite, isTrue);
      },
    );

    test(
      'resized updates corners for rect/ellipse and endpoints for arrow',
      () {
        const rect = AnnotationItem(
          id: 'r1',
          tool: AnnotationTool.rectangle,
          color: Colors.blue,
          strokeWidth: 3,
          points: [Offset(20, 20), Offset(60, 60)],
        );
        expect(rect.isResizable, isTrue);
        expect(rect.resizeHandles.length, 4);

        final resizedBR = rect.resized(
          AnnotationResizeHandle.bottomRight,
          const Offset(80, 90),
        );
        expect(resizedBR.boundingRect, const Rect.fromLTRB(20, 20, 80, 90));

        final resizedTL = rect.resized(
          AnnotationResizeHandle.topLeft,
          const Offset(5, 10),
        );
        expect(resizedTL.boundingRect, const Rect.fromLTRB(5, 10, 60, 60));

        const arrow = AnnotationItem(
          id: 'a1',
          tool: AnnotationTool.arrow,
          color: Colors.green,
          strokeWidth: 5,
          points: [Offset(10, 10), Offset(50, 50)],
        );
        expect(arrow.resizeHandles.length, 2);
        final movedStart = arrow.resized(
          AnnotationResizeHandle.arrowStart,
          const Offset(0, 5),
        );
        expect(movedStart.points, const [Offset(0, 5), Offset(50, 50)]);
        final movedEnd = arrow.resized(
          AnnotationResizeHandle.arrowEnd,
          const Offset(90, 70),
        );
        expect(movedEnd.points, const [Offset(10, 10), Offset(90, 70)]);
      },
    );
  });

  group('WorkspaceController selection styling & delayed capture', () {
    test('changing color or strokeWidth updates selected annotation with undo/redo', () async {
      final controller = WorkspaceController();
      addTearDown(controller.dispose);
      final item = await _createTestCaptureItem();
      controller.addCaptureItem(item);

      const ann = AnnotationItem(
        id: 'ann-1',
        tool: AnnotationTool.rectangle,
        color: Colors.red,
        strokeWidth: 3.0,
        points: [Offset(10, 10), Offset(50, 50)],
      );
      controller.addAnnotation(ann);
      expect(controller.selectedAnnotationId, 'ann-1');

      controller.selectColor(Colors.blue);
      expect(item.annotations.single.color, Colors.blue);

      controller.selectStrokeWidth(9.0);
      expect(item.annotations.single.strokeWidth, 9.0);

      controller.undo();
      expect(item.annotations.single.strokeWidth, 3.0);
      controller.undo();
      expect(item.annotations.single.color, Colors.red);

      controller.redo();
      expect(item.annotations.single.color, Colors.blue);
    });

    test('delayed capture counts down and cancels on ESC', () async {
      final controller = WorkspaceController();
      addTearDown(controller.dispose);

      expect(controller.captureDelaySeconds, 0);
      controller.cycleCaptureDelay();
      expect(controller.captureDelaySeconds, 3);
      controller.cycleCaptureDelay();
      expect(controller.captureDelaySeconds, 5);
      controller.cycleCaptureDelay();
      expect(controller.captureDelaySeconds, 0);

      controller.setCaptureDelay(3);
      await controller.triggerCapture(CaptureMode.region);
      expect(controller.isCountingDown, isTrue);
      expect(controller.countdownRemaining, 3);
      expect(controller.statusMessage, contains('3초 후'));

      controller.cancelPendingCapture();
      expect(controller.isCountingDown, isFalse);
      expect(controller.countdownRemaining, isNull);
      expect(controller.statusMessage, contains('취소되었습니다'));
    });
  });

  group('AgentTemplateService', () {
    test('loads defaults, supports CRUD, persists, and resets', () async {
      final service = AgentTemplateService();
      await service.load();
      expect(
        service.templates.length,
        AgentTemplateService.defaultTemplates.length,
      );

      await service.add('버그 리포트', '[image: {path}] 버그 원인 분석해줘.');
      expect(service.templates.last.name, '버그 리포트');

      final addedId = service.templates.last.id;
      await service.update(addedId, 'UI 리뷰', '[image: {path}] UI 개선점 알려줘.');
      expect(service.templates.last.name, 'UI 리뷰');

      // Reload from SharedPreferences
      final reloaded = AgentTemplateService();
      await reloaded.load();
      expect(reloaded.templates.any((t) => t.name == 'UI 리뷰'), isTrue);

      await reloaded.delete(addedId);
      expect(reloaded.templates.any((t) => t.id == addedId), isFalse);

      await reloaded.resetDefaults();
      expect(
        reloaded.templates.length,
        AgentTemplateService.defaultTemplates.length,
      );
    });
  });

  group('ExportSettingsService & ExportService options', () {
    test(
      'persists halfScale and beautifyExport and renders expected dimensions',
      () async {
        final settings = ExportSettingsService();
        await settings.load();
        expect(settings.exportHalfScale, isFalse);
        expect(settings.beautifyExport, isFalse);

        await settings.setExportHalfScale(true);
        await settings.setBeautifyExport(true);

        final reloaded = ExportSettingsService();
        await reloaded.load();
        expect(reloaded.exportHalfScale, isTrue);
        expect(reloaded.beautifyExport, isTrue);

        final item = await _createTestCaptureItem();
        addTearDown(item.dispose);

        // Beautify adds 36px padding on each side -> 172x152
        final beautifiedPng = await ExportService.instance.renderAnnotatedPng(
          item,
          beautify: true,
        );
        final beautifiedDecoded = await _decodePng(beautifiedPng);
        expect(beautifiedDecoded.width, 172);
        expect(beautifiedDecoded.height, 152);

        // HalfScale + beautify -> 86x76
        final halfBeautifiedPng = await ExportService.instance
            .renderAnnotatedPng(item, halfScale: true, beautify: true);
        final halfBeautifiedDecoded = await _decodePng(halfBeautifiedPng);
        expect(halfBeautifiedDecoded.width, 86);
        expect(halfBeautifiedDecoded.height, 76);

        // HalfScale only -> 50x40
        final halfPng = await ExportService.instance.renderAnnotatedPng(
          item,
          halfScale: true,
        );
        final halfDecoded = await _decodePng(halfPng);
        expect(halfDecoded.width, 50);
        expect(halfDecoded.height, 40);
      },
    );
  });

  group('AnnotationCanvas interactions', () {
    testWidgets(
      'double-tap on text annotation opens edit dialog and updates text',
      (tester) async {
        final item = (await tester.runAsync(
          () => _createTestCaptureItem(width: 200, height: 200),
        ))!;
        addTearDown(item.dispose);
        item.annotations.add(
          const AnnotationItem(
            id: 'txt-1',
            tool: AnnotationTool.text,
            color: Colors.white,
            strokeWidth: 5.0,
            points: [Offset(60, 60)],
            text: '원본',
          ),
        );

        AnnotationItem? updated;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 240,
                height: 240,
                child: AnnotationCanvas(
                  captureItem: item,
                  selectedTool: AnnotationTool.select,
                  selectedColor: Colors.red,
                  strokeWidth: 5.0,
                  onAddAnnotation: (_) {},
                  onUpdateAnnotation: (u) => updated = u,
                ),
              ),
            ),
          ),
        );

        // scale == 1.0, origin == (20, 20) -> image (60, 60) is at widget (80, 80)
        await tester.tapAt(const Offset(90, 90));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(const Offset(90, 90));
        await tester.pumpAndSettle();

        expect(find.text('텍스트 주석 편집'), findsOneWidget);
        await tester.enterText(find.byType(TextField), '수정됨');
        await tester.tap(find.text('적용'));
        await tester.pumpAndSettle();

        expect(updated?.text, '수정됨');
      },
    );

    testWidgets('crop rect can be moved by dragging inside', (tester) async {
      final item = (await tester.runAsync(
        () => _createTestCaptureItem(width: 200, height: 200),
      ))!;
      addTearDown(item.dispose);

      Rect currentCrop = const Rect.fromLTWH(20, 20, 60, 60);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 640,
              height: 640,
              child: StatefulBuilder(
                builder: (context, setState) {
                  return AnnotationCanvas(
                    captureItem: item,
                    selectedTool: AnnotationTool.pen,
                    selectedColor: Colors.red,
                    strokeWidth: 5.0,
                    onAddAnnotation: (_) {},
                    isCropping: true,
                    cropRect: currentCrop,
                    onCropRectChanged: (r) {
                      if (r != null) {
                        setState(() => currentCrop = r);
                      }
                    },
                  );
                },
              ),
            ),
          ),
        ),
      );

      // scale == 3.0, origin == (20, 20) -> image (50, 50) is at widget (170, 170)
      await tester.dragFrom(const Offset(170, 170), const Offset(90, 60));
      await tester.pumpAndSettle();
      expect(currentCrop.left, greaterThan(20));
      expect(currentCrop.top, greaterThan(20));
      expect(currentCrop.width, closeTo(60, 0.1));
      expect(currentCrop.height, closeTo(60, 0.1));
    });
  });

  group('PinnedCaptureView & HistorySidebar widgets', () {
    testWidgets('PinnedCaptureView exposes opacity slider and copy button', (
      tester,
    ) async {
      final item = (await tester.runAsync(
        () => _createTestCaptureItem(width: 200, height: 120),
      ))!;
      addTearDown(item.dispose);
      var copied = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: PinnedCaptureView(
            captureItem: item,
            selectedTool: AnnotationTool.pen,
            selectedColor: Colors.red,
            strokeWidth: 5.0,
            onAddAnnotation: (_) {},
            onCopyClipboard: () => copied++,
            onUnpin: () {},
          ),
        ),
      );

      expect(find.byType(Slider), findsOneWidget);
      await tester.tap(find.byTooltip('클립보드 복사'));
      await tester.pump();
      expect(copied, 1);
    });

    testWidgets('PinnedCaptureView attaches provided canvasKey', (
      tester,
    ) async {
      final item = (await tester.runAsync(
        () => _createTestCaptureItem(width: 200, height: 120),
      ))!;
      addTearDown(item.dispose);
      final canvasKey = GlobalKey<AnnotationCanvasState>();

      await tester.pumpWidget(
        MaterialApp(
          home: PinnedCaptureView(
            canvasKey: canvasKey,
            captureItem: item,
            selectedTool: AnnotationTool.pen,
            selectedColor: Colors.red,
            strokeWidth: 5.0,
            onAddAnnotation: (_) {},
            onUnpin: () {},
          ),
        ),
      );

      expect(canvasKey.currentState, isNotNull);
    });

    testWidgets('HistorySidebar collapse button invokes callback', (
      tester,
    ) async {
      var collapsed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HistorySidebar(
              items: const [],
              selectedItem: null,
              onSelectItem: (_) {},
              onDeleteItem: (_) {},
              onToggleCollapse: () => collapsed = true,
            ),
          ),
        ),
      );

      await tester.tap(find.byTooltip('목록 접기'));
      await tester.pump();
      expect(collapsed, isTrue);
    });
  });
}
