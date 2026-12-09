import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snap_craft/services/hotkey_service.dart';
import 'package:snap_craft/widgets/shortcut_settings_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const hotkeyChannel = MethodChannel('dev.leanflutter.plugins/hotkey_manager');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<String> calls;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    calls = <String>[];
    messenger.setMockMethodCallHandler(hotkeyChannel, (call) async {
      calls.add(call.method);
      return null;
    });
    await HotkeyService.instance.initialize((_) {});
    calls.clear();
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(hotkeyChannel, null);
  });

  testWidgets(
    'suspends global hotkeys during recording and resumes on cancel or close',
    (tester) async {
      tester.view.physicalSize = const Size(1180, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) =>
                      ShortcutSettingsDialog(onShortcutsUpdated: () {}),
                ),
                child: const Text('열기'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('열기'));
      await tester.pumpAndSettle();

      // Start recording -> suspends global hotkeys
      await tester.tap(find.text('변경').first);
      await tester.pumpAndSettle();
      expect(calls, ['unregisterAll']);
      calls.clear();

      // Cancel recording -> resumes all 3 global hotkeys
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();
      expect(
        calls,
        ['unregisterAll', 'register', 'register', 'register'],
      );
      calls.clear();

      // Start recording again, then close dialog without saving -> resumes on dispose
      await tester.tap(find.text('변경').first);
      await tester.pumpAndSettle();
      expect(calls, ['unregisterAll']);
      calls.clear();

      await tester.tap(find.text('닫기'));
      await tester.pumpAndSettle();
      expect(
        calls,
        ['unregisterAll', 'register', 'register', 'register'],
      );
    },
  );
}
