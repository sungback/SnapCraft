import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screen_capturer/screen_capturer.dart';
import 'package:snap_craft/controllers/workspace_controller.dart';
import 'package:snap_craft/models/annotation.dart';
import 'package:snap_craft/models/capture_item.dart';
import 'package:snap_craft/services/export_service.dart';
import 'package:snap_craft/services/history_storage_service.dart';
import 'package:snap_craft/widgets/history_sidebar.dart';

Future<({ui.Image image, Uint8List bytes})> _makeSolidPng({
  int width = 80,
  int height = 60,
  Color color = Colors.indigo,
}) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = color,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  final bytes = (await image.toByteData(
    format: ui.ImageByteFormat.png,
  ))!.buffer.asUint8List();
  return (image: image, bytes: bytes);
}

Future<CaptureItem> _createCapture(
  Directory tempDir,
  String id, {
  int width = 80,
  int height = 60,
  Color color = Colors.teal,
  CaptureMode mode = CaptureMode.region,
}) async {
  final generated = await _makeSolidPng(
    width: width,
    height: height,
    color: color,
  );
  final file = File('${tempDir.path}/$id.png');
  await file.writeAsBytes(generated.bytes, flush: true);
  return CaptureItem(
    id: id,
    filePath: file.path,
    originalBytes: generated.bytes,
    decodedImage: generated.image,
    capturedAt: DateTime.now(),
    mode: mode,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory historyDir;
  late HistoryStorageService storage;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('snap_craft_persist_test');
    historyDir = Directory('${tempDir.path}/history');
    storage = HistoryStorageService(
      directoryProvider: () async => historyDir,
    );
  });

  tearDown(() async {
    for (var attempt = 0; attempt < 5; attempt++) {
      if (!await tempDir.exists()) break;
      try {
        await tempDir.delete(recursive: true);
        break;
      } on FileSystemException {
        if (attempt == 4) break;
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
    }
  });

  group('AnnotationItem JSON serialization', () {
    test('모든 AnnotationTool을 JSON으로 직렬화 후 역직렬화한다', () {
      for (final tool in AnnotationTool.values) {
        final original = AnnotationItem(
          id: 'ann_${tool.name}',
          tool: tool,
          color: const Color(0xFF34C759),
          strokeWidth: 5.0,
          points: const [Offset(12.5, 24.25), Offset(100.0, 200.75)],
          text: tool == AnnotationTool.text || tool == AnnotationTool.stepCounter
              ? '테스트 1'
              : null,
        );

        final parsed = AnnotationItem.fromJson(original.toJson());
        expect(parsed, isNotNull);
        expect(parsed!.id, original.id);
        expect(parsed.tool, original.tool);
        expect(parsed.color.toARGB32(), original.color.toARGB32());
        expect(parsed.strokeWidth, original.strokeWidth);
        expect(parsed.points, original.points);
        expect(parsed.text, original.text);
      }
    });

    test('알 수 없는 도구나 손상된 JSON은 예외 대신 null을 반환한다', () {
      expect(
        AnnotationItem.fromJson({
          'id': 'a1',
          'tool': 'unknown_future_tool',
          'color': 0xFFFFFFFF,
          'strokeWidth': 3.0,
          'points': [
            [1, 2],
          ],
        }),
        isNull,
      );
      expect(
        AnnotationItem.fromJson({'id': 123, 'tool': 'pen'}),
        isNull,
      );
      expect(
        AnnotationItem.fromJson({
          'id': 'a2',
          'tool': 'pen',
          'color': 0xFFFFFFFF,
          'strokeWidth': 3.0,
          'points': [
            ['bad'],
          ],
        }),
        isNull,
      );
    });
  });

  group('HistoryStorageService', () {
    test('에셋·인덱스를 저장하고 재로드하며 누락/고아 파일을 안전하게 처리한다', () async {
      final item1 = await _createCapture(
        tempDir,
        'cap_1',
        width: 800,
        height: 600,
        mode: CaptureMode.window,
      );
      item1.annotations.add(
        const AnnotationItem(
          id: 'r1',
          tool: AnnotationTool.rectangle,
          color: Colors.red,
          strokeWidth: 3.0,
          points: [Offset(10, 20), Offset(120, 90)],
        ),
      );
      final item2 = await _createCapture(
        tempDir,
        'cap_2',
        width: 120,
        height: 80,
        mode: CaptureMode.screen,
      );

      await storage.persistItemAssets(item1);
      await storage.persistItemAssets(item2);
      await storage.saveIndex(items: [item2, item1], selectedId: item1.id);
      await storage.flush();

      expect(File('${historyDir.path}/images/cap_1.png').existsSync(), isTrue);
      expect(File('${historyDir.path}/thumbs/cap_1.png').existsSync(), isTrue);

      // 고아 파일 생성 후 cleanOrphanFiles 동작 확인
      final orphanImg = await File(
        '${historyDir.path}/images/orphan_old.png',
      ).writeAsString('orphan');
      final orphanThumb = await File(
        '${historyDir.path}/thumbs/orphan_old.png',
      ).writeAsString('orphan');

      await storage.cleanOrphanFiles({'cap_1', 'cap_2'});
      expect(orphanImg.existsSync(), isFalse);
      expect(orphanThumb.existsSync(), isFalse);

      // 누락된 파일 항목이 섞여 있어도 유효 항목만 복원
      await File('${historyDir.path}/images/cap_2.png').delete();
      final reloaded = await storage.loadHistory();
      expect(reloaded.items.length, 1);
      expect(reloaded.items.single.id, 'cap_1');
      expect(reloaded.items.single.mode, CaptureMode.window);
      expect(reloaded.items.single.width, 800);
      expect(reloaded.items.single.height, 600);
      expect(reloaded.items.single.annotations.length, 1);
      expect(reloaded.items.single.isImageLoaded, isFalse);
      expect(reloaded.items.single.thumbnailImage, isNotNull);
      expect(
        reloaded.items.single.thumbnailImage!.width,
        lessThanOrEqualTo(HistoryStorageService.thumbnailMaxDimension),
      );

      item1.dispose();
      item2.dispose();
      for (final r in reloaded.items) {
        r.dispose();
      }
    });

    test('손상된 index.json이 있어도 빈 히스토리를 반환하고 크래시하지 않는다', () async {
      await historyDir.create(recursive: true);
      await File('${historyDir.path}/index.json').writeAsString('{corrupted json');

      final loaded = await storage.loadHistory();
      expect(loaded.items, isEmpty);
      expect(loaded.selectedId, isNull);
    });
  });

  group('WorkspaceController persistence & lazy LRU', () {
    test('캡처 추가·마크업·Undo·삭제 후 새 컨트롤러에서 히스토리를 복원한다', () async {
      final controller1 = WorkspaceController(historyStorage: storage);
      final item1 = await _createCapture(tempDir, 'p1');
      final item2 = await _createCapture(tempDir, 'p2');
      controller1.addCaptureItem(item1);
      controller1.addCaptureItem(item2);

      controller1.selectItem(item1);
      controller1.addAnnotation(
        const AnnotationItem(
          id: 'a1',
          tool: AnnotationTool.text,
          color: Colors.amber,
          strokeWidth: 5.0,
          points: [Offset(20, 30)],
          text: '메모',
        ),
      );
      controller1.addAnnotation(
        const AnnotationItem(
          id: 'a2',
          tool: AnnotationTool.pen,
          color: Colors.red,
          strokeWidth: 3.0,
          points: [Offset(1, 1), Offset(5, 5)],
        ),
      );
      controller1.undo(); // a2 취소, a1만 유지

      await controller1.flushPersistence();
      controller1.dispose();

      // 재시작 시뮬레이션: 새 컨트롤러에서 loadPersistedHistory 호출
      final controller2 = WorkspaceController(historyStorage: storage);
      addTearDown(controller2.dispose);
      await controller2.loadPersistedHistory();

      expect(controller2.history.map((e) => e.id).toList(), ['p2', 'p1']);
      expect(controller2.selectedItem?.id, 'p1');
      expect(controller2.selectedItem?.isImageLoaded, isTrue);
      expect(controller2.selectedItem?.annotations.length, 1);
      expect(controller2.selectedItem?.annotations.single.text, '메모');

      // 비선택 항목(p2)은 썸네일만 로드되고 풀해상도는 지연 상태 유지
      final p2 = controller2.history.firstWhere((e) => e.id == 'p2');
      expect(p2.isImageLoaded, isFalse);
      expect(p2.thumbnailImage, isNotNull);

      // 삭제 시 디스크 에셋도 정리되고 재로드 시 사라짐
      controller2.deleteCaptureItem(p2);
      await controller2.flushPersistence();
      expect(File('${historyDir.path}/images/p2.png').existsSync(), isFalse);
    });

    test('LRU 초과 시 오래된 풀해상도 이미지만 내리고 선택 시 디스크에서 재로딩한다', () async {
      final controller = WorkspaceController(historyStorage: storage);
      addTearDown(controller.dispose);

      // maxDecodedInMemory(3)보다 많은 6개 추가
      for (var i = 0; i < 6; i++) {
        final item = await _createCapture(tempDir, 'lru_$i');
        controller.addCaptureItem(item);
      }
      await controller.flushPersistence();

      expect(controller.history.length, 6);
      final loadedCount = controller.history
          .where((item) => item.isImageLoaded)
          .length;
      expect(loadedCount, lessThanOrEqualTo(WorkspaceController.maxDecodedInMemory));

      final oldest = controller.history.last;
      expect(oldest.id, 'lru_0');
      expect(oldest.isImageLoaded, isFalse);
      expect(oldest.thumbnailImage, isNotNull);

      // 풀해상도가 내려간 항목도 PNG 렌더링/내보내기 가능
      final exported = await ExportService.instance.renderAnnotatedPng(oldest);
      expect(exported.isNotEmpty, isTrue);

      // 축출된 항목을 다시 선택하면 지연 로딩으로 풀해상도 복구
      controller.selectItem(oldest);
      final loaded = await controller.ensureItemImageLoaded(oldest);
      expect(loaded, isTrue);
      expect(oldest.isImageLoaded, isTrue);
      await controller.flushPersistence();
    });

    testWidgets('HistorySidebar는 풀해상도가 내려간 항목도 썸네일로 정상 렌더링한다', (
      tester,
    ) async {
      final thumbData = (await tester.runAsync(
        () => _makeSolidPng(width: 40, height: 30),
      ))!;
      final lazyItem = CaptureItem(
        id: 'lazy_ui',
        filePath: '${tempDir.path}/lazy_ui.png',
        thumbnailImage: thumbData.image,
        width: 1920,
        height: 1080,
        capturedAt: DateTime(2026, 12, 16, 12, 0, 0),
        mode: CaptureMode.region,
      );
      addTearDown(lazyItem.dispose);

      expect(lazyItem.isImageLoaded, isFalse);
      expect(lazyItem.thumbnailImage, isNotNull);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HistorySidebar(
              items: [lazyItem],
              selectedItem: lazyItem,
              onSelectItem: (_) {},
              onDeleteItem: (_) {},
            ),
          ),
        ),
      );

      expect(find.byType(RawImage), findsOneWidget);
      expect(find.text('1920x1080'), findsOneWidget);
    });
  });
}
