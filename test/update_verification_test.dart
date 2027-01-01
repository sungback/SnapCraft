import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snap_craft/services/update_installer_macos.dart';
import 'package:snap_craft/services/update_service.dart';

void main() {
  const hashA =
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  const hashB =
      'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB';

  group('parseChecksum', () {
    const sums =
        '$hashA  SnapCraft-macOS.zip\n$hashB *SnapCraft-Windows-x64.zip\n';

    test('finds a text-mode and a binary-mode entry', () {
      expect(UpdateService.parseChecksum(sums, 'SnapCraft-macOS.zip'), hashA);
      expect(
        UpdateService.parseChecksum(sums, 'SnapCraft-Windows-x64.zip'),
        hashB.toLowerCase(),
      );
    });

    test('returns null for a missing file or a malformed hash', () {
      expect(UpdateService.parseChecksum(sums, 'other.zip'), isNull);
      expect(
        UpdateService.parseChecksum(
          'abc123  SnapCraft-macOS.zip',
          'SnapCraft-macOS.zip',
        ),
        isNull,
      );
    });

    test('does not match a file name that only ends the same way', () {
      expect(
        UpdateService.parseChecksum(
          '$hashA  x-SnapCraft-macOS.zip',
          'SnapCraft-macOS.zip',
        ),
        isNull,
      );
    });
  });

  group('parseTeamIdentifier', () {
    test('reads the team id', () {
      expect(
        MacUpdateInstaller.parseTeamIdentifier(
          'Identifier=a.b\nTeamIdentifier=ABCDE12345\n',
        ),
        'ABCDE12345',
      );
    });

    test('treats ad-hoc "not set" and missing as no team', () {
      expect(
        MacUpdateInstaller.parseTeamIdentifier('TeamIdentifier=not set\n'),
        isNull,
      );
      expect(
        MacUpdateInstaller.parseTeamIdentifier('Signature=adhoc\n'),
        isNull,
      );
    });
  });

  group('validateTeamIdentifiers', () {
    test('allows update when both are ad-hoc (no team)', () {
      expect(
        () => MacUpdateInstaller.validateTeamIdentifiers(
          current: null,
          next: null,
        ),
        returnsNormally,
      );
    });

    test('allows update when current is ad-hoc and next is signed', () {
      expect(
        () => MacUpdateInstaller.validateTeamIdentifiers(
          current: null,
          next: 'ABCDE12345',
        ),
        returnsNormally,
      );
    });

    test('allows update when current is signed and next is ad-hoc release', () {
      expect(
        () => MacUpdateInstaller.validateTeamIdentifiers(
          current: 'ABCDE12345',
          next: null,
        ),
        returnsNormally,
      );
    });

    test('allows update when both teams match', () {
      expect(
        () => MacUpdateInstaller.validateTeamIdentifiers(
          current: 'ABCDE12345',
          next: 'ABCDE12345',
        ),
        returnsNormally,
      );
    });

    test('rejects update when teams differ', () {
      expect(
        () => MacUpdateInstaller.validateTeamIdentifiers(
          current: 'ABCDE12345',
          next: 'XYZ9876543',
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('resignMacBundleForTcc', () {
    test('signs frameworks individually without --deep or --options runtime before signing app', () async {
      final temp = await Directory.systemTemp.createTemp('snapcraft_resign_');
      addTearDown(() => temp.delete(recursive: true));

      final appDir = Directory('${temp.path}/snap_craft.app');
      final frameworksDir = Directory('${appDir.path}/Contents/Frameworks');
      final appFramework = Directory(
        '${frameworksDir.path}${Platform.pathSeparator}App.framework',
      );
      final hotkeyFramework = Directory(
        '${frameworksDir.path}${Platform.pathSeparator}HotKey.framework',
      );
      await appFramework.create(recursive: true);
      await hotkeyFramework.create(recursive: true);
      final updateDir = await Directory('${temp.path}/update').create();

      final calls = <(String, List<String>)>[];
      Future<ProcessResult> fakeRunner(String exe, List<String> args) async {
        calls.add((exe, args));
        if (exe == '/usr/bin/security') {
          return ProcessResult(
            0,
            0,
            '  1) ABCDEF1234 "Apple Development: Tester (TEAM12345)"\n',
            '',
          );
        }
        return ProcessResult(0, 0, '', '');
      }

      await MacUpdateInstaller.resignMacBundleForTcc(
        appDir.path,
        updateDir,
        runProcess: fakeRunner,
      );

      expect(calls, hasLength(5));
      expect(calls[0].$1, '/usr/bin/security');

      // Frameworks signed individually first, no --deep or --options runtime
      expect(calls[1].$1, '/usr/bin/codesign');
      expect(calls[1].$2, [
        '--force',
        '--sign',
        'Apple Development: Tester (TEAM12345)',
        appFramework.path,
      ]);
      expect(calls[2].$1, '/usr/bin/codesign');
      expect(calls[2].$2, [
        '--force',
        '--sign',
        'Apple Development: Tester (TEAM12345)',
        hotkeyFramework.path,
      ]);

      // Main app signed afterward without --deep or --options runtime
      expect(calls[3].$1, '/usr/bin/codesign');
      expect(calls[3].$2, [
        '--force',
        '--entitlements',
        '${updateDir.path}/Release.entitlements',
        '--sign',
        'Apple Development: Tester (TEAM12345)',
        appDir.path,
      ]);

      // Strict verification last
      expect(calls[4].$1, '/usr/bin/codesign');
      expect(calls[4].$2, ['--verify', '--deep', '--strict', appDir.path]);
    });

    test('skips codesign when no signing identity is installed', () async {
      final temp = await Directory.systemTemp.createTemp('snapcraft_nocert_');
      addTearDown(() => temp.delete(recursive: true));

      final appDir = await Directory('${temp.path}/snap_craft.app').create();
      final updateDir = await Directory('${temp.path}/update').create();
      final calls = <(String, List<String>)>[];

      await MacUpdateInstaller.resignMacBundleForTcc(
        appDir.path,
        updateDir,
        runProcess: (exe, args) async {
          calls.add((exe, args));
          return ProcessResult(0, 0, '0 valid identities found\n', '');
        },
      );

      expect(calls, hasLength(1));
      expect(calls.single.$1, '/usr/bin/security');
    });
  });

  group('isAllowedDownloadUrl', () {
    test('allows HTTPS GitHub release and CDN hosts', () {
      expect(
        UpdateService.isAllowedDownloadUrl(
          'https://github.com/sungback/SnapCraft/releases/download/v1.0.49/SnapCraft-macOS.zip',
        ),
        isTrue,
      );
      expect(
        UpdateService.isAllowedDownloadUrl(
          'https://objects.githubusercontent.com/github-production-release-asset/1234',
        ),
        isTrue,
      );
      expect(
        UpdateService.isAllowedDownloadUrl(
          'https://release-assets.githubusercontent.com/asset.zip',
        ),
        isTrue,
      );
    });

    test('rejects HTTP, untrusted hosts, userinfo, and control characters', () {
      expect(
        UpdateService.isAllowedDownloadUrl(
          'http://github.com/sungback/SnapCraft/releases/download/v1.0.49/SnapCraft-macOS.zip',
        ),
        isFalse,
      );
      expect(
        UpdateService.isAllowedDownloadUrl('https://evil.example.com/app.zip'),
        isFalse,
      );
      expect(
        UpdateService.isAllowedDownloadUrl(
          'https://evil-githubusercontent.com/app.zip',
        ),
        isFalse,
      );
      expect(
        UpdateService.isAllowedDownloadUrl(
          'https://github.com@evil.example.com/app.zip',
        ),
        isFalse,
      );
      expect(
        UpdateService.isAllowedDownloadUrl('https://github.com/a\nb/app.zip'),
        isFalse,
      );
    });
  });

  group('safeDeleteTempDir', () {
    test('deletes existing directory and ignores missing directory', () async {
      final temp = await Directory.systemTemp.createTemp('snapcraft_del_');
      final file = File('${temp.path}/partial.zip')
        ..writeAsBytesSync([1, 2, 3]);
      expect(await temp.exists(), isTrue);
      expect(await file.exists(), isTrue);

      await UpdateService.safeDeleteTempDir(temp);
      expect(await temp.exists(), isFalse);

      // Calling again on a non-existent directory must not throw.
      await UpdateService.safeDeleteTempDir(temp);
    });
  });
}
