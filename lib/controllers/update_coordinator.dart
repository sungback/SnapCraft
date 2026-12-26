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
           isTestEnvironment ??
           Platform.environment.containsKey('FLUTTER_TEST'),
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
  String? get availableUpdateVersion => (_latestReleaseInfo?.hasUpdate ?? false)
      ? _latestReleaseInfo?.latestVersion
      : null;

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// 현재 앱 버전을 조회하고, 테스트 환경이 아니면 1시간 간격의 백그라운드 업데이트 확인 타이머를 시작합니다.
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

  /// 트레이에서 창을 다시 열었을 때 마지막 확인으로부터 15분 이상 지났다면 조용히 업데이트를 재확인합니다.
  Future<void> checkIfCooldownElapsed() async {
    if (_isTestEnvironment) return;
    final lastChecked = _lastUpdateCheckAt;
    if (lastChecked == null ||
        _now().difference(lastChecked) >= resumeRecheckCooldown) {
      await checkSilently();
    }
  }

  /// 사용자 방해 없이 최신 릴리스를 조회하고, 아직 알리지 않은 새 버전이면 `onNewReleaseAvailable`을 한 번만 호출합니다.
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

  /// 업데이트 다이얼로그를 닫은 뒤 `UpdateService`가 들고 있는 최신 릴리스 정보를 화면 상태에 반영합니다.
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
