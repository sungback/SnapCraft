import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:screen_capturer/screen_capturer.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef CaptureModeCallback = void Function(CaptureMode mode);

/// 앱이 백그라운드에 있을 때도 동작하는 OS 글로벌 캡처 단축키를 등록·저장·포맷하는 서비스
class HotkeyService {
  HotkeyService._();
  static final HotkeyService instance = HotkeyService._();

  static const String _prefKeyRegion = 'snap_craft_hotkey_region';
  static const String _prefKeyScreen = 'snap_craft_hotkey_screen';
  static const String _prefKeyWindow = 'snap_craft_hotkey_window';

  final Map<CaptureMode, HotKey> _hotKeys = {};
  CaptureModeCallback? _onTriggered;

  Map<CaptureMode, HotKey> get hotKeys => Map.unmodifiable(_hotKeys);

  HotKey get defaultRegionHotKey => HotKey(
    key: PhysicalKeyboardKey.keyA,
    modifiers: [
      Platform.isMacOS ? HotKeyModifier.meta : HotKeyModifier.control,
      HotKeyModifier.shift,
    ],
    scope: HotKeyScope.system,
  );

  HotKey get defaultScreenHotKey => HotKey(
    key: PhysicalKeyboardKey.keyS,
    modifiers: [
      Platform.isMacOS ? HotKeyModifier.meta : HotKeyModifier.control,
      HotKeyModifier.shift,
    ],
    scope: HotKeyScope.system,
  );

  HotKey get defaultWindowHotKey => HotKey(
    key: PhysicalKeyboardKey.keyW,
    modifiers: [
      Platform.isMacOS ? HotKeyModifier.meta : HotKeyModifier.control,
      HotKeyModifier.shift,
    ],
    scope: HotKeyScope.system,
  );

  /// 저장된 단축키를 불러와 OS에 일괄 등록합니다. 등록 실패 시에도 앱 실행은 유지합니다.
  Future<void> initialize(CaptureModeCallback onTriggered) async {
    _onTriggered = onTriggered;
    final prefs = await SharedPreferences.getInstance();

    _hotKeys[CaptureMode.region] =
        _loadHotKey(prefs, _prefKeyRegion) ?? defaultRegionHotKey;
    _hotKeys[CaptureMode.screen] =
        _loadHotKey(prefs, _prefKeyScreen) ?? defaultScreenHotKey;
    _hotKeys[CaptureMode.window] =
        _loadHotKey(prefs, _prefKeyWindow) ?? defaultWindowHotKey;

    try {
      await _registerAll();
    } on StateError catch (error) {
      // 일부 OS/권한 환경에서 등록이 실패해도 앱은 계속 실행한다.
      debugPrint('$error');
    }
  }

  HotKey? _loadHotKey(SharedPreferences prefs, String key) {
    final raw = prefs.getString(key);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return HotKey.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  Future<void> _registerAll() async {
    try {
      await hotKeyManager.unregisterAll();
    } catch (error) {
      throw StateError('단축키를 등록하지 못했습니다: $error');
    }

    final errors = <String>[];
    for (final entry in _hotKeys.entries) {
      final mode = entry.key;
      final hotKey = entry.value;
      try {
        await hotKeyManager.register(
          hotKey,
          keyDownHandler: (_) {
            _onTriggered?.call(mode);
          },
        );
      } catch (error) {
        errors.add('${mode.name}: $error');
      }
    }

    if (errors.isNotEmpty) {
      // 호출부가 사용자에게 알릴 수 있도록 다시 던진다. 시작 시에는 initialize가 삼킨다.
      throw StateError('단축키를 등록하지 못했습니다: ${errors.join(', ')}');
    }
  }

  /// 단축키 녹화 중 기존 글로벌 단축키가 실행되지 않도록 OS 등록을 일시 해제합니다.
  Future<void> suspend() async {
    try {
      await hotKeyManager.unregisterAll();
    } catch (_) {
      // 테스트 또는 미지원 환경에서는 무시합니다.
    }
  }

  /// 일시 해제했던 글로벌 단축키를 다시 OS에 등록합니다.
  Future<void> resume() async {
    await _registerAll();
  }

  /// 특정 캡처 모드의 단축키를 변경해 OS 등록을 확인한 뒤 저장합니다.
  Future<void> updateHotKey(CaptureMode mode, HotKey newHotKey) async {
    final previous = _hotKeys[mode];
    final scopedHotKey = HotKey(
      key: newHotKey.key,
      modifiers: newHotKey.modifiers,
      scope: HotKeyScope.system,
    );
    _hotKeys[mode] = scopedHotKey;

    try {
      await _registerAll();
    } catch (_) {
      if (previous != null) {
        _hotKeys[mode] = previous;
        try {
          await _registerAll();
        } catch (_) {}
      }
      rethrow;
    }

    final prefs = await SharedPreferences.getInstance();
    final prefKey = switch (mode) {
      CaptureMode.region => _prefKeyRegion,
      CaptureMode.screen => _prefKeyScreen,
      CaptureMode.window => _prefKeyWindow,
    };
    await prefs.setString(prefKey, jsonEncode(scopedHotKey.toJson()));
  }

  /// 사용자 지정 단축키를 모두 지우고 기본값으로 되돌립니다.
  Future<void> resetToDefaults() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefKeyRegion);
    await prefs.remove(_prefKeyScreen);
    await prefs.remove(_prefKeyWindow);

    _hotKeys[CaptureMode.region] = defaultRegionHotKey;
    _hotKeys[CaptureMode.screen] = defaultScreenHotKey;
    _hotKeys[CaptureMode.window] = defaultWindowHotKey;
    await _registerAll();
  }

  String formatHotKey(CaptureMode mode) {
    final hotKey = _hotKeys[mode];
    if (hotKey == null) return '';
    return formatHotKeyObject(hotKey);
  }

  /// 단축키 객체를 OS 관례(macOS: `⌘ ⇧ A`, Windows: `Ctrl + Shift + A`)에 맞는 문자열로 변환합니다.
  static String formatHotKeyObject(HotKey hotKey) {
    final isMac = Platform.isMacOS;
    final parts = <String>[];
    final modifiers = hotKey.modifiers ?? [];

    for (final mod in modifiers) {
      switch (mod) {
        case HotKeyModifier.meta:
          parts.add(isMac ? '⌘' : 'Win');
        case HotKeyModifier.control:
          parts.add(isMac ? '⌃' : 'Ctrl');
        case HotKeyModifier.shift:
          parts.add(isMac ? '⇧' : 'Shift');
        case HotKeyModifier.alt:
          parts.add(isMac ? '⌥' : 'Alt');
        case HotKeyModifier.capsLock:
          parts.add('Caps');
        case HotKeyModifier.fn:
          parts.add('Fn');
      }
    }

    final keyLabel = hotKey.key.keyLabel.isNotEmpty
        ? hotKey.key.keyLabel.toUpperCase()
        : (hotKey.physicalKey.debugName ?? 'Key');
    parts.add(keyLabel);

    return parts.join(isMac ? ' ' : ' + ');
  }
}
