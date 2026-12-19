import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snap_craft/services/update_service.dart';
import 'package:snap_craft/widgets/update_dialog.dart';

void main() {
  ReleaseInfo buildRelease({
    required String current,
    required String latest,
    required bool hasUpdate,
  }) {
    return ReleaseInfo(
      currentVersion: current,
      latestVersion: latest,
      tagName: 'v$latest',
      releaseTitle: 'SnapCraft v$latest',
      releaseNotes: '테스트 릴리즈 노트',
      htmlUrl: 'https://github.com/sungback/SnapCraft/releases',
      downloadUrl: null,
      assetName: null,
      assetSize: 0,
      hasUpdate: hasUpdate,
    );
  }

  testWidgets(
    '업데이트 창을 열었을 때 기존 캐시가 최신 상태(hasUpdate=false)면 자동으로 새 버전을 재확인한다',
    (tester) async {
      var checkCalls = 0;
      final staleCached = buildRelease(
        current: '1.0.29',
        latest: '1.0.29',
        hasUpdate: false,
      );
      final freshLatest = buildRelease(
        current: '1.0.29',
        latest: '1.0.30',
        hasUpdate: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UpdateDialog(
              initialReleaseInfo: staleCached,
              checkForUpdateOverride: () async {
                checkCalls++;
                return freshLatest;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(checkCalls, 1);
      expect(find.text('새 버전을 사용할 수 있습니다!'), findsOneWidget);
      expect(find.textContaining('최신 버전: v1.0.30'), findsOneWidget);
    },
  );

  testWidgets(
    '이미 새 버전(hasUpdate=true)이 감지된 상태면 창을 열 때 중복 조회하지 않는다',
    (tester) async {
      var checkCalls = 0;
      final detected = buildRelease(
        current: '1.0.29',
        latest: '1.0.30',
        hasUpdate: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UpdateDialog(
              initialReleaseInfo: detected,
              checkForUpdateOverride: () async {
                checkCalls++;
                return detected;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(checkCalls, 0);
      expect(find.text('새 버전을 사용할 수 있습니다!'), findsOneWidget);
    },
  );

  testWidgets('업데이트 설치 시 onBeforeExit 콜백이 설치 함수로 전달되어 실행된다', (tester) async {
    var beforeExitCalled = false;
    final detected = ReleaseInfo(
      currentVersion: '1.0.29',
      latestVersion: '1.0.30',
      tagName: 'v1.0.30',
      releaseTitle: 'SnapCraft v1.0.30',
      releaseNotes: '테스트 릴리즈 노트',
      htmlUrl: 'https://github.com/sungback/SnapCraft/releases',
      downloadUrl: 'https://example.com/SnapCraft.zip',
      assetName: 'SnapCraft.zip',
      assetSize: 1024,
      hasUpdate: true,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UpdateDialog(
            initialReleaseInfo: detected,
            onBeforeExit: () async {
              beforeExitCalled = true;
            },
            installUpdateOverride: (
              release, {
              required onProgress,
              onBeforeExit,
            }) async {
              expect(release.latestVersion, '1.0.30');
              await onBeforeExit?.call();
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('지금 업데이트 및 재시작'));
    await tester.pumpAndSettle();

    expect(beforeExitCalled, isTrue);
  });
}
