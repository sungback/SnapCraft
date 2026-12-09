import 'package:shared_preferences/shared_preferences.dart';

/// PNG 저장 폴더 경로와 '캡처 시 자동 저장' 옵션을 `SharedPreferences`에 저장하고 복원합니다.
class ExportSettingsService {
  ExportSettingsService({this._preferences});

  static const _directoryKey = 'png_save_directory';
  static const _autoSaveKey = 'png_auto_save_on_capture';
  static const _hideWindowDuringCaptureKey = 'hide_window_during_capture';

  SharedPreferences? _preferences;
  String? _directory;
  bool _autoSave = false;
  bool _hideWindowDuringCapture = true;

  String? get directory => _directory;
  bool get autoSave => _autoSave;
  bool get hideWindowDuringCapture => _hideWindowDuringCapture;

  Future<SharedPreferences> _getPreferences() async =>
      _preferences ??= await SharedPreferences.getInstance();

  /// 저장된 폴더와 자동 저장·창 숨김 설정을 불러옵니다. 폴더가 없으면 자동 저장도 꺼진 상태로 취급합니다.
  Future<void> load() async {
    final preferences = await _getPreferences();
    _directory = _normalize(preferences.getString(_directoryKey));
    _autoSave = _directory != null && (preferences.getBool(_autoSaveKey) ?? false);
    _hideWindowDuringCapture =
        preferences.getBool(_hideWindowDuringCaptureKey) ?? true;
  }

  /// 저장 폴더를 변경하거나(`null` 전달 시 해제) 저장합니다. 폴더를 해제하면 자동 저장도 함께 끕니다.
  Future<void> setDirectory(String? directory) async {
    final next = _normalize(directory);
    final preferences = await _getPreferences();
    final saved = next == null
        ? await preferences.remove(_directoryKey)
        : await preferences.setString(_directoryKey, next);
    if (!saved) {
      throw StateError('PNG 저장 폴더 설정을 저장하지 못했습니다.');
    }
    _directory = next;
    if (next == null && _autoSave) {
      await preferences.setBool(_autoSaveKey, false);
      _autoSave = false;
    }
  }

  /// 캡처 시 자동 저장 옵션을 켜거나 끕니다. 저장 폴더가 지정되지 않은 상태에서는 켤 수 없습니다.
  Future<void> setAutoSave(bool enabled) async {
    if (enabled && _directory == null) {
      throw StateError('자동 저장을 켜려면 먼저 저장 폴더를 지정하세요.');
    }
    final preferences = await _getPreferences();
    final saved = await preferences.setBool(_autoSaveKey, enabled);
    if (!saved) {
      throw StateError('자동 저장 설정을 저장하지 못했습니다.');
    }
    _autoSave = enabled;
  }

  /// 캡처 시 앱 창 자동 숨김 옵션을 저장합니다.
  Future<void> setHideWindowDuringCapture(bool enabled) async {
    final preferences = await _getPreferences();
    final saved = await preferences.setBool(_hideWindowDuringCaptureKey, enabled);
    if (!saved) {
      throw StateError('창 숨김 설정을 저장하지 못했습니다.');
    }
    _hideWindowDuringCapture = enabled;
  }

  String? _normalize(String? directory) =>
      directory == null || directory.trim().isEmpty ? null : directory;
}
