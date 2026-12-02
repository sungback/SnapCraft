import 'package:flutter_test/flutter_test.dart';
import 'package:snap_craft/controllers/update_coordinator.dart';
import 'package:snap_craft/services/update_service.dart';

class _FakeUpdateService implements UpdateService {
  _FakeUpdateService({required this.version, this.release});

  final String version;
  final ReleaseInfo? release;
  int checkCount = 0;

  @override
  ReleaseInfo? get latestReleaseInfo => release;

  @override
  Future<String> getCurrentVersion() async => version;

  @override
  Future<ReleaseInfo?> checkForUpdate() async {
    checkCount++;
    return release;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ReleaseInfo _release({required String latest, required bool hasUpdate}) {
  return ReleaseInfo(
    currentVersion: '1.0.33',
    latestVersion: latest,
    tagName: 'v$latest',
    releaseTitle: 'SnapCraft v$latest',
    releaseNotes: 'Notes',
    htmlUrl: 'https://example.com',
    downloadUrl: null,
    assetName: null,
    assetSize: 0,
    hasUpdate: hasUpdate,
  );
}

void main() {
  group('UpdateCoordinator', () {
    test('동일한 새 버전에 대해서는 한 번만 알림 콜백을 호출한다', () async {
      final service = _FakeUpdateService(
        version: '1.0.33',
        release: _release(latest: '1.0.34', hasUpdate: true),
      );
      final notified = <String>[];
      final coordinator = UpdateCoordinator(
        updateService: service,
        isTestEnvironment: false,
        onNewReleaseAvailable: (info) => notified.add(info.latestVersion),
      );
      addTearDown(coordinator.dispose);

      await coordinator.init(scheduleBackgroundChecks: false);
      expect(coordinator.appVersion, '1.0.33');

      await coordinator.checkSilently();
      await coordinator.checkSilently();

      expect(service.checkCount, 2);
      expect(notified, ['1.0.34']);
      expect(coordinator.availableUpdateVersion, '1.0.34');
    });

    test('복원 쿨다운(15분) 내에는 재조회를 건너뛰고 쿨다운 경과 후에만 재확인한다', () async {
      var now = DateTime(2026, 12, 3, 8, 0, 0);
      final service = _FakeUpdateService(
        version: '1.0.33',
        release: _release(latest: '1.0.33', hasUpdate: false),
      );
      final coordinator = UpdateCoordinator(
        updateService: service,
        isTestEnvironment: false,
        nowProvider: () => now,
      );
      addTearDown(coordinator.dispose);

      await coordinator.checkIfCooldownElapsed();
      expect(service.checkCount, 1);

      now = now.add(const Duration(minutes: 10));
      await coordinator.checkIfCooldownElapsed();
      expect(service.checkCount, 1);

      now = now.add(const Duration(minutes: 5));
      await coordinator.checkIfCooldownElapsed();
      expect(service.checkCount, 2);
    });

    test('테스트 환경 플래그가 true이면 checkIfCooldownElapsed는 동작하지 않는다', () async {
      final service = _FakeUpdateService(version: '1.0.33');
      final coordinator = UpdateCoordinator(
        updateService: service,
        isTestEnvironment: true,
      );
      addTearDown(coordinator.dispose);

      await coordinator.checkIfCooldownElapsed();
      expect(service.checkCount, 0);
    });
  });
}
