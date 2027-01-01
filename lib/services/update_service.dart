import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'update_installer_macos.dart';
import 'update_installer_windows.dart';
import 'update_release_parser.dart';

export 'update_release_parser.dart' show ReleaseInfo;

/// GitHub Releases를 조회해 새 버전을 확인하고, 체크섬 검증 후 플랫폼별 자동 업데이트 설치를 진행합니다.
class UpdateService {
  UpdateService._();
  static final UpdateService instance = UpdateService._();

  static const String githubOwner = 'sungback';
  static const String githubRepo = 'SnapCraft';
  static const String defaultVersion = '1.0.0';
  static const String checksumAssetName = UpdateReleaseParser.checksumAssetName;

  bool _isInstalling = false;
  String? _cachedCurrentVersion;
  bool _versionDetected = true;
  ReleaseInfo? _latestReleaseInfo;
  ReleaseInfo? get latestReleaseInfo => _latestReleaseInfo;

  /// 현재 실행 중인 앱의 버전(예: 1.0.0)을 반환합니다.
  Future<String> getCurrentVersion() async {
    if (_cachedCurrentVersion != null) return _cachedCurrentVersion!;

    const envVersion = String.fromEnvironment('APP_VERSION');
    if (envVersion.isNotEmpty) {
      _cachedCurrentVersion = UpdateReleaseParser.normalizeVersion(envVersion);
      return _cachedCurrentVersion!;
    }

    // macOS 번들 내부 Info.plist에서 CFBundleShortVersionString 확인
    if (Platform.isMacOS) {
      try {
        final exeFile = File(Platform.resolvedExecutable);
        // .../snap_craft.app/Contents/MacOS/snap_craft -> .../snap_craft.app/Contents/Info.plist
        final contentsDir = exeFile.parent.parent;
        final plistFile = File('${contentsDir.path}/Info.plist');
        if (await plistFile.exists()) {
          final content = await plistFile.readAsString();
          final match = RegExp(
            r'<key>CFBundleShortVersionString</key>\s*<string>([^<]+)</string>',
          ).firstMatch(content);
          if (match != null && match.group(1) != null) {
            final plistVer = UpdateReleaseParser.normalizeVersion(
              match.group(1)!,
            );
            if (plistVer.isNotEmpty && !plistVer.contains(r'$')) {
              _cachedCurrentVersion = plistVer;
              return _cachedCurrentVersion!;
            }
          }
        }
      } catch (_) {}
    }

    // 개발 환경에서 로컬 pubspec.yaml 확인
    try {
      final pubspecFile = File('pubspec.yaml');
      if (await pubspecFile.exists()) {
        final content = await pubspecFile.readAsString();
        final match = RegExp(
          r'^version:\s*([^\s+#]+)',
          multiLine: true,
        ).firstMatch(content);
        if (match != null && match.group(1) != null) {
          _cachedCurrentVersion = UpdateReleaseParser.normalizeVersion(
            match.group(1)!,
          );
          return _cachedCurrentVersion!;
        }
      }
    } catch (_) {}

    // 버전을 알 수 없으면 모든 릴리즈가 새 버전으로 보이므로 업데이트 판단을 막는다.
    _versionDetected = false;
    _cachedCurrentVersion = defaultVersion;
    return _cachedCurrentVersion!;
  }

  /// GitHub Releases API를 조회하여 최신 버전 여부와 다운로드 에셋 정보를 확인합니다.
  Future<ReleaseInfo?> checkForUpdate() async {
    final currentVer = await getCurrentVersion();
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);

    try {
      final uri = Uri.parse(
        'https://api.github.com/repos/$githubOwner/$githubRepo/releases/latest',
      );
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 15));
      request.headers.set(HttpHeaders.userAgentHeader, 'SnapCraft-Updater');
      request.headers.set(
        HttpHeaders.acceptHeader,
        'application/vnd.github+json',
      );

      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      if (response.statusCode == 404) {
        await response.drain<void>();
        // 아직 게시된 GitHub Release가 없는 경우
        final info = ReleaseInfo(
          currentVersion: currentVer,
          latestVersion: currentVer,
          tagName: 'v$currentVer',
          releaseTitle: 'SnapCraft v$currentVer',
          releaseNotes: '현재 최신 버전을 사용 중입니다.',
          htmlUrl: 'https://github.com/$githubOwner/$githubRepo/releases',
          downloadUrl: null,
          assetName: null,
          assetSize: 0,
          hasUpdate: false,
        );
        _latestReleaseInfo = info;
        return info;
      }

      if (response.statusCode != 200) {
        await response.drain<void>();
        return null;
      }

      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 30));
      final json = jsonDecode(body) as Map<String, dynamic>;
      final info = UpdateReleaseParser.parseReleaseJson(
        json,
        currentVersion: currentVer,
        versionDetected: _versionDetected,
        isMacOS: Platform.isMacOS,
        isWindows: Platform.isWindows,
        defaultReleasesUrl:
            'https://github.com/$githubOwner/$githubRepo/releases',
      );
      _latestReleaseInfo = info;
      return info;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// 앱 시작 시 이전 업데이트 과정에서 남아 있는 임시 설치 폴더(`install_*`)를 정리합니다.
  Future<void> cleanStaleUpdateFiles({
    @visibleForTesting Directory? tempDirOverride,
  }) async {
    if (_isInstalling) return;
    try {
      final tempDir = tempDirOverride ?? await getTemporaryDirectory();
      final updateRoot = Directory('${tempDir.path}/snap_craft_update');
      if (!await updateRoot.exists()) return;

      await for (final entity in updateRoot.list(followLinks: false)) {
        if (entity is! Directory) continue;
        final name = entity.uri.pathSegments
            .where((part) => part.isNotEmpty)
            .last;
        if (!name.startsWith('install_')) continue;
        try {
          await entity.delete(recursive: true);
        } catch (_) {
          // Ignore locked files from an installer still exiting.
        }
      }
    } catch (_) {
      // Never let update temp cleanup affect startup.
    }
  }

  /// 최신 릴리즈 에셋을 다운로드하고 자동으로 기존 앱을 교체한 뒤 재시작합니다.
  /// 릴리즈 패키지를 내려받고 SHA256 무결성을 검증한 뒤, OS별 설치기에 교체를 위임합니다.
  Future<void> downloadAndInstallUpdate(
    ReleaseInfo release, {
    required void Function(double progress, String status) onProgress,
    Future<void> Function()? onBeforeExit,
  }) async {
    if (_isInstalling) throw StateError('업데이트가 이미 진행 중입니다.');
    _isInstalling = true;
    try {
      await _downloadAndInstallUpdate(
        release,
        onProgress: onProgress,
        onBeforeExit: onBeforeExit,
      );
    } finally {
      _isInstalling = false;
    }
  }

  Future<void> _downloadAndInstallUpdate(
    ReleaseInfo release, {
    required void Function(double progress, String status) onProgress,
    Future<void> Function()? onBeforeExit,
  }) async {
    final downloadUrl = release.downloadUrl;
    final assetName = release.assetName;
    if (downloadUrl == null || assetName == null) {
      await _openReleasePage(release);
      return;
    }

    onProgress(0.02, '업데이트 파일 다운로드 준비 중...');
    final tempDir = await getTemporaryDirectory();
    if (assetName.contains('/') ||
        assetName.contains('\\') ||
        assetName == '.' ||
        assetName == '..') {
      throw const FormatException('잘못된 업데이트 파일 이름');
    }
    final updateRoot = Directory('${tempDir.path}/snap_craft_update');
    await updateRoot.create(recursive: true);
    final updateDir = await updateRoot.createTemp('install_');

    try {
      final archivePath = '${updateDir.path}/$assetName';
      await _downloadFile(
        downloadUrl,
        archivePath,
        expectedBytes: release.assetSize,
        onProgress: (p) {
          final percent = (p * 100).toStringAsFixed(0);
          onProgress(0.05 + p * 0.75, '업데이트 패키지 다운로드 중... ($percent%)');
        },
      );

      if (Platform.isMacOS || Platform.isWindows) {
        onProgress(0.82, '다운로드한 파일의 무결성(SHA256) 확인 중...');
        await _verifyChecksum(release, archivePath, assetName);
      }

      if (Platform.isMacOS) {
        await const MacUpdateInstaller().install(
          archivePath: archivePath,
          updateDir: updateDir,
          onProgress: onProgress,
          onBeforeExit: onBeforeExit,
        );
      } else if (Platform.isWindows) {
        await const WindowsUpdateInstaller().install(
          archivePath: archivePath,
          updateDir: updateDir,
          onProgress: onProgress,
          onBeforeExit: onBeforeExit,
        );
      } else {
        await _openReleasePage(release);
      }
    } catch (_) {
      await safeDeleteTempDir(updateDir);
      rethrow;
    }
  }

  /// 실패한 업데이트의 임시 폴더(`install_*`)를 안전하게 즉시 정리합니다.
  @visibleForTesting
  static Future<void> safeDeleteTempDir(Directory dir) async {
    try {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (_) {
      // Preserve the original update error even if temp cleanup fails.
    }
  }

  static const Set<String> _allowedDownloadHosts = {
    'github.com',
    'api.github.com',
    'githubusercontent.com',
  };

  /// 업데이트 다운로드 및 체크섬 URL이 안전한 HTTPS GitHub 호스트인지 검증합니다.
  @visibleForTesting
  static bool isAllowedDownloadUrl(String url) {
    if (url.isEmpty ||
        url.contains('\r') ||
        url.contains('\n') ||
        url.contains('\x00')) {
      return false;
    }
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return false;
    }
    final host = uri.host.toLowerCase();
    return _allowedDownloadHosts.contains(host) ||
        host.endsWith('.githubusercontent.com');
  }

  Future<HttpClientResponse> _getWithValidatedRedirects(
    HttpClient client,
    String initialUrl, {
    required Duration responseTimeout,
    required String errorLabel,
    int maxRedirects = 5,
  }) async {
    var currentUrl = initialUrl;
    for (var hops = 0; hops <= maxRedirects; hops++) {
      if (!isAllowedDownloadUrl(currentUrl)) {
        throw FormatException('허용되지 않은 업데이트 URL입니다: $currentUrl');
      }
      final currentUri = Uri.parse(currentUrl);
      final request = await client
          .getUrl(currentUri)
          .timeout(const Duration(seconds: 20));
      request.followRedirects = false;
      request.headers.set(HttpHeaders.userAgentHeader, 'SnapCraft-Updater');
      final response = await request.close().timeout(responseTimeout);

      final isRedirect =
          response.statusCode == HttpStatus.movedPermanently ||
          response.statusCode == HttpStatus.found ||
          response.statusCode == HttpStatus.seeOther ||
          response.statusCode == HttpStatus.temporaryRedirect ||
          response.statusCode == HttpStatus.permanentRedirect;
      if (!isRedirect) {
        if (response.statusCode != HttpStatus.ok) {
          await response.drain<void>();
          throw HttpException('$errorLabel (HTTP ${response.statusCode})');
        }
        return response;
      }

      final location = response.headers.value(HttpHeaders.locationHeader);
      await response.drain<void>();
      if (location == null || location.isEmpty) {
        throw HttpException('$errorLabel (리다이렉트 위치 누락)');
      }
      if (hops == maxRedirects) {
        throw HttpException('$errorLabel (리다이렉트 횟수 초과)');
      }
      currentUrl = currentUri.resolve(location).toString();
    }
    throw HttpException('$errorLabel (리다이렉트 횟수 초과)');
  }

  Future<void> _openReleasePage(ReleaseInfo release) async {
    if (!await openUrl(release.htmlUrl)) {
      throw StateError('브라우저를 열지 못했습니다. 직접 접속하세요: ${release.htmlUrl}');
    }
  }

  /// 스트리밍 다운로드 후 0바이트·헤더 크기 불일치·에셋 크기 불일치를 검사해 불완전한 파일을 차단합니다.
  Future<void> _downloadFile(
    String url,
    String savePath, {
    required int expectedBytes,
    required void Function(double progress) onProgress,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final response = await _getWithValidatedRedirects(
        client,
        url,
        responseTimeout: const Duration(seconds: 60),
        errorLabel: '다운로드 실패',
      );

      final total = response.contentLength > 0
          ? response.contentLength
          : expectedBytes;
      final file = File(savePath);
      final sink = file.openWrite();
      int received = 0;

      try {
        await for (final chunk in response.timeout(
          const Duration(seconds: 30),
        )) {
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) onProgress((received / total).clamp(0.0, 1.0));
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (received == 0 ||
          (total > 0 && received != total) ||
          (expectedBytes > 0 && received != expectedBytes)) {
        await file.delete();
        throw const FormatException('업데이트 다운로드가 완전하지 않습니다.');
      }
    } finally {
      client.close(force: true);
    }
  }

  /// 릴리즈의 SHA256SUMS.txt와 내려받은 파일의 해시를 비교한다. 체크섬이 없으면 설치하지 않는다.
  Future<void> _verifyChecksum(
    ReleaseInfo release,
    String archivePath,
    String assetName,
  ) async {
    final checksumUrl = release.checksumUrl;
    if (checksumUrl == null) {
      await File(archivePath).delete();
      throw const FormatException('릴리즈에 $checksumAssetName가 없어 자동 설치를 중단했습니다.');
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    final String sums;
    try {
      final response = await _getWithValidatedRedirects(
        client,
        checksumUrl,
        responseTimeout: const Duration(seconds: 30),
        errorLabel: '체크섬 다운로드 실패',
      );
      sums = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 30));
    } finally {
      client.close(force: true);
    }

    final expected = parseChecksum(sums, assetName);
    if (expected == null) {
      await File(archivePath).delete();
      throw FormatException('$checksumAssetName에 $assetName 항목이 없습니다.');
    }
    final actual = await _sha256Of(archivePath);
    if (actual != expected) {
      await File(archivePath).delete();
      throw const FormatException('업데이트 파일의 SHA256이 일치하지 않아 설치를 중단했습니다.');
    }
  }

  Future<String> _sha256Of(String path) async {
    final ProcessResult result;
    if (Platform.isWindows) {
      result = await Process.run(
        'powershell',
        [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          r'(Get-FileHash -Algorithm SHA256 -LiteralPath $env:SNAPCRAFT_HASH_PATH).Hash',
        ],
        environment: {'SNAPCRAFT_HASH_PATH': path},
      );
    } else {
      result = await Process.run('/usr/bin/shasum', ['-a', '256', path]);
    }
    if (result.exitCode != 0) {
      throw Exception('SHA256 계산 실패: ${result.stderr}');
    }
    return result.stdout
        .toString()
        .trim()
        .split(RegExp(r'\s+'))
        .first
        .toLowerCase();
  }

  /// `sha256sum` 형식("<해시>  <파일명>")에서 파일의 해시를 소문자로 반환한다. 없으면 null.
  static String? parseChecksum(String sums, String assetName) =>
      UpdateReleaseParser.parseChecksum(sums, assetName);

  @visibleForTesting
  static bool isAllowedExternalUrl(String url) {
    if (url.isEmpty ||
        url.contains('\r') ||
        url.contains('\n') ||
        url.contains('\x00')) {
      return false;
    }
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return false;
    final scheme = uri.scheme.toLowerCase();
    return scheme == 'https' || scheme == 'http';
  }

  /// 브라우저로 지정된 URL을 엽니다. 열지 못하면 false를 반환합니다.
  Future<bool> openUrl(String url) async {
    if (!isAllowedExternalUrl(url)) return false;
    try {
      final ProcessResult result;
      if (Platform.isMacOS) {
        result = await Process.run('open', [url]);
      } else if (Platform.isWindows) {
        result = await Process.run('rundll32.exe', [
          'url.dll,FileProtocolHandler',
          url,
        ]);
      } else if (Platform.isLinux) {
        result = await Process.run('xdg-open', [url]);
      } else {
        return false;
      }
      return result.exitCode == 0;
    } on ProcessException {
      return false;
    }
  }
}
