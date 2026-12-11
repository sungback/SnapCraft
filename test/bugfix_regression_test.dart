import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:screen_capturer/screen_capturer.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snap_craft/controllers/workspace_controller.dart';
import 'package:snap_craft/models/annotation.dart';
import 'package:snap_craft/models/capture_item.dart';
import 'package:snap_craft/services/export_service.dart';
import 'package:snap_craft/services/hotkey_service.dart';
import 'package:snap_craft/services/update_service.dart';
import 'package:snap_craft/widgets/annotation_canvas.dart';
import 'package:snap_craft/widgets/canvas_viewport.dart';
import 'package:snap_craft/widgets/ocr_result_dialog.dart';
import 'package:snap_craft/widgets/text_annotation_dialog.dart';
import 'package:snap_craft/widgets/update_dialog.dart';

class _TestPaths extends PathProviderPlatform {
  _TestPaths(this.path);
  final String path;
  @override
  Future<String?> getTemporaryPath() async => path;
}

Future<ui.Image> _createSolidImage(int width, int height) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = const Color(0xFF336699),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  return image;
}

Future<CaptureItem> _createCaptureItem({
  String id = 'item_1',
  int width = 100,
  int height = 100,
}) async {
  final image = await _createSolidImage(width, height);
  return CaptureItem(
    id: id,
    filePath: '/tmp/$id.png',
    originalBytes: Uint8List(0),
    decodedImage: image,
    capturedAt: DateTime(2026, 12, 11),
    mode: CaptureMode.region,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('URL 및 뷰포트/모델 방어 로직', () {
    test('UpdateService.isAllowedExternalUrl은 http/https만 허용한다', () {
      expect(
        UpdateService.isAllowedExternalUrl(
          'https://github.com/sungback/SnapCraft/releases?a=1&b=2',
        ),
        isTrue,
      );
      expect(
        UpdateService.isAllowedExternalUrl('http://localhost:8080/test'),
        isTrue,
      );
      expect(
        UpdateService.isAllowedExternalUrl('file:///etc/passwd'),
        isFalse,
      );
      expect(
        UpdateService.isAllowedExternalUrl('javascript:alert(1)'),
        isFalse,
      );
      expect(
        UpdateService.isAllowedExternalUrl('https://example.com\ncalc.exe'),
        isFalse,
      );
      expect(UpdateService.isAllowedExternalUrl(''), isFalse);
    });

    test('CanvasViewportTransform은 0 크기 이미지에서 NaN/Infinity를 내지 않는다', () {
      const transform = CanvasViewportTransform(
        imageWidth: 0,
        imageHeight: 0,
        viewportSize: Size(800, 600),
        zoom: 1.0,
        panOffset: Offset.zero,
      );

      expect(transform.baseScale, 1.0);
      expect(transform.scale.isFinite, isTrue);
      expect(transform.toImageCoordinates(const Offset(100, 100)), Offset.zero);
    });

    test('AnnotationItem.hitBounds는 한글 텍스트 우측 영역도 포함한다', () {
      final item = AnnotationItem(
        id: 'text_ko',
        tool: AnnotationTool.text,
        color: Colors.red,
        strokeWidth: 5.0,
        points: const [Offset(10, 20)],
        text: '가나다라마바사아자차',
      );
      final fontSize = item.textFontSize;
      // 10 Korean chars * ~1.02 * fontSize should cover the right side of the text.
      expect(item.hitBounds.width, greaterThan(10 * fontSize * 0.95));
      expect(
        item.hitTest(Offset(10 + 9.5 * fontSize, 20 + fontSize * 0.5)),
        isTrue,
      );
    });
  });

  group('ExportService cropCapture 경계 반올림', () {
    test('소수점 경계 크롭 시 원본 이미지 크기를 1px도 초과하지 않는다', () async {
      final originalPlatform = PathProviderPlatform.instance;
      final tempDir = await Directory.systemTemp.createTemp('snapcraft_crop_');
      PathProviderPlatform.instance = _TestPaths(tempDir.path);
      addTearDown(() async {
        PathProviderPlatform.instance = originalPlatform;
        await tempDir.delete(recursive: true);
      });

      final item = await _createCaptureItem(width: 100, height: 100);
      addTearDown(item.dispose);

      final cropped = await ExportService.instance.cropCapture(
        item: item,
        cropRect: const Rect.fromLTRB(89.5, 89.5, 100.0, 100.0),
      );
      addTearDown(cropped.dispose);

      expect(cropped.width, 10);
      expect(cropped.height, 10);
    });
  });

  group('WorkspaceController 상태 및 동시성 가드', () {
    test('selectTool 호출 시 진행 중이던 자르기 모드를 해제한다', () async {
      final controller = WorkspaceController();
      final item = await _createCaptureItem();
      controller.addCaptureItem(item);
      controller.startCrop();
      expect(controller.isCropping, isTrue);

      controller.selectTool(AnnotationTool.rectangle);
      expect(controller.isCropping, isFalse);
      expect(controller.cropRect, isNull);
      controller.dispose();
    });
  });

  group('HotkeyService 부분 실패 격리 및 롤백', () {
    const hotkeyChannel = MethodChannel('dev.leanflutter.plugins/hotkey_manager');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() {
      messenger.setMockMethodCallHandler(hotkeyChannel, null);
    });

    test('단축키 하나가 등록 실패해도 나머지 단축키 등록을 계속하고 updateHotKey는 롤백한다', () async {
      SharedPreferences.setMockInitialValues({});
      var registerCount = 0;
      var failNextRegion = false;
      messenger.setMockMethodCallHandler(hotkeyChannel, (call) async {
        if (call.method == 'register') {
          registerCount++;
          if (failNextRegion) {
            failNextRegion = false;
            throw PlatformException(code: 'CONFLICT', message: 'already used');
          }
        }
        return null;
      });

      await HotkeyService.instance.initialize((_) {});
      final initialRegion = HotkeyService.instance.hotKeys[CaptureMode.region]!;

      registerCount = 0;
      failNextRegion = true;
      await expectLater(
        HotkeyService.instance.updateHotKey(
          CaptureMode.region,
          HotKey(
            key: PhysicalKeyboardKey.keyZ,
            modifiers: [HotKeyModifier.control, HotKeyModifier.shift],
          ),
        ),
        throwsA(isA<StateError>()),
      );

      // Rolled back to previous region hotkey and re-registered all 3.
      expect(
        HotkeyService.instance.hotKeys[CaptureMode.region]?.key,
        initialRegion.key,
      );
      expect(registerCount, greaterThanOrEqualTo(5));
    });
  });

  group('위젯 회귀 테스트', () {
    testWidgets('AnnotationCanvas: 선택 클릭(이동 0), 번호 최대값+1, 가로 스크롤 줌 무시', (
      tester,
    ) async {
      final item = await _createCaptureItem(width: 200, height: 200);
      addTearDown(item.dispose);

      item.annotations.addAll([
        AnnotationItem(
          id: 'ann_1',
          tool: AnnotationTool.rectangle,
          color: Colors.red,
          strokeWidth: 4,
          points: const [Offset(20, 20), Offset(80, 80)],
        ),
        AnnotationItem(
          id: 'step_1',
          tool: AnnotationTool.stepCounter,
          color: Colors.red,
          strokeWidth: 4,
          points: const [Offset(120, 40)],
          text: '1',
        ),
        AnnotationItem(
          id: 'step_3',
          tool: AnnotationTool.stepCounter,
          color: Colors.red,
          strokeWidth: 4,
          points: const [Offset(150, 40)],
          text: '3',
        ),
      ]);

      var updateCount = 0;
      final added = <AnnotationItem>[];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 400,
              child: AnnotationCanvas(
                captureItem: item,
                selectedTool: AnnotationTool.select,
                selectedColor: Colors.red,
                strokeWidth: 4,
                onAddAnnotation: added.add,
                onUpdateAnnotation: (_) => updateCount++,
              ),
            ),
          ),
        ),
      );

      // Zero-delta pan on annotation should not fire onUpdateAnnotation.
      final center = tester.getCenter(find.byType(AnnotationCanvas));
      final gesture = await tester.startGesture(center - const Offset(50, 50));
      await gesture.up();
      await tester.pump();
      expect(updateCount, 0);

      // Step counter should assign max(1, 3) + 1 = 4.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 400,
              child: AnnotationCanvas(
                captureItem: item,
                selectedTool: AnnotationTool.stepCounter,
                selectedColor: Colors.red,
                strokeWidth: 4,
                onAddAnnotation: added.add,
              ),
            ),
          ),
        ),
      );
      await tester.tapAt(center);
      await tester.pump();
      expect(added.single.text, '4');

      // Pure horizontal scroll with Meta held should not zoom out.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      final pointer = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(pointer.hover(center));
      await tester.sendEventToBinding(
        pointer.scroll(const Offset(40, 0)),
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(find.text('100%'), findsOneWidget);
    });

    testWidgets('OcrResultDialog: 텍스트 수정 시 글자 수 갱신 및 복사됨 상태 초기화', (
      tester,
    ) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: OcrResultDialog(initialText: 'abc')),
        ),
      );
      expect(find.text('3자'), findsOneWidget);

      await tester.tap(find.text('클립보드 복사'));
      await tester.pump();
      expect(find.text('복사됨'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'abcdef');
      await tester.pump();
      expect(find.text('6자'), findsOneWidget);
      expect(find.text('복사됨'), findsNothing);
      expect(find.text('클립보드 복사'), findsOneWidget);
    });

    testWidgets('showTextAnnotationDialog: 닫힘 애니메이션 중 컨트롤러 해제 오류 없이 동작', (
      tester,
    ) async {
      String? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showTextAnnotationDialog(context);
                },
                child: const Text('열기'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('열기'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '테스트 주석');
      await tester.tap(find.text('추가'));
      await tester.pumpAndSettle();

      expect(result, '테스트 주석');
      expect(tester.takeException(), isNull);
    });

    testWidgets('UpdateDialog: 체크 예외 시 스피너가 멈추지 않고 오류를 표시한다', (tester) async {
      final completer = Completer<ReleaseInfo?>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UpdateDialog(checkForUpdateOverride: () => completer.future),
          ),
        ),
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      completer.completeError(StateError('network error'));
      await tester.pumpAndSettle();

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.textContaining('업데이트 확인 중 오류가 발생했습니다'), findsOneWidget);
    });
  });
}
