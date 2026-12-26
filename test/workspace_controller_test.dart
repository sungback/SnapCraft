import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:screen_capturer/screen_capturer.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snap_craft/controllers/workspace_controller.dart';
import 'package:snap_craft/models/annotation.dart';
import 'package:snap_craft/models/capture_item.dart';

Future<CaptureItem> _createDummyCapture(
  Directory dir,
  String id, {
  int width = 40,
  int height = 30,
}) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(Colors.blueGrey, BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer
      .asUint8List();
  final file = File('${dir.path}/$id.png');
  await file.writeAsBytes(bytes);

  return CaptureItem(
    id: id,
    filePath: file.path,
    originalBytes: bytes,
    decodedImage: image,
    capturedAt: DateTime.now(),
    mode: CaptureMode.region,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('snap_craft_ctrl_test');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('WorkspaceController', () {
    test('히스토리 추가 및 최대 보관 개수(maxHistoryItems) 초과 시 오래된 항목을 정리한다', () async {
      final controller = WorkspaceController();
      addTearDown(controller.dispose);

      for (var i = 0; i < WorkspaceController.maxHistoryItems + 3; i++) {
        final item = await _createDummyCapture(tempDir, 'cap_$i');
        controller.addCaptureItem(item);
      }

      expect(controller.history.length, WorkspaceController.maxHistoryItems);
      expect(
        controller.selectedItem?.id,
        'cap_${WorkspaceController.maxHistoryItems + 2}',
      );
    });

    test('주석 추가·이동·삭제·Undo·Redo가 선택 상태와 함께 일관되게 동작한다', () async {
      final controller = WorkspaceController();
      addTearDown(controller.dispose);

      final item = await _createDummyCapture(tempDir, 'edit_item');
      controller.addCaptureItem(item);

      const ann = AnnotationItem(
        id: 'a1',
        tool: AnnotationTool.rectangle,
        color: Colors.red,
        strokeWidth: 4,
        points: [Offset(5, 5), Offset(20, 20)],
      );

      controller.addAnnotation(ann);
      expect(item.annotations.length, 1);
      expect(controller.selectedAnnotationId, 'a1');

      final moved = ann.translated(const Offset(5, 5));
      controller.updateAnnotation(moved);
      expect(item.annotations.single.points, const [
        Offset(10, 10),
        Offset(25, 25),
      ]);

      // 첫 번째 Undo: 이동 전 좌표로 복원
      controller.undo();
      expect(item.annotations.length, 1);
      expect(item.annotations.single.points, const [
        Offset(5, 5),
        Offset(20, 20),
      ]);
      expect(item.redoStack.length, 1);
      expect(controller.selectedAnnotationId, 'a1');

      // 두 번째 Undo: 추가 전 상태(빈 목록)로 복원
      controller.undo();
      expect(item.annotations, isEmpty);
      expect(item.redoStack.length, 2);
      expect(controller.selectedAnnotationId, isNull);

      // Redo 두 번으로 이동된 상태까지 재적용
      controller.redo();
      expect(item.annotations.length, 1);
      expect(item.annotations.single.points, const [
        Offset(5, 5),
        Offset(20, 20),
      ]);
      controller.redo();
      expect(item.annotations.single.points, const [
        Offset(10, 10),
        Offset(25, 25),
      ]);
      expect(item.redoStack, isEmpty);

      controller.selectAnnotation('a1');
      expect(controller.selectedAnnotationId, 'a1');

      controller.deleteSelectedAnnotation();
      expect(item.annotations, isEmpty);
      expect(item.canUndo, isTrue);
      expect(controller.selectedAnnotationId, isNull);
    });

    test('복수 주석 중 하나를 이동 후 Undo/Redo 시 대상 주석만 복원/재적용된다', () async {
      final controller = WorkspaceController();
      addTearDown(controller.dispose);

      final item = await _createDummyCapture(tempDir, 'move_multi');
      controller.addCaptureItem(item);

      const ann1 = AnnotationItem(
        id: 'a1',
        tool: AnnotationTool.rectangle,
        color: Colors.red,
        strokeWidth: 4,
        points: [Offset(1, 1), Offset(10, 10)],
      );
      const ann2 = AnnotationItem(
        id: 'a2',
        tool: AnnotationTool.arrow,
        color: Colors.blue,
        strokeWidth: 4,
        points: [Offset(2, 2), Offset(15, 15)],
      );

      controller.addAnnotation(ann1);
      controller.addAnnotation(ann2);
      controller.updateAnnotation(ann1.translated(const Offset(10, 20)));

      expect(item.annotations[0].points, const [
        Offset(11, 21),
        Offset(20, 30),
      ]);
      expect(item.annotations[1].points, ann2.points);

      controller.undo();
      expect(item.annotations[0].points, ann1.points);
      expect(item.annotations[1].points, ann2.points);

      controller.redo();
      expect(item.annotations[0].points, const [
        Offset(11, 21),
        Offset(20, 30),
      ]);
      expect(item.annotations[1].points, ann2.points);
    });

    test('특정 주석 삭제 후 Undo로 원래 순서대로 복원되고 Redo로 다시 삭제된다', () async {
      final controller = WorkspaceController();
      addTearDown(controller.dispose);

      final item = await _createDummyCapture(tempDir, 'delete_restore');
      controller.addCaptureItem(item);

      const ann1 = AnnotationItem(
        id: 'a1',
        tool: AnnotationTool.pen,
        color: Colors.red,
        strokeWidth: 3,
        points: [Offset(1, 1)],
      );
      const ann2 = AnnotationItem(
        id: 'a2',
        tool: AnnotationTool.rectangle,
        color: Colors.green,
        strokeWidth: 3,
        points: [Offset(2, 2), Offset(8, 8)],
      );
      const ann3 = AnnotationItem(
        id: 'a3',
        tool: AnnotationTool.text,
        color: Colors.blue,
        strokeWidth: 3,
        points: [Offset(5, 5)],
        text: 'hi',
      );

      controller.addAnnotation(ann1);
      controller.addAnnotation(ann2);
      controller.addAnnotation(ann3);

      // 중간 주석 삭제 후 Undo/Redo
      controller.deleteSelectedAnnotation('a2');
      expect(item.annotations.map((e) => e.id).toList(), ['a1', 'a3']);

      controller.undo();
      expect(item.annotations.map((e) => e.id).toList(), ['a1', 'a2', 'a3']);

      controller.redo();
      expect(item.annotations.map((e) => e.id).toList(), ['a1', 'a3']);

      // 첫 번째 주석 및 단독 주석 삭제 후 Undo
      controller.deleteSelectedAnnotation('a1');
      expect(item.annotations.map((e) => e.id).toList(), ['a3']);
      controller.deleteSelectedAnnotation('a3');
      expect(item.annotations, isEmpty);
      expect(item.canUndo, isTrue);

      controller.undo();
      expect(item.annotations.map((e) => e.id).toList(), ['a3']);
    });

    test('clearAnnotations 후 Undo로 모든 주석이 복원되고 Redo로 다시 초기화된다', () async {
      final controller = WorkspaceController();
      addTearDown(controller.dispose);

      final item = await _createDummyCapture(tempDir, 'clear_restore');
      controller.addCaptureItem(item);

      controller.addAnnotation(
        const AnnotationItem(
          id: 'a1',
          tool: AnnotationTool.pen,
          color: Colors.red,
          strokeWidth: 3,
          points: [Offset(1, 1)],
        ),
      );
      controller.addAnnotation(
        const AnnotationItem(
          id: 'a2',
          tool: AnnotationTool.rectangle,
          color: Colors.yellow,
          strokeWidth: 3,
          points: [Offset(2, 2), Offset(10, 10)],
        ),
      );

      controller.clearAnnotations();
      expect(item.annotations, isEmpty);
      expect(item.canUndo, isTrue);

      controller.undo();
      expect(item.annotations.map((e) => e.id).toList(), ['a1', 'a2']);

      controller.redo();
      expect(item.annotations, isEmpty);
    });

    test('Undo 이후 새 주석 추가 시 redoStack이 비워진다', () async {
      final controller = WorkspaceController();
      addTearDown(controller.dispose);

      final item = await _createDummyCapture(tempDir, 'branch_redo');
      controller.addCaptureItem(item);

      controller.addAnnotation(
        const AnnotationItem(
          id: 'a1',
          tool: AnnotationTool.pen,
          color: Colors.red,
          strokeWidth: 3,
          points: [Offset(1, 1)],
        ),
      );
      controller.undo();
      expect(item.canRedo, isTrue);

      controller.addAnnotation(
        const AnnotationItem(
          id: 'a2',
          tool: AnnotationTool.pen,
          color: Colors.blue,
          strokeWidth: 3,
          points: [Offset(2, 2)],
        ),
      );
      expect(item.canRedo, isFalse);
      expect(item.redoStack, isEmpty);
    });

    test('CaptureItem.maxUndoSteps 초과 편집 시 undoStack 길이가 제한된다', () async {
      final controller = WorkspaceController();
      addTearDown(controller.dispose);

      final item = await _createDummyCapture(tempDir, 'max_undo');
      controller.addCaptureItem(item);

      for (var i = 0; i < CaptureItem.maxUndoSteps + 15; i++) {
        controller.addAnnotation(
          AnnotationItem(
            id: 'a_$i',
            tool: AnnotationTool.pen,
            color: Colors.red,
            strokeWidth: 3,
            points: [Offset(i.toDouble(), i.toDouble())],
          ),
        );
      }

      expect(item.undoStack.length, CaptureItem.maxUndoSteps);
    });

    test('toggleHideWindowDuringCapture 설정이 저장되고 새 컨트롤러에서 복원된다', () async {
      SharedPreferences.setMockInitialValues({});
      final controller = WorkspaceController();
      addTearDown(controller.dispose);
      await controller.loadExportSettings();
      expect(controller.hideWindowDuringCapture, isTrue);

      controller.toggleHideWindowDuringCapture();
      expect(controller.hideWindowDuringCapture, isFalse);
      await Future<void>.delayed(Duration.zero);

      final restored = WorkspaceController();
      addTearDown(restored.dispose);
      await restored.loadExportSettings();
      expect(restored.hideWindowDuringCapture, isFalse);
    });
  });
}
