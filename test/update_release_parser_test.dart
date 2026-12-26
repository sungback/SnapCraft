import 'package:flutter_test/flutter_test.dart';
import 'package:snap_craft/services/update_release_parser.dart';

void main() {
  group('UpdateReleaseParser', () {
    test('macOS에서는 .zip 에셋을 .dmg보다 우선 선택한다', () {
      final info = UpdateReleaseParser.parseReleaseJson(
        {
          'tag_name': 'v1.0.34',
          'name': 'SnapCraft v1.0.34',
          'body': '릴리즈 노트',
          'html_url':
              'https://github.com/sungback/SnapCraft/releases/tag/v1.0.34',
          'assets': [
            {
              'name': 'SnapCraft-macOS.dmg',
              'browser_download_url': 'https://example.com/SnapCraft-macOS.dmg',
              'size': 100,
            },
            {
              'name': 'SnapCraft-macOS.zip',
              'browser_download_url': 'https://example.com/SnapCraft-macOS.zip',
              'size': 200,
            },
            {
              'name': 'SHA256SUMS.txt',
              'browser_download_url': 'https://example.com/SHA256SUMS.txt',
              'size': 50,
            },
          ],
        },
        currentVersion: '1.0.33',
        versionDetected: true,
        isMacOS: true,
        isWindows: false,
        defaultReleasesUrl: 'https://github.com/sungback/SnapCraft/releases',
      );

      expect(info.hasUpdate, isTrue);
      expect(info.latestVersion, '1.0.34');
      expect(info.assetName, 'SnapCraft-macOS.zip');
      expect(info.assetSize, 200);
      expect(info.checksumUrl, 'https://example.com/SHA256SUMS.txt');
    });

    test('macOS에서 .zip이 없으면 .dmg를 폴백 선택한다', () {
      final info = UpdateReleaseParser.parseReleaseJson(
        {
          'tag_name': 'v1.0.34',
          'assets': [
            {
              'name': 'SnapCraft-macOS.dmg',
              'browser_download_url': 'https://example.com/SnapCraft-macOS.dmg',
              'size': 123,
            },
          ],
        },
        currentVersion: '1.0.33',
        versionDetected: true,
        isMacOS: true,
        isWindows: false,
        defaultReleasesUrl: 'https://github.com/sungback/SnapCraft/releases',
      );

      expect(info.assetName, 'SnapCraft-macOS.dmg');
    });

    test('Windows에서는 windows .zip 에셋을 선택한다', () {
      final info = UpdateReleaseParser.parseReleaseJson(
        {
          'tag_name': 'v1.0.34',
          'assets': [
            {
              'name': 'SnapCraft-macOS.zip',
              'browser_download_url': 'https://example.com/mac.zip',
              'size': 100,
            },
            {
              'name': 'SnapCraft-Windows-x64.zip',
              'browser_download_url': 'https://example.com/win.zip',
              'size': 300,
            },
          ],
        },
        currentVersion: '1.0.33',
        versionDetected: true,
        isMacOS: false,
        isWindows: true,
        defaultReleasesUrl: 'https://github.com/sungback/SnapCraft/releases',
      );

      expect(info.assetName, 'SnapCraft-Windows-x64.zip');
      expect(info.assetSize, 300);
    });

    test('versionDetected가 false이면 버전이 더 높아도 hasUpdate는 false이다', () {
      final info = UpdateReleaseParser.parseReleaseJson(
        {'tag_name': 'v9.9.9', 'assets': const []},
        currentVersion: '1.0.0',
        versionDetected: false,
        isMacOS: true,
        isWindows: false,
        defaultReleasesUrl: 'https://github.com/sungback/SnapCraft/releases',
      );

      expect(info.hasUpdate, isFalse);
    });

    test('isNewerVersion은 프리릴리즈에서 정식 버전 및 상위 프리릴리즈로의 업데이트를 감지한다', () {
      expect(
        UpdateReleaseParser.isNewerVersion('1.2.0-beta.1', '1.2.0'),
        isTrue,
      );
      expect(
        UpdateReleaseParser.isNewerVersion('1.2.0', '1.2.0-rc.1'),
        isFalse,
      );
      expect(
        UpdateReleaseParser.isNewerVersion('1.2.0-alpha.1', '1.2.0-beta.1'),
        isTrue,
      );
      expect(
        UpdateReleaseParser.isNewerVersion('1.2.0-beta.1', '1.2.0-beta.2'),
        isTrue,
      );
      expect(UpdateReleaseParser.isNewerVersion('1.2.0', '1.2.0'), isFalse);
    });
  });
}
