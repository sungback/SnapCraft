import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snap_craft/models/annotation.dart';
import 'package:snap_craft/widgets/top_toolbar.dart';

void main() {
  Future<void> pumpToolbar(
    WidgetTester tester, {
    bool hasCapture = false,
    bool busy = false,
    String? directory,
    bool autoSaveEnabled = false,
    bool canUndo = false,
    bool canRedo = false,
    bool? canClear,
    VoidCallback? onChoose,
    VoidCallback? onClear,
    VoidCallback? onToggleAutoSave,
    VoidCallback? onSaveAs,
    ValueChanged<AnnotationTool>? onSelectTool,
    VoidCallback? onDeleteSelectedAnnotation,
    Size surfaceSize = const Size(880, 780),
  }) async {
    await tester.binding.setSurfaceSize(surfaceSize);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TopToolbar(
            hasActiveCapture: hasCapture,
            isCapturing: false,
            selectedTool: AnnotationTool.pen,
            selectedColor: Colors.red,
            strokeWidth: 5,
            canUndo: canUndo,
            canRedo: canRedo,
            canClear: canClear,
            onTriggerCapture: (_) {},
            onSelectTool: onSelectTool ?? (_) {},
            onSelectColor: (_) {},
            onSelectStrokeWidth: (_) {},
            onUndo: () {},
            onRedo: () {},
            onClearAnnotations: () {},
            onCopyClipboard: () {},
            onSaveFile: () {},
            saveDirectory: directory,
            autoSaveEnabled: autoSaveEnabled,
            isExportBusy: busy,
            onChooseSaveDirectory: onChoose ?? () {},
            onClearSaveDirectory: onClear ?? () {},
            onToggleAutoSave: onToggleAutoSave,
            onSaveFileAs: onSaveAs ?? () {},
            onOpenShortcutSettings: () {},
            onOpenUpdateDialog: () {},
            onDeleteSelectedAnnotation: onDeleteSelectedAnnotation,
          ),
        ),
      ),
    );
  }

  testWidgets('folder selection is available without a capture', (
    tester,
  ) async {
    var choices = 0;
    await pumpToolbar(tester, onChoose: () => choices++);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'PNG 저장'))
          .onPressed,
      isNull,
    );
    await tester.tap(find.byTooltip('PNG 저장 옵션'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<PopupMenuItem<Object?>>(
            find.ancestor(
              of: find.text('다른 위치에 저장…'),
              matching: find.byWidgetPredicate(
                (widget) => widget is PopupMenuItem,
              ),
            ),
          )
          .enabled,
      isFalse,
    );
    expect(
      tester
          .widget<PopupMenuItem<Object?>>(
            find.ancestor(
              of: find.text('저장 폴더 지정 해제'),
              matching: find.byWidgetPredicate(
                (widget) => widget is PopupMenuItem,
              ),
            ),
          )
          .enabled,
      isFalse,
    );
    await tester.tap(find.text('저장 폴더 지정…'));
    await tester.pumpAndSettle();
    expect(choices, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('security redaction tool is selectable at minimum width', (
    tester,
  ) async {
    AnnotationTool? selected;
    await pumpToolbar(
      tester,
      hasCapture: true,
      onSelectTool: (tool) => selected = tool,
      onDeleteSelectedAnnotation: () {},
    );
    expect(find.text('모자이크'), findsNothing);
    expect(find.byIcon(Icons.shield_rounded), findsOneWidget);
    // At 880px minimum width, compact icon-only mode keeps the entire row visible.
    expect(find.text('보안 가림'), findsNothing);
    expect(
      tester.getRect(find.byIcon(Icons.delete_sweep_outlined)).right,
      lessThanOrEqualTo(880),
    );
    await tester.tap(find.byIcon(Icons.shield_rounded));
    await tester.pumpAndSettle();
    expect(selected, AnnotationTool.redaction);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'blur tool is selectable next to security redaction at minimum width',
    (tester) async {
      AnnotationTool? selected;
      await pumpToolbar(
        tester,
        hasCapture: true,
        onSelectTool: (tool) => selected = tool,
      );
      expect(find.byIcon(Icons.blur_on_rounded), findsOneWidget);
      final redactionRect = tester.getRect(find.byIcon(Icons.shield_rounded));
      final blurRect = tester.getRect(find.byIcon(Icons.blur_on_rounded));
      expect(blurRect.left, greaterThan(redactionRect.right));
      await tester.tap(find.byIcon(Icons.blur_on_rounded));
      await tester.pumpAndSettle();
      expect(selected, AnnotationTool.blur);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'markup tools show text labels at wide width and action row fits single line at default width',
    (tester) async {
      AnnotationTool? selected;
      await pumpToolbar(
        tester,
        hasCapture: true,
        surfaceSize: const Size(1400, 780),
        onSelectTool: (tool) => selected = tool,
      );
      expect(find.text('보안 가림'), findsOneWidget);
      expect(find.text('블러'), findsOneWidget);
      await tester.tap(find.text('블러'));
      await tester.pumpAndSettle();
      expect(selected, AnnotationTool.blur);

      await pumpToolbar(
        tester,
        hasCapture: true,
        surfaceSize: const Size(1180, 780),
      );
      final captureCenterY = tester.getCenter(find.text('영역 캡처')).dy;
      final saveCenterY = tester.getCenter(find.text('PNG 저장')).dy;
      expect((captureCenterY - saveCenterY).abs(), lessThanOrEqualTo(4.0));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('busy export disables saving and the menu', (tester) async {
    await pumpToolbar(tester, hasCapture: true, busy: true);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'PNG 저장'))
          .onPressed,
      isNull,
    );
    await tester.tap(find.byTooltip('PNG 저장 옵션'));
    await tester.pumpAndSettle();
    expect(find.text('저장 폴더 지정…'), findsNothing);
  });

  testWidgets('long folder path fits at minimum width and actions work', (
    tester,
  ) async {
    final directory = '/한글 폴더/${List.filled(30, '긴 경로').join('/')}/';
    var clears = 0;
    var saves = 0;
    await pumpToolbar(
      tester,
      hasCapture: true,
      directory: directory,
      onClear: () => clears++,
      onSaveAs: () => saves++,
    );
    await tester.tap(find.byTooltip('PNG 저장 옵션'));
    await tester.pumpAndSettle();
    expect(find.text('저장 폴더 변경…'), findsOneWidget);
    expect(find.byTooltip(directory), findsOneWidget);
    expect(
      tester.widget<Text>(find.text(directory)).overflow,
      TextOverflow.ellipsis,
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('다른 위치에 저장…'));
    await tester.pumpAndSettle();
    expect(saves, 1);
    await tester.tap(find.byTooltip('PNG 저장 옵션'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('저장 폴더 지정 해제'));
    await tester.pumpAndSettle();
    expect(clears, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('auto-save menu item toggles and updates tooltip', (
    tester,
  ) async {
    var toggles = 0;
    await pumpToolbar(
      tester,
      directory: '/캡처',
      onToggleAutoSave: () => toggles++,
    );
    await tester.tap(find.byTooltip('PNG 저장 옵션'));
    await tester.pumpAndSettle();
    expect(find.text('캡처 시 자동 저장'), findsOneWidget);
    await tester.tap(
      find.ancestor(
        of: find.text('캡처 시 자동 저장'),
        matching: find.byWidgetPredicate(
          (widget) => widget is CheckedPopupMenuItem,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(toggles, 1);

    await pumpToolbar(
      tester,
      directory: '/캡처',
      autoSaveEnabled: true,
      onToggleAutoSave: () => toggles++,
    );
    expect(find.byTooltip('PNG 저장 옵션 (자동 저장 켜짐)'), findsOneWidget);
    await tester.tap(find.byTooltip('PNG 저장 옵션 (자동 저장 켜짐)'));
    await tester.pumpAndSettle();
    final checkedItem = tester.widget<CheckedPopupMenuItem<dynamic>>(
      find.ancestor(
        of: find.text('캡처 시 자동 저장'),
        matching: find.byWidgetPredicate(
          (widget) => widget is CheckedPopupMenuItem,
        ),
      ),
    );
    expect(checkedItem.checked, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('canUndo=true, canClear=false일 때 실행 취소는 활성화되고 전체 지우기는 비활성화된다', (
    tester,
  ) async {
    await pumpToolbar(tester, hasCapture: true, canUndo: true, canClear: false);

    final undoButton = tester.widget<IconButton>(
      find.ancestor(
        of: find.byIcon(Icons.undo_rounded),
        matching: find.byType(IconButton),
      ),
    );
    final clearButton = tester.widget<IconButton>(
      find.ancestor(
        of: find.byIcon(Icons.delete_sweep_outlined),
        matching: find.byType(IconButton),
      ),
    );

    expect(undoButton.onPressed, isNotNull);
    expect(clearButton.onPressed, isNull);
  });
}
