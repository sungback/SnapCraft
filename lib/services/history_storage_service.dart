import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:screen_capturer/screen_capturer.dart';

import '../models/annotation.dart';
import '../models/capture_item.dart';

/// 캡처 히스토리(원본 PNG, 경량 썸네일, 마크업 메타데이터 `index.json`)를
/// 앱 지원 디렉터리(`Application Support/history`)에 영속화하고 복원하는 서비스
class HistoryStorageService {
  HistoryStorageService({Future<Directory> Function()? directoryProvider})
    : _directoryProvider = directoryProvider ?? _defaultHistoryDirectory;

  static final HistoryStorageService instance = HistoryStorageService();

  static const int schemaVersion = 1;
  static const int thumbnailMaxDimension = 360;

  final Future<Directory> Function() _directoryProvider;

  Future<void> _writeQueue = Future<void>.value();
  final Set<Future<void>> _pendingAssetWrites = <Future<void>>{};
  final Map<String, Future<void>> _itemWriteChains = <String, Future<void>>{};
  ({List<Map<String, dynamic>> items, String? selectedId})? _pendingIndex;
  Future<void>? _scheduledIndexFlush;

  static Future<Directory> _defaultHistoryDirectory() async {
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}${Platform.pathSeparator}history');
  }

  static String _safeId(String id) {
    final sanitized = id.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');
    return sanitized.isEmpty ? 'item' : sanitized;
  }

  static bool _isSafeFileName(String name) {
    if (name.isEmpty || name == '.' || name == '..') return false;
    if (name.contains('/') || name.contains('\\') || name.contains('\x00')) {
      return false;
    }
    return true;
  }

  Future<({Directory root, Directory images, Directory thumbs, File indexFile})>
  _ensureLayout() async {
    final root = await _directoryProvider();
    final sep = Platform.pathSeparator;
    final images = Directory('${root.path}${sep}images');
    final thumbs = Directory('${root.path}${sep}thumbs');
    if (!await root.exists()) await root.create(recursive: true);
    if (!await images.exists()) await images.create(recursive: true);
    if (!await thumbs.exists()) await thumbs.create(recursive: true);
    final indexFile = File('${root.path}${sep}index.json');
    return (root: root, images: images, thumbs: thumbs, indexFile: indexFile);
  }

  /// 원본 PNG 바이트에서 최대 변 [thumbnailMaxDimension]px 이하의 경량 썸네일 `ui.Image`를 디코딩합니다.
  static Future<ui.Image> decodeThumbnailFromBytes(
    Uint8List bytes, {
    int? sourceWidth,
    int? sourceHeight,
  }) async {
    int? targetWidth;
    int? targetHeight;
    if (sourceWidth != null &&
        sourceHeight != null &&
        sourceWidth > 0 &&
        sourceHeight > 0) {
      final maxSide = math.max(sourceWidth, sourceHeight);
      if (maxSide > thumbnailMaxDimension) {
        final scale = thumbnailMaxDimension / maxSide;
        targetWidth = math.max(1, (sourceWidth * scale).round());
        targetHeight = math.max(1, (sourceHeight * scale).round());
      }
    }

    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: targetWidth,
      targetHeight: targetHeight,
    );
    try {
      final frame = await codec.getNextFrame();
      final decoded = frame.image;
      // sourceWidth/sourceHeight를 몰랐던 경우에도 썸네일이 너무 크면 한 번 더 축소 디코딩
      if (targetWidth == null &&
          math.max(decoded.width, decoded.height) > thumbnailMaxDimension) {
        final w = decoded.width;
        final h = decoded.height;
        decoded.dispose();
        return await decodeThumbnailFromBytes(
          bytes,
          sourceWidth: w,
          sourceHeight: h,
        );
      }
      return decoded;
    } finally {
      codec.dispose();
    }
  }

  static Future<Uint8List?> _encodePng(ui.Image image) async {
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    return byteData?.buffer.asUint8List();
  }

  Future<void> _writeBytesAtomic(File target, Uint8List bytes) async {
    final tmpFile = File('${target.path}.tmp');
    await tmpFile.writeAsBytes(bytes, flush: true);
    try {
      await tmpFile.rename(target.path);
    } on FileSystemException {
      if (await target.exists()) {
        await target.delete();
      }
      await tmpFile.rename(target.path);
    }
  }

  /// 단일 캡처 항목의 원본(또는 보안 가림/블러 병합) PNG 및 썸네일 PNG를 영구 저장소에 직렬화·원자적으로 기록합니다.
  Future<void> persistItemAssets(
    CaptureItem item, {
    Uint8List? imageBytesOverride,
    bool forceOverwrite = false,
  }) {
    final previous = _itemWriteChains[item.id] ?? Future<void>.value();
    late final Future<void> task;
    task = previous
        .catchError((Object _) {})
        .then(
          (_) => _persistItemAssetsImpl(
            item,
            imageBytesOverride: imageBytesOverride,
            forceOverwrite: forceOverwrite,
          ),
        )
        .whenComplete(() {
          _pendingAssetWrites.remove(task);
          if (identical(_itemWriteChains[item.id], task)) {
            _itemWriteChains.remove(item.id);
          }
        });
    _itemWriteChains[item.id] = task;
    _pendingAssetWrites.add(task);
    return task;
  }

  Future<void> _persistItemAssetsImpl(
    CaptureItem item, {
    Uint8List? imageBytesOverride,
    bool forceOverwrite = false,
  }) async {
    if (item.isDisposed) return;
    try {
      final layout = await _ensureLayout();
      final sep = Platform.pathSeparator;
      final baseName = '${_safeId(item.id)}.png';
      final imageFile = File('${layout.images.path}$sep$baseName');
      final thumbFile = File('${layout.thumbs.path}$sep$baseName');

      Uint8List? sourceBytes = imageBytesOverride;
      if (sourceBytes == null && item.hasOriginalBytesInMemory) {
        sourceBytes = item.originalBytes;
      }

      if (forceOverwrite || !await imageFile.exists()) {
        if (sourceBytes == null) {
          final src = File(item.effectiveFilePath);
          if (await src.exists()) {
            sourceBytes = await src.readAsBytes();
          }
        }
        if (sourceBytes == null || sourceBytes.isEmpty) {
          throw StateError('히스토리 이미지 원본이 없습니다: ${item.id}');
        }
        await _writeBytesAtomic(imageFile, sourceBytes);
      }

      item.persistedPath = imageFile.path;

      if (forceOverwrite || !await thumbFile.exists()) {
        sourceBytes ??= await imageFile.readAsBytes();
        if (sourceBytes.isNotEmpty) {
          final thumbImage = await decodeThumbnailFromBytes(
            sourceBytes,
            sourceWidth: item.width > 0 ? item.width : null,
            sourceHeight: item.height > 0 ? item.height : null,
          );
          try {
            final thumbBytes = await _encodePng(thumbImage);
            if (thumbBytes != null && thumbBytes.isNotEmpty) {
              await _writeBytesAtomic(thumbFile, thumbBytes);
            }
          } catch (_) {
            thumbImage.dispose();
            rethrow;
          }
          if (!item.isDisposed &&
              (forceOverwrite ||
                  item.thumbnailImage == null ||
                  identical(item.thumbnailImage, item.decodedImageOrNull))) {
            item.attachThumbnailImage(thumbImage);
          } else {
            thumbImage.dispose();
          }
        }
      } else if (!item.isDisposed &&
          (item.thumbnailImage == null ||
              identical(item.thumbnailImage, item.decodedImageOrNull))) {
        final thumbBytes = await thumbFile.readAsBytes();
        if (thumbBytes.isNotEmpty) {
          final thumbImage = await decodeThumbnailFromBytes(thumbBytes);
          item.attachThumbnailImage(thumbImage);
        }
      }

      if (await thumbFile.exists()) {
        item.thumbnailPath = thumbFile.path;
      }
    } catch (e) {
      debugPrint('히스토리 에셋 저장 실패(${item.id}): $e');
      rethrow;
    }
  }

  /// 현재 히스토리 목록과 선택 항목 메타데이터를 `index.json`에 원자적으로 저장합니다.
  /// 짧은 간격의 연속 호출은 최신 스냅샷 하나로 병합(coalesce)하여 직렬화합니다.
  Future<void> saveIndex({
    required List<CaptureItem> items,
    required String? selectedId,
  }) {
    final serializedItems = items
        .map(
          (item) => <String, dynamic>{
            'id': item.id,
            'imageFile': '${_safeId(item.id)}.png',
            'thumbFile': '${_safeId(item.id)}.png',
            'width': item.width,
            'height': item.height,
            'capturedAt': item.capturedAt.toIso8601String(),
            'mode': item.mode.name,
            'annotations': item.annotations
                .where(
                  (a) =>
                      a.tool != AnnotationTool.redaction &&
                      a.tool != AnnotationTool.blur,
                )
                .map((a) => a.toJson())
                .toList(growable: false),
          },
        )
        .toList(growable: false);

    _pendingIndex = (items: serializedItems, selectedId: selectedId);
    _scheduledIndexFlush ??= _enqueueIndexWrite();
    return _scheduledIndexFlush!;
  }

  Future<void> _enqueueIndexWrite() {
    final next = _writeQueue.then((_) async {
      while (_pendingIndex != null) {
        final snapshot = _pendingIndex!;
        _pendingIndex = null;
        await _writeIndexFile(snapshot);
      }
    });
    _writeQueue = next.catchError((Object e) {
      debugPrint('히스토리 인덱스 저장 실패: $e');
    });
    return next.whenComplete(() {
      _scheduledIndexFlush = null;
    });
  }

  Future<void> _writeIndexFile(
    ({List<Map<String, dynamic>> items, String? selectedId}) snapshot,
  ) async {
    final layout = await _ensureLayout();
    final payload = jsonEncode(<String, dynamic>{
      'version': schemaVersion,
      'selectedId': snapshot.selectedId,
      'items': snapshot.items,
    });
    final tmpFile = File('${layout.indexFile.path}.tmp');
    await tmpFile.writeAsString(payload, flush: true);
    try {
      await tmpFile.rename(layout.indexFile.path);
    } on FileSystemException {
      if (await layout.indexFile.exists()) {
        await layout.indexFile.delete();
      }
      await tmpFile.rename(layout.indexFile.path);
    }
  }

  /// 대기 중인 모든 에셋/인덱스 디스크 쓰기가 완료될 때까지 기다립니다.
  Future<void> flush() async {
    while (_pendingAssetWrites.isNotEmpty) {
      await Future.wait(_pendingAssetWrites.toList(growable: false));
    }
    if (_scheduledIndexFlush != null) {
      await _scheduledIndexFlush;
    }
    await _writeQueue;
  }

  /// 디스크에서 히스토리 메타데이터와 경량 썸네일만 복원합니다.
  /// 풀해상도 `ui.Image`는 디코딩하지 않으며, 손상된 JSON이나 누락된 파일은 건너뜁니다.
  Future<({List<CaptureItem> items, String? selectedId})> loadHistory() async {
    try {
      final layout = await _ensureLayout();
      if (!await layout.indexFile.exists()) {
        return (items: <CaptureItem>[], selectedId: null);
      }

      final rawText = await layout.indexFile.readAsString();
      if (rawText.trim().isEmpty) {
        return (items: <CaptureItem>[], selectedId: null);
      }

      final decoded = jsonDecode(rawText);
      if (decoded is! Map<String, dynamic>) {
        return (items: <CaptureItem>[], selectedId: null);
      }

      final rawItems = decoded['items'];
      if (rawItems is! List) {
        return (items: <CaptureItem>[], selectedId: null);
      }
      final selectedId = decoded['selectedId'] as String?;
      final sep = Platform.pathSeparator;
      final restored = <CaptureItem>[];

      for (final entry in rawItems) {
        if (entry is! Map) continue;
        final map = Map<String, dynamic>.from(entry);
        final id = map['id'];
        final imageFileName = map['imageFile'];
        if (id is! String ||
            id.isEmpty ||
            imageFileName is! String ||
            !_isSafeFileName(imageFileName)) {
          continue;
        }

        final imageFile = File('${layout.images.path}$sep$imageFileName');
        if (!await imageFile.exists()) continue;

        final rawThumb = map['thumbFile'];
        final thumbFileName = rawThumb is String && _isSafeFileName(rawThumb)
            ? rawThumb
            : imageFileName;
        final thumbFile = File('${layout.thumbs.path}$sep$thumbFileName');

        final rawWidth = (map['width'] as num?)?.toInt() ?? 0;
        final rawHeight = (map['height'] as num?)?.toInt() ?? 0;
        final capturedAt =
            DateTime.tryParse(map['capturedAt'] as String? ?? '') ??
            (await imageFile.stat()).modified;
        final mode =
            CaptureMode.values.asNameMap()[map['mode']] ?? CaptureMode.region;

        final annotations = <AnnotationItem>[];
        final rawAnnotations = map['annotations'];
        if (rawAnnotations is List) {
          for (final rawAnn in rawAnnotations) {
            if (rawAnn is Map) {
              final parsed = AnnotationItem.fromJson(
                Map<String, dynamic>.from(rawAnn),
              );
              if (parsed != null) annotations.add(parsed);
            }
          }
        }

        ui.Image? thumbImage;
        try {
          if (await thumbFile.exists()) {
            final thumbBytes = await thumbFile.readAsBytes();
            if (thumbBytes.isNotEmpty) {
              thumbImage = await decodeThumbnailFromBytes(thumbBytes);
            }
          } else {
            final fullBytes = await imageFile.readAsBytes();
            if (fullBytes.isNotEmpty) {
              thumbImage = await decodeThumbnailFromBytes(
                fullBytes,
                sourceWidth: rawWidth > 0 ? rawWidth : null,
                sourceHeight: rawHeight > 0 ? rawHeight : null,
              );
              final encodedThumb = await _encodePng(thumbImage);
              if (encodedThumb != null && encodedThumb.isNotEmpty) {
                await thumbFile.writeAsBytes(encodedThumb, flush: true);
              }
            }
          }
        } catch (e) {
          debugPrint('썸네일 로드 실패($id): $e');
          thumbImage?.dispose();
          thumbImage = null;
        }

        restored.add(
          CaptureItem(
            id: id,
            filePath: imageFile.path,
            persistedPath: imageFile.path,
            thumbnailPath: await thumbFile.exists() ? thumbFile.path : null,
            thumbnailImage: thumbImage,
            width: rawWidth,
            height: rawHeight,
            capturedAt: capturedAt,
            mode: mode,
            annotations: annotations,
          ),
        );
      }

      return (items: restored, selectedId: selectedId);
    } catch (e) {
      debugPrint('히스토리 복원 실패: $e');
      return (items: <CaptureItem>[], selectedId: null);
    }
  }

  /// 특정 캡처 항목의 영구 이미지/썸네일 파일을 직렬화하여 삭제합니다.
  Future<void> deleteItemAssets(String itemId) {
    final previous = _itemWriteChains[itemId] ?? Future<void>.value();
    late final Future<void> task;
    task = previous
        .catchError((Object _) {})
        .then((_) => _deleteItemAssetsImpl(itemId))
        .whenComplete(() {
          _pendingAssetWrites.remove(task);
          if (identical(_itemWriteChains[itemId], task)) {
            _itemWriteChains.remove(itemId);
          }
        });
    _itemWriteChains[itemId] = task;
    _pendingAssetWrites.add(task);
    return task;
  }

  Future<void> _deleteItemAssetsImpl(String itemId) async {
    try {
      final layout = await _ensureLayout();
      final sep = Platform.pathSeparator;
      final baseName = '${_safeId(itemId)}.png';
      for (final file in [
        File('${layout.images.path}$sep$baseName'),
        File('${layout.thumbs.path}$sep$baseName'),
      ]) {
        if (await file.exists()) {
          await file.delete();
        }
      }
    } catch (e) {
      debugPrint('히스토리 에셋 삭제 실패($itemId): $e');
    }
  }

  /// 현재 활성 히스토리 ID 집합에 포함되지 않는 고아 PNG 파일을 정리합니다.
  Future<void> cleanOrphanFiles(Set<String> activeIds) async {
    try {
      final layout = await _ensureLayout();
      final activeNames = activeIds.map((id) => '${_safeId(id)}.png').toSet();
      for (final dir in [layout.images, layout.thumbs]) {
        if (!await dir.exists()) continue;
        await for (final entry in dir.list(followLinks: false)) {
          if (entry is! File) continue;
          final name = entry.uri.pathSegments.last;
          if (!name.endsWith('.png')) continue;
          if (!activeNames.contains(name)) {
            try {
              await entry.delete();
            } on FileSystemException {
              // Ignore locked or already-removed files.
            }
          }
        }
      }
    } catch (e) {
      debugPrint('고아 히스토리 파일 정리 실패: $e');
    }
  }
}
