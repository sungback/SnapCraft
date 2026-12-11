import 'dart:convert';

/// GitHub Releases API 응답에 담긴 버전·변경사항·플랫폼별 다운로드 에셋 정보 모델
class ReleaseInfo {
  final String currentVersion;
  final String latestVersion;
  final String tagName;
  final String releaseTitle;
  final String releaseNotes;
  final String htmlUrl;
  final String? downloadUrl;
  final String? assetName;
  final int assetSize;
  final bool hasUpdate;

  /// 릴리즈의 SHA256SUMS.txt 에셋 URL. 없으면 자동 설치를 거부한다.
  final String? checksumUrl;

  const ReleaseInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.tagName,
    required this.releaseTitle,
    required this.releaseNotes,
    required this.htmlUrl,
    required this.downloadUrl,
    required this.assetName,
    required this.assetSize,
    required this.hasUpdate,
    this.checksumUrl,
  });
}

/// GitHub Releases 응답 파싱, 플랫폼 에셋 선택, 버전 비교, 체크섬 파싱 등 순수 로직을 담당합니다.
class UpdateReleaseParser {
  UpdateReleaseParser._();

  static const String checksumAssetName = 'SHA256SUMS.txt';

  static String normalizeVersion(String raw) {
    var cleaned = raw.trim();
    if (cleaned.startsWith('v') || cleaned.startsWith('V')) {
      cleaned = cleaned.substring(1);
    }
    final plusIndex = cleaned.indexOf('+');
    if (plusIndex != -1) {
      cleaned = cleaned.substring(0, plusIndex);
    }
    return cleaned.trim();
  }

  static List<int> _parseVersionParts(String version) {
    final normalized = normalizeVersion(version).split('-').first;
    return normalized
        .split('.')
        .map((part) => int.tryParse(part.trim()) ?? 0)
        .toList();
  }

  static String _extractPreRelease(String version) {
    final normalized = normalizeVersion(version);
    final dashIndex = normalized.indexOf('-');
    if (dashIndex == -1 || dashIndex == normalized.length - 1) return '';
    return normalized.substring(dashIndex + 1);
  }

  /// 두 시맨틱 버전 문자열(예: 1.0.0 vs 1.0.1)을 비교하여 latest가 더 최신이면 true를 반환합니다.
  static bool isNewerVersion(String current, String latest) {
    final currParts = _parseVersionParts(current);
    final latestParts = _parseVersionParts(latest);
    final length = currParts.length > latestParts.length
        ? currParts.length
        : latestParts.length;

    for (int i = 0; i < length; i++) {
      final c = i < currParts.length ? currParts[i] : 0;
      final l = i < latestParts.length ? latestParts[i] : 0;
      if (l > c) return true;
      if (l < c) return false;
    }

    final currPre = _extractPreRelease(current);
    final latestPre = _extractPreRelease(latest);
    if (currPre.isEmpty && latestPre.isEmpty) return false;
    if (currPre.isNotEmpty && latestPre.isEmpty) return true;
    if (currPre.isEmpty && latestPre.isNotEmpty) return false;

    final currIds = currPre.split('.');
    final latestIds = latestPre.split('.');
    final preLen = currIds.length > latestIds.length
        ? currIds.length
        : latestIds.length;
    for (int i = 0; i < preLen; i++) {
      if (i >= currIds.length) return true;
      if (i >= latestIds.length) return false;
      final cStr = currIds[i];
      final lStr = latestIds[i];
      final cNum = int.tryParse(cStr);
      final lNum = int.tryParse(lStr);
      if (cNum != null && lNum != null) {
        if (lNum != cNum) return lNum > cNum;
      } else if (cNum != null || lNum != null) {
        // SemVer: numeric identifiers have lower precedence than non-numeric.
        return lNum == null;
      } else {
        final cmp = lStr.compareTo(cStr);
        if (cmp != 0) return cmp > 0;
      }
    }
    return false;
  }

  /// `sha256sum` 형식("<해시>  <파일명>")에서 파일의 해시를 소문자로 반환한다. 없으면 null.
  static String? parseChecksum(String sums, String assetName) {
    for (final line in const LineSplitter().convert(sums)) {
      final match = RegExp(
        r'^([0-9a-fA-F]{64})\s+\*?(.+?)\s*$',
      ).firstMatch(line);
      if (match != null && match.group(2) == assetName) {
        return match.group(1)!.toLowerCase();
      }
    }
    return null;
  }

  /// GitHub Releases JSON에서 현재 OS(`isMacOS`/`isWindows`)에 맞는 설치 에셋과 체크섬 URL을 추출합니다.
  static ReleaseInfo parseReleaseJson(
    Map<String, dynamic> json, {
    required String currentVersion,
    required bool versionDetected,
    required bool isMacOS,
    required bool isWindows,
    required String defaultReleasesUrl,
  }) {
    final tagName = (json['tag_name'] as String?) ?? 'v$currentVersion';
    final latestVer = normalizeVersion(tagName);
    final releaseTitle = (json['name'] as String?)?.trim().isNotEmpty == true
        ? (json['name'] as String)
        : tagName;
    final releaseNotes = (json['body'] as String?)?.trim().isNotEmpty == true
        ? (json['body'] as String)
        : '새로운 버전이 출시되었습니다.';
    final htmlUrl = (json['html_url'] as String?) ?? defaultReleasesUrl;

    String? downloadUrl;
    String? assetName;
    int assetSize = 0;

    final assets = (json['assets'] as List<dynamic>?) ?? const [];
    if (isMacOS) {
      // 자동 교체 설치를 위해 .zip 에셋을 우선 선택하고, 없으면 .dmg 선택
      Map<String, dynamic>? selectedAsset;
      for (final raw in assets) {
        final asset = raw as Map<String, dynamic>;
        final name = (asset['name'] as String? ?? '').toLowerCase();
        if (name.contains('macos') && name.endsWith('.zip')) {
          selectedAsset = asset;
          break;
        }
      }
      if (selectedAsset == null) {
        for (final raw in assets) {
          final asset = raw as Map<String, dynamic>;
          final name = (asset['name'] as String? ?? '').toLowerCase();
          if (name.contains('macos') && name.endsWith('.dmg')) {
            selectedAsset = asset;
            break;
          }
        }
      }
      if (selectedAsset != null) {
        downloadUrl = selectedAsset['browser_download_url'] as String?;
        assetName = selectedAsset['name'] as String?;
        assetSize = (selectedAsset['size'] as int?) ?? 0;
      }
    } else if (isWindows) {
      for (final raw in assets) {
        final asset = raw as Map<String, dynamic>;
        final name = (asset['name'] as String? ?? '').toLowerCase();
        if (name.contains('windows') && name.endsWith('.zip')) {
          downloadUrl = asset['browser_download_url'] as String?;
          assetName = asset['name'] as String?;
          assetSize = (asset['size'] as int?) ?? 0;
          break;
        }
      }
    }

    String? checksumUrl;
    for (final raw in assets) {
      final asset = raw as Map<String, dynamic>;
      if ((asset['name'] as String?) == checksumAssetName) {
        checksumUrl = asset['browser_download_url'] as String?;
        break;
      }
    }

    final hasUpdate =
        versionDetected && isNewerVersion(currentVersion, latestVer);
    return ReleaseInfo(
      checksumUrl: checksumUrl,
      currentVersion: currentVersion,
      latestVersion: latestVer,
      tagName: tagName,
      releaseTitle: releaseTitle,
      releaseNotes: releaseNotes,
      htmlUrl: htmlUrl,
      downloadUrl: downloadUrl,
      assetName: assetName,
      assetSize: assetSize,
      hasUpdate: hasUpdate,
    );
  }
}
