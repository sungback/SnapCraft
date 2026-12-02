import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../services/update_service.dart';

/// 앱 버전 조회, 주기적(1시간) 업데이트 확인, 복원 쿨다운(15분) 및 중복 알림 방지를 조율합니다.
class UpdateCoordinator extends ChangeNotifier {
  static const Duration updateCheckInterval = Duration(hours: 1);
  static const Duration resumeRecheckCooldown = Duration(minutes: 15);

  UpdateCoordinator({
    UpdateService? updateService,
    bool? isTestEnvironment,
    DateTime Function()? nowProvider,
    this.onNewReleaseAvailable,
  }) : _updateService = updateService ?? UpdateService.instance,
       _isTestEnvironment =
           isTestEnvironment ?? Platform.environment.containsKey('FLUTTER_TEST'),
       _now = nowProvider ?? DateTime.now;

  final UpdateService _updateService;
  final bool _isTestEnvironment;
  final DateTime Function() _now;
  final void Function(ReleaseInfo info)? onNewReleaseAvailable;

  String _appVersion = UpdateService.defaultVersion;
  ReleaseInfo? _latestReleaseInfo;
  Timer? _updateCheckTimer;
  DateTime? _lastUpdateCheckAt;
  String? _notifiedUpdateVersion;
  bool _isCheckingSilently = false;
  bool _disposed = false;

  String get appVersion => _appVersion;
  ReleaseInfo? get latestReleaseInfo => _latestReleaseInfo;
  String? get availableUpdateVersion =>
      (_latestReleaseInfo?.hasUpdate ?? false)
      ? _latestReleaseInfo?.latestVersion
      : null;

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<void> init({bool scheduleBackgroundChecks = true}) async {
    final ver = await _updateService.getCurrentVersion();
    if (_disposed) return;
    _appVersion = ver;
    _notify();

    if (!_isTestEnvironment && scheduleBackgroundChecks) {
      _updateCheckTimer?.cancel();
      _updateCheckTimer = Timer.periodic(updateCheckInterval, (_) {
        checkSilently();
      });
    }
  }

  Future<void> checkIfCooldownElapsed() async {
    if (_isTestEnvironment) return;
    final lastChecked = _lastUpdateCheckAt;
    if (lastChecked == null ||
        _now().difference(lastChecked) >= resumeRecheckCooldown) {
      await checkSilently();
    }
  }

  Future<ReleaseInfo?> checkSilently() async {
    if (_isCheckingSilently || _disposed) return null;
    _isCheckingSilently = true;
    try {
      _lastUpdateCheckAt = _now();
      final info = await _updateService.checkForUpdate();
      if (_disposed || info == null) return null;

      _latestReleaseInfo = info;
      _notify();

      if (info.hasUpdate && _notifiedUpdateVersion != info.latestVersion) {
        _notifiedUpdateVersion = info.latestVersion;
        onNewReleaseAvailable?.call(info);
      }
      return info;
    } finally {
      _isCheckingSilently = false;
    }
  }

  void syncFromService() {
    _latestReleaseInfo = _updateService.latestReleaseInfo;
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _updateCheckTimer?.cancel();
    _updateCheckTimer = null;
    super.dispose();
  }
}
