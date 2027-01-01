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
  final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer
      .asUint8List();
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
    storage = HistoryStorageService(directoryProvider: () async => historyDir);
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
          text:
              tool == AnnotationTool.text || tool == AnnotationTool.stepCounter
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
      expect(AnnotationItem.fromJson({'id': 123, 'tool': 'pen'}), isNull);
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
      final orphanImg = await File('${historyDir.path}/images/orphan_old.png')
          .writeAsString('orphan');
      final orphanThumb = await File('${historyDir.path}/thumbs/orphan_old.png')
          .writeAsString('orphan');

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
      await File('${historyDir.path}/index.json')
          .writeAsString('{corrupted json');

      final loaded = await storage.loadHistory();
      expect(loaded.items, isEmpty);
      expect(loaded.selectedId, isNull);
    });

    test('경로 순회가 포함된 index.json 파일명은 무시하고 외부 썸네일을 읽지 않는다', () async {
      final secretPng = await _makeSolidPng(
        width: 40,
        height: 40,
        color: Colors.red,
      );
      addTearDown(secretPng.image.dispose);
      final safeItem = await _createCapture(
        tempDir,
        'cap_safe',
        color: Colors.blue,
      );
      addTearDown(safeItem.dispose);

      await storage.persistItemAssets(safeItem);
      await File('${historyDir.path}/thumbs/cap_safe.png').delete();
      await File('${historyDir.path}/secret.png')
          .writeAsBytes(secretPng.bytes, flush: true);

      await File('${historyDir.path}/index.json').writeAsString('''
{
  "version": 1,
  "selectedId": "cap_safe",
  "items": [
    {
      "id": "traversal_img",
      "imageFile": "../secret.png",
      "thumbFile": "../secret.png",
      "width": 40,
      "height": 40,
      "capturedAt": "2026-01-01T00:00:00.000Z",
      "mode": "region",
      "annotations": []
    },
    {
      "id": "traversal_backslash",
      "imageFile": "..\\\\secret.png",
      "thumbFile": "cap_safe.png",
      "width": 40,
      "height": 40,
      "capturedAt": "2026-01-01T00:00:00.000Z",
      "mode": "region",
      "annotations": []
    },
    {
      "id": "cap_safe",
      "imageFile": "cap_safe.png",
      "thumbFile": "../secret.png",
      "width": 80,
      "height": 60,
      "capturedAt": "2026-01-01T00:00:00.000Z",
      "mode": "region",
      "annotations": []
    }
  ]
}
''');

      final loaded = await storage.loadHistory();
      addTearDown(() {
        for (final item in loaded.items) {
          item.dispose();
        }
      });

      expect(loaded.items.map((e) => e.id).toList(), ['cap_safe']);
      expect(
        loaded.items.single.thumbnailPath,
        '${historyDir.path}${Platform.pathSeparator}thumbs${Platform.pathSeparator}cap_safe.png',
      );
      expect(loaded.items.single.thumbnailImage, isNotNull);
      expect(loaded.items.single.thumbnailImage!.width, 80);
      expect(loaded.items.single.thumbnailImage!.height, 60);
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
      expect(
        loadedCount,
        lessThanOrEqualTo(WorkspaceController.maxDecodedInMemory),
      );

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

    testWidgets('HistorySidebar는 풀해상도가 내려간 항목도 썸네일로 정상 렌더링한다', (tester) async {
      final thumbData = (await tester.runAsync(
        () => _makeSolidPng(width: 40, height: 30),
      ))!;
      final lazyItem = CaptureItem(
        id: 'lazy_ui',
        filePath: '${tempDir.path}/lazy_ui.png',
        thumbnailImage: thumbData.image,
        width: 1920,
        height: 1080,
        capturedAt: DateTime(2026, 12, 16, 12),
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

    test('persistItemAssets 실패 항목은 index.json에 댕글링 참조로 기록되지 않는다', () async {
      final controller = WorkspaceController(historyStorage: storage);
      addTearDown(controller.dispose);

      final validItem = await _createCapture(tempDir, 'valid_item');
      controller.addCaptureItem(validItem);
      await controller.flushPersistence();

      // 존재하지 않는 원본 파일을 가리키는 실패 항목 추가
      final brokenImg = (await _makeSolidPng(width: 40, height: 30)).image;
      final missingItem = CaptureItem(
        id: 'missing_item',
        filePath: '${tempDir.path}/does_not_exist.png',
        decodedImage: brokenImg,
        width: 40,
        height: 30,
        capturedAt: DateTime.now(),
        mode: CaptureMode.region,
      );
      controller.addCaptureItem(missingItem);
      await controller.flushPersistence();

      final indexRaw = await File('${historyDir.path}/index.json')
          .readAsString();
      expect(indexRaw, contains('valid_item'));
      expect(indexRaw, isNot(contains('missing_item')));
    });

    test(
      '시작 직후 addCaptureItem 후 loadPersistedHistory가 병합되고 인덱스가 동기화된다',
      () async {
        final seedController = WorkspaceController(historyStorage: storage);
        final persisted = await _createCapture(tempDir, 'old_persisted');
        seedController.addCaptureItem(persisted);
        await seedController.flushPersistence();
        seedController.dispose();

        final controller = WorkspaceController(historyStorage: storage);
        addTearDown(controller.dispose);

        final fresh = await _createCapture(tempDir, 'new_before_load');
        controller.addCaptureItem(fresh);
        await controller.loadPersistedHistory();
        await controller.flushPersistence();

        expect(controller.history.map((e) => e.id).toList(), [
          'new_before_load',
          'old_persisted',
        ]);
        expect(controller.selectedItem?.id, 'new_before_load');

        final indexRaw = await File('${historyDir.path}/index.json')
            .readAsString();
        expect(indexRaw, contains('new_before_load'));
        expect(indexRaw, contains('old_persisted'));
      },
    );

    test('민감 주석 저장 실패를 알리고 이후 저장을 다시 시도할 수 있다', () async {
      var failWrites = false;
      final failingStorage = HistoryStorageService(
        directoryProvider: () async {
          if (failWrites) throw const FileSystemException('injected failure');
          return historyDir;
        },
      );
      final controller = WorkspaceController(historyStorage: failingStorage);
      addTearDown(controller.dispose);
      final item = await _createCapture(tempDir, 'failure_test');
      controller.addCaptureItem(item);
      await controller.flushPersistence();

      failWrites = true;
      controller.addAnnotation(
        const AnnotationItem(
          id: 'sensitive',
          tool: AnnotationTool.redaction,
          color: Colors.black,
          strokeWidth: 5,
          points: [Offset(5, 5), Offset(30, 30)],
        ),
      );
      await controller.flushPersistence();
      expect(controller.statusMessage, contains('히스토리 저장 실패'));

      failWrites = false;
      controller.undo();
      await controller.flushPersistence();
      controller.redo();
      await controller.flushPersistence();
      final index = await File('${historyDir.path}/index.json').readAsString();
      expect(index, isNot(contains('sensitive')));
      expect(
        await File('${historyDir.path}/images/failure_test.png').exists(),
        isTrue,
      );
    });

    test('보안 가림 적용 시 디스크 이미지/썸네일에 병합 덮어쓰고 index.json에서 제외한다', () async {
      final controller1 = WorkspaceController(historyStorage: storage);
      final item = await _createCapture(
        tempDir,
        'redact_persist',
        color: Colors.white,
      );
      controller1.addCaptureItem(item);
      controller1.addAnnotation(
        const AnnotationItem(
          id: 'rect_keep',
          tool: AnnotationTool.rectangle,
          color: Colors.blue,
          strokeWidth: 3.0,
          points: [Offset(2, 2), Offset(18, 18)],
        ),
      );
      controller1.addAnnotation(
        const AnnotationItem(
          id: 'redact_1',
          tool: AnnotationTool.redaction,
          color: Colors.black,
          strokeWidth: 5.0,
          points: [Offset(20, 15), Offset(60, 45)],
        ),
      );
      await controller1.flushPersistence();

      // index.json에는 비민감 주석만 남고 redaction은 제외된다.
      final indexRaw = await File('${historyDir.path}/index.json')
          .readAsString();
      expect(indexRaw, contains('rect_keep'));
      expect(indexRaw, isNot(contains('redact_1')));
      expect(indexRaw, isNot(contains('"redaction"')));

      // 디스크 images/thumbs 모두 가림 영역 픽셀이 검정(#000000)으로 병합되어 있어야 한다.
      Future<void> expectBlackCenterPixel(String path) async {
        final bytes = await File(path).readAsBytes();
        final codec = await ui.instantiateImageCodec(bytes);
        final image = (await codec.getNextFrame()).image;
        try {
          final rgba = (await image.toByteData())!.buffer.asUint8List();
          final cx = image.width ~/ 2;
          final cy = image.height ~/ 2;
          final offset = (cy * image.width + cx) * 4;
          expect(rgba[offset], 0);
          expect(rgba[offset + 1], 0);
          expect(rgba[offset + 2], 0);
        } finally {
          image.dispose();
          codec.dispose();
        }
      }

      await expectBlackCenterPixel(
        '${historyDir.path}/images/redact_persist.png',
      );
      await expectBlackCenterPixel(
        '${historyDir.path}/thumbs/redact_persist.png',
      );
      controller1.dispose();

      // 재시작 후에도 가림이 유지된 이미지와 비민감 주석이 복원된다.
      final controller2 = WorkspaceController(historyStorage: storage);
      addTearDown(controller2.dispose);
      await controller2.loadPersistedHistory();
      expect(controller2.selectedItem?.id, 'redact_persist');
      expect(controller2.selectedItem?.annotations.map((a) => a.id).toList(), [
        'rect_keep',
      ]);
    });

    test('블러 적용 시 디스크에 병합·인덱스 제외되고 같은 세션 undo 시 원본이 복원된다', () async {
      final controller = WorkspaceController(historyStorage: storage);
      addTearDown(controller.dispose);

      // 반쪽은 검정, 반쪽은 흰색인 이미지를 생성해 블러가 픽셀을 바꾸는지 검증
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, 40, 60),
        Paint()..color = Colors.black,
      );
      canvas.drawRect(
        const Rect.fromLTWH(40, 0, 40, 60),
        Paint()..color = Colors.white,
      );
      final picture = recorder.endRecording();
      final splitImg = await picture.toImage(80, 60);
      picture.dispose();
      final splitBytes = (await splitImg.toByteData(
        format: ui.ImageByteFormat.png,
      ))!.buffer.asUint8List();
      final splitFile = File('${tempDir.path}/blur_persist.png');
      await splitFile.writeAsBytes(splitBytes, flush: true);

      final item = CaptureItem(
        id: 'blur_persist',
        filePath: splitFile.path,
        originalBytes: splitBytes,
        decodedImage: splitImg,
        capturedAt: DateTime.now(),
        mode: CaptureMode.region,
      );
      controller.addCaptureItem(item);
      await controller.flushPersistence();

      final imagePath = '${historyDir.path}/images/blur_persist.png';
      final originalOnDisk = await File(imagePath).readAsBytes();

      controller.addAnnotation(
        const AnnotationItem(
          id: 'blur_1',
          tool: AnnotationTool.blur,
          color: Colors.blue,
          strokeWidth: 8.0,
          points: [Offset(20, 10), Offset(60, 50)],
        ),
      );
      await controller.flushPersistence();

      final blurredOnDisk = await File(imagePath).readAsBytes();
      expect(blurredOnDisk, isNot(equals(originalOnDisk)));
      final indexRaw = await File('${historyDir.path}/index.json')
          .readAsString();
      expect(indexRaw, isNot(contains('blur_1')));
      expect(indexRaw, isNot(contains('"blur"')));

      // 같은 세션에서 undo하면 원본 픽셀이 디스크에 다시 복원된다.
      controller.undo();
      await controller.flushPersistence();
      final restoredOnDisk = await File(imagePath).readAsBytes();
      expect(restoredOnDisk, equals(originalOnDisk));
    });

    test(
      'persistItemAssets 직후 deleteItemAssets 호출 시 디스크에 파일이 남지 않는다',
      () async {
        final item = await _createCapture(tempDir, 'race_delete_service');
        addTearDown(item.dispose);

        // 두 작업을 대기 없이 연속 호출해 항목별 체인 직렬화를 검증한다.
        final persistFuture = storage.persistItemAssets(item);
        final deleteFuture = storage.deleteItemAssets(item.id);
        await Future.wait([persistFuture, deleteFuture]);
        await storage.flush();

        expect(
          await File('${historyDir.path}/images/race_delete_service.png')
              .exists(),
          isFalse,
        );
        expect(
          await File('${historyDir.path}/thumbs/race_delete_service.png')
              .exists(),
          isFalse,
        );
      },
    );

    test(
      'addCaptureItem 직후 deleteCaptureItem 호출 시 에셋과 인덱스에 잔존하지 않는다',
      () async {
        final controller = WorkspaceController(historyStorage: storage);
        addTearDown(controller.dispose);

        final item = await _createCapture(tempDir, 'race_delete_ctrl');
        controller.addCaptureItem(item);
        controller.deleteCaptureItem(item);
        await controller.flushPersistence();

        expect(
          await File('${historyDir.path}/images/race_delete_ctrl.png').exists(),
          isFalse,
        );
        expect(
          await File('${historyDir.path}/thumbs/race_delete_ctrl.png').exists(),
          isFalse,
        );
        final indexFile = File('${historyDir.path}/index.json');
        if (await indexFile.exists()) {
          final raw = await indexFile.readAsString();
          expect(raw, isNot(contains('race_delete_ctrl')));
        }
      },
    );

    test('민감 주석 항목이 4개 이상이어도 LRU 한도를 유지하고 재로딩 후 Undo 시 원본이 복원된다', () async {
      final controller = WorkspaceController(historyStorage: storage);
      addTearDown(controller.dispose);

      Uint8List? oldestOriginalBytes;
      for (var i = 0; i < 5; i++) {
        final item = await _createCapture(tempDir, 'sensitive_lru_$i');
        if (i == 0) {
          oldestOriginalBytes = Uint8List.fromList(item.originalBytes);
        }
        controller.addCaptureItem(item);
        controller.addAnnotation(
          AnnotationItem(
            id: 'redact_$i',
            tool: AnnotationTool.redaction,
            color: Colors.black,
            strokeWidth: 3.0,
            points: const [Offset(10, 10), Offset(50, 40)],
          ),
        );
      }
      await controller.flushPersistence();

      final loadedCount = controller.history
          .where((item) => item.isImageLoaded)
          .length;
      expect(
        loadedCount,
        lessThanOrEqualTo(WorkspaceController.maxDecodedInMemory),
      );

      final oldest = controller.history.last;
      expect(oldest.id, 'sensitive_lru_0');
      expect(oldest.isImageLoaded, isFalse);
      expect(oldest.hasOriginalBytesInMemory, isTrue);

      final imagePath = '${historyDir.path}/images/sensitive_lru_0.png';
      final redactedOnDisk = await File(imagePath).readAsBytes();
      expect(redactedOnDisk, isNot(equals(oldestOriginalBytes)));

      controller.selectItem(oldest);
      final reloaded = await controller.ensureItemImageLoaded(oldest);
      expect(reloaded, isTrue);
      expect(oldest.isImageLoaded, isTrue);

      controller.undo();
      await controller.flushPersistence();

      final restoredOnDisk = await File(imagePath).readAsBytes();
      expect(restoredOnDisk, equals(oldestOriginalBytes));
    });

    test('영속화 전(persistedPath 없음) LRU 축출 시 메모리 원본 바이트를 유지해 재로딩한다', () async {
      final controller = WorkspaceController();
      addTearDown(controller.dispose);

      for (var i = 0; i < 5; i++) {
        final item = await _createCapture(tempDir, 'unpersisted_lru_$i');
        controller.addCaptureItem(item);
      }

      final loadedCount = controller.history
          .where((item) => item.isImageLoaded)
          .length;
      expect(
        loadedCount,
        lessThanOrEqualTo(WorkspaceController.maxDecodedInMemory),
      );

      final oldest = controller.history.last;
      expect(oldest.persistedPath, isNull);
      expect(oldest.isImageLoaded, isFalse);
      expect(oldest.hasOriginalBytesInMemory, isTrue);

      // 원본 임시 파일이 없더라도 메모리에 보존된 바이트로 재로딩할 수 있어야 한다.
      await File(oldest.filePath).delete();
      controller.selectItem(oldest);
      final reloaded = await controller.ensureItemImageLoaded(oldest);
      expect(reloaded, isTrue);
      expect(oldest.isImageLoaded, isTrue);
    });
  });
}
