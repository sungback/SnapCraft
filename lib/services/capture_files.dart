import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:path_provider/path_provider.dart';

/// 캡처 원본 임시 파일(`snap_craft_captures`)과 클립보드 내보내기 파일(`snap_craft_clipboard`)의
/// 디렉터리 생성, 이미지 디코딩, 7일 지난 오래된 파일 정리를 담당합니다.
class CaptureFiles {
  static const String capturesDirName = 'snap_craft_captures';
  static const String clipboardDirName = 'snap_craft_clipboard';
  static const String ocrDirName = 'snap_craft_ocr';

  static final RegExp _staleFilePattern = RegExp(
    r'^(snap(_(import|paste|crop|ocr))?|clipboard|agent)_\d+\.png$',
  );

  static Future<Directory> ensureCapturesDir() async {
    final temp = await getTemporaryDirectory();
    final dir = Directory('${temp.path}/$capturesDirName');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static Future<Directory> ensureClipboardDir() async {
    final temp = await getTemporaryDirectory();
    final dir = Directory('${temp.path}/$clipboardDirName');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static Future<Directory> ensureOcrDir() async {
    final temp = await getTemporaryDirectory();
    final dir = Directory('${temp.path}/$ocrDirName');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// 바이트 배열을 Flutter `ui.Image`로 디코딩하고, 코덱 리소스를 즉시 해제합니다.
  static Future<ui.Image> decodeImage(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      final frame = await codec.getNextFrame();
      return frame.image;
    } finally {
      codec.dispose();
    }
  }

  /// 캡처 창이나 히스토리에서 제거된 원본 임시 파일을 삭제합니다.
  static Future<void> deleteOriginal(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // A later startup cleanup retries stale files.
    }
  }

  /// 7일이 지난 임시 PNG 파일을 정리합니다. 현재 클립보드에 걸려 있는 파일(`clipboardPath`)은 보호합니다.
  static Future<void> cleanStale({String? clipboardPath}) async {
    final temp = await getTemporaryDirectory();
    final cutoff = DateTime.now().subtract(const Duration(days: 7));
    final clipboardUri = clipboardPath == null
        ? null
        : File(clipboardPath).absolute.uri.normalizePath();
    for (final name in [capturesDirName, clipboardDirName, ocrDirName]) {
      final dir = Directory('${temp.path}/$name');
      if (!await dir.exists()) continue;
      await for (final entry in dir.list(followLinks: false)) {
        if (entry is! File ||
            entry.absolute.uri.normalizePath() == clipboardUri) {
          continue;
        }
        final base = entry.uri.pathSegments.last;
        if (!_staleFilePattern.hasMatch(base)) continue;
        try {
          if ((await entry.stat()).modified.isBefore(cutoff)) {
            await entry.delete();
          }
        } on FileSystemException {
          // Best effort: another process or the OS may have removed it.
        }
      }
    }
  }
}
