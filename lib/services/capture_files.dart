import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:path_provider/path_provider.dart';

/// Capture originals and exported clipboard files have independent lifetimes.
class CaptureFiles {
  static final RegExp _staleFilePattern = RegExp(
    r'^(snap(_(import|paste|crop))?|clipboard|agent)_\d+\.png$',
  );

  static Future<Directory> ensureCapturesDir() async {
    final temp = await getTemporaryDirectory();
    final dir = Directory('${temp.path}/snap_craft_captures');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static Future<Directory> ensureClipboardDir() async {
    final temp = await getTemporaryDirectory();
    final dir = Directory('${temp.path}/snap_craft_clipboard');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static Future<ui.Image> decodeImage(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      final frame = await codec.getNextFrame();
      return frame.image;
    } finally {
      codec.dispose();
    }
  }

  static Future<void> deleteOriginal(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // A later startup cleanup retries stale files.
    }
  }

  static Future<void> cleanStale({String? clipboardPath}) async {
    final temp = await getTemporaryDirectory();
    final cutoff = DateTime.now().subtract(const Duration(days: 7));
    final clipboardUri = clipboardPath == null
        ? null
        : File(clipboardPath).absolute.uri.normalizePath();
    for (final name in ['snap_craft_captures', 'snap_craft_clipboard']) {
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
