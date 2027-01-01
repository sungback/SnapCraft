import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../models/capture_item.dart';
import '../services/capture_files.dart';
import '../services/export_service.dart';
import '../services/history_storage_service.dart';

/// 캡처 히스토리 목록, LRU 풀해상도 이미지 메모리 관리, 디스크 영속화 및
/// 보안 가림/블러 병합 덮어쓰기 동기화를 전담합니다.
class HistoryStore {
  static const int maxHistoryItems = 20;
  static const int maxHistoryBytes = 256 * 1024 * 1024;
  static const int maxDecodedInMemory = 3;

  HistoryStore({
    required this._exportService,
    this._historyStorage,
    this.onPersistenceError,
  });

  final ExportService _exportService;
  final HistoryStorageService? _historyStorage;
  final void Function(Object error)? onPersistenceError;
  final List<CaptureItem> _history = [];
  final List<String> _decodedLru = <String>[];
  final Map<String, Future<bool>> _loadingImages = <String, Future<bool>>{};
  final Map<String, int> _itemAssetGeneration = <String, int>{};
  final Set<Future<void>> _persistenceTasks = <Future<void>>{};
  bool _disposed = false;

  List<CaptureItem> get items => List.unmodifiable(_history);
  bool get isEmpty => _history.isEmpty;
  int get length => _history.length;
  CaptureItem get first => _history.first;

  int indexOfId(String id) => _history.indexWhere((e) => e.id == id);
  CaptureItem operator [](int index) => _history[index];

  void insertFirst(CaptureItem item) => _history.insert(0, item);

  void replaceAt(int index, CaptureItem item) {
    _history[index] = item;
  }

  void removeById(String id) {
    _history.removeWhere((e) => e.id == id);
  }

  void disposeOrphanCapture(CaptureItem? item) {
    if (item == null) return;
    item.dispose();
    unawaited(CaptureFiles.deleteOriginal(item.filePath));
  }

  void _disposeUiImagePostFrame(ui.Image? image) {
    if (image == null) return;
    try {
      WidgetsBinding.instance.addPostFrameCallback((_) => image.dispose());
    } catch (_) {
      image.dispose();
    }
  }

  /// 앱 종료/컨트롤러 해제 시 디스크 영속화 파일은 유지하고 메모리 상의 `ui.Image`만 정리합니다.
  void _disposeCaptureMemoryOnly(CaptureItem item) {
    try {
      WidgetsBinding.instance.addPostFrameCallback((_) => item.dispose());
    } catch (_) {
      item.dispose();
    }
  }

  /// 화면에서 더 이상 쓰지 않는 캡처의 이미지 메모리와 임시/영구 파일을 안전하게 정리합니다.
  void releaseCapture(CaptureItem item) {
    _itemAssetGeneration.remove(item.id);
    _decodedLru.remove(item.id);
    _disposeCaptureMemoryOnly(item);
    unawaited(CaptureFiles.deleteOriginal(item.filePath));
    if (item.persistedPath != null && item.persistedPath != item.filePath) {
      unawaited(CaptureFiles.deleteOriginal(item.persistedPath!));
    }
    final storage = _historyStorage;
    if (storage != null) {
      _trackPersistenceTask(storage.deleteItemAssets(item.id));
    }
  }

  void _trackPersistenceTask(Future<void> task) {
    late final Future<void> tracked;
    tracked = task
        .catchError((Object error) {
          if (!_disposed) onPersistenceError?.call(error);
        })
        .whenComplete(() => _persistenceTasks.remove(tracked));
    _persistenceTasks.add(tracked);
  }

  List<CaptureItem> _persistedItemsSnapshot() => _history
      .where((item) => item.persistedPath != null)
      .toList(growable: false);

  String? _persistedSelectedId(String? selectedId) {
    if (selectedId == null) return null;
    for (final item in _history) {
      if (item.id == selectedId) {
        return item.persistedPath != null ? item.id : null;
      }
    }
    return null;
  }

  void scheduleSaveIndex({required String? selectedId}) {
    final storage = _historyStorage;
    if (storage == null || _disposed) return;
    _trackPersistenceTask(
      storage.saveIndex(
        items: _persistedItemsSnapshot(),
        selectedId: _persistedSelectedId(selectedId),
      ),
    );
  }

  void persistItemAndSaveIndex(
    CaptureItem item, {
    required String? Function() selectedIdProvider,
    required VoidCallback onUpdated,
  }) {
    if (item.hasSensitiveAnnotations) {
      syncSensitiveItemPersistence(
        item,
        selectedIdProvider: selectedIdProvider,
        onUpdated: onUpdated,
      );
      return;
    }
    _runItemPersistence(
      item,
      selectedIdProvider: selectedIdProvider,
      onUpdated: onUpdated,
      forceOverwrite: false,
    );
  }

  /// 보안 가림/블러가 추가·수정·삭제·실행 취소된 경우 병합(또는 복원)된 PNG를 디스크에 원자적으로 덮어씁니다.
  void syncSensitiveItemPersistence(
    CaptureItem item, {
    required String? Function() selectedIdProvider,
    required VoidCallback onUpdated,
  }) {
    _runItemPersistence(
      item,
      selectedIdProvider: selectedIdProvider,
      onUpdated: onUpdated,
      forceOverwrite: true,
      prepareBytes: () async {
        if (item.hasSensitiveAnnotations) {
          final bytes = await _exportService.renderSanitizedPng(item);
          if (bytes.isEmpty) {
            throw StateError('민감 주석 이미지 생성 실패');
          }
          return bytes;
        }
        return item.hasOriginalBytesInMemory ? item.originalBytes : null;
      },
    );
  }

  void _runItemPersistence(
    CaptureItem item, {
    required String? Function() selectedIdProvider,
    required VoidCallback onUpdated,
    required bool forceOverwrite,
    Future<Uint8List?> Function()? prepareBytes,
  }) {
    final storage = _historyStorage;
    if (storage == null || _disposed) return;
    final gen = (_itemAssetGeneration[item.id] ?? 0) + 1;
    _itemAssetGeneration[item.id] = gen;

    bool isStale() =>
        _disposed ||
        _itemAssetGeneration[item.id] != gen ||
        !_history.any((e) => e.id == item.id);

    _trackPersistenceTask(() async {
      final Uint8List? bytes = prepareBytes != null
          ? await prepareBytes()
          : null;
      if (isStale()) return;
      await storage.persistItemAssets(
        item,
        imageBytesOverride: bytes,
        forceOverwrite: forceOverwrite,
      );
      if (isStale()) return;
      evictExcessDecodedImages(selectedId: selectedIdProvider());
      onUpdated();
      await storage.saveIndex(
        items: _persistedItemsSnapshot(),
        selectedId: _persistedSelectedId(selectedIdProvider()),
      );
      if (item.persistedPath != null &&
          item.persistedPath != item.filePath &&
          item.filePath.contains(CaptureFiles.capturesDirName)) {
        await CaptureFiles.deleteOriginal(item.filePath);
      }
    }());
  }

  /// 대기 중인 모든 히스토리 영속화 작업이 끝날 때까지 기다립니다.
  Future<void> flushPersistence() async {
    while (_persistenceTasks.isNotEmpty) {
      await Future.wait(_persistenceTasks.toList(growable: false));
    }
    await _historyStorage?.flush();
  }

  void touchDecodedLru(CaptureItem item, {required String? selectedId}) {
    if (!item.isImageLoaded) return;
    _decodedLru.remove(item.id);
    _decodedLru.add(item.id);
    evictExcessDecodedImages(selectedId: selectedId);
  }

  void evictExcessDecodedImages({required String? selectedId}) {
    _decodedLru.removeWhere((id) {
      for (final item in _history) {
        if (item.id == id) return !item.isImageLoaded;
      }
      return true;
    });

    while (_decodedLru.length > maxDecodedInMemory) {
      String? evictId;
      CaptureItem? candidate;
      for (final id in _decodedLru) {
        if (id == selectedId) continue;
        for (final item in _history) {
          if (item.id == id &&
              item.isImageLoaded &&
              (item.persistedPath != null || item.hasOriginalBytesInMemory)) {
            evictId = id;
            candidate = item;
            break;
          }
        }
        if (evictId != null) break;
      }
      if (evictId == null || candidate == null) break;

      _decodedLru.remove(evictId);
      final detached = candidate.detachFullImage(
        preserveOriginalBytes:
            candidate.hasSensitiveAnnotations ||
            candidate.persistedPath == null,
      );
      _disposeUiImagePostFrame(detached);
    }
  }

  /// 지정된 항목의 풀해상도 `ui.Image`가 메모리에 없으면 디스크에서 지연 디코딩합니다.
  Future<bool> ensureItemImageLoaded(
    CaptureItem item, {
    required String? Function() selectedIdProvider,
    required void Function(String) onStatusMessage,
    required VoidCallback onUpdated,
  }) {
    if (_disposed || item.isDisposed) return Future<bool>.value(false);
    if (item.isImageLoaded) {
      touchDecodedLru(item, selectedId: selectedIdProvider());
      return Future<bool>.value(true);
    }
    final pending = _loadingImages[item.id];
    if (pending != null) return pending;

    late final Future<bool> loadTask;
    loadTask = () async {
      try {
        final Uint8List bytes;
        if (item.hasOriginalBytesInMemory) {
          bytes = item.originalBytes;
        } else {
          final file = File(item.effectiveFilePath);
          if (!await file.exists()) {
            if (!_disposed && selectedIdProvider() == item.id) {
              onStatusMessage('캡처 원본 파일을 찾을 수 없습니다.');
            }
            return false;
          }
          bytes = await file.readAsBytes();
        }
        if (bytes.isEmpty) return false;
        final decoded = await CaptureFiles.decodeImage(bytes);
        if (_disposed ||
            item.isDisposed ||
            !_history.any((e) => e.id == item.id)) {
          decoded.dispose();
          return false;
        }
        item.attachDecodedImage(
          decoded,
          originalBytes: item.hasOriginalBytesInMemory ? null : bytes,
        );
        touchDecodedLru(item, selectedId: selectedIdProvider());
        onUpdated();
        return true;
      } catch (e) {
        if (!_disposed && selectedIdProvider() == item.id) {
          onStatusMessage('이미지 불러오기 실패: $e');
        }
        return false;
      } finally {
        unawaited(_loadingImages.remove(item.id));
      }
    }();
    _loadingImages[item.id] = loadTask;
    return loadTask;
  }

  /// 앱 시작 시 영구 저장소에서 최근 캡처 히스토리와 마크업을 복원합니다.
  Future<void> loadPersistedHistory({
    required CaptureItem? Function() currentSelectedProvider,
    required void Function(CaptureItem) onSelectInitial,
    required VoidCallback onUpdated,
    required Future<bool> Function(CaptureItem) ensureLoaded,
  }) async {
    final storage = _historyStorage;
    if (storage == null || _disposed) return;

    final loaded = await storage.loadHistory();
    if (_disposed) {
      for (final item in loaded.items) {
        item.dispose();
      }
      return;
    }

    final hadExistingItems = _history.isNotEmpty;
    var addedAny = false;
    final existingIds = _history.map((e) => e.id).toSet();
    for (final item in loaded.items) {
      if (existingIds.contains(item.id) || _history.length >= maxHistoryItems) {
        item.dispose();
        continue;
      }
      _history.add(item);
      existingIds.add(item.id);
      addedAny = true;
    }

    if (hadExistingItems && addedAny) {
      scheduleSaveIndex(selectedId: currentSelectedProvider()?.id);
    }

    if (currentSelectedProvider() == null && _history.isNotEmpty) {
      CaptureItem target = _history.first;
      if (loaded.selectedId != null) {
        for (final item in _history) {
          if (item.id == loaded.selectedId) {
            target = item;
            break;
          }
        }
      }
      onSelectInitial(target);
      onUpdated();
      await ensureLoaded(target);
    } else {
      onUpdated();
    }

    _trackPersistenceTask(
      storage.cleanOrphanFiles(_history.map((e) => e.id).toSet()),
    );
  }

  /// 히스토리 보관 개수(20개) 또는 디스크 백업이 없는 메모리 전용 항목의 바이트 한도(256MB)를 넘으면 가장 오래된 항목부터 비웁니다.
  bool trim({
    required String? selectedId,
    required void Function(CaptureItem replacement) onSelectedReplaced,
  }) {
    int inMemoryOnlySize(CaptureItem item) {
      if (item.persistedPath != null) return 0;
      if (!item.isImageLoaded && !item.hasOriginalBytesInMemory) return 0;
      return item.originalBytes.length + item.width * item.height * 4;
    }

    var bytes = _history.fold<int>(
      0,
      (total, item) => total + inMemoryOnlySize(item),
    );
    var trimmed = false;
    while (_history.length > 1 &&
        (_history.length > maxHistoryItems || bytes > maxHistoryBytes)) {
      final oldest = _history.removeLast();
      bytes -= inMemoryOnlySize(oldest);
      if (selectedId == oldest.id) {
        onSelectedReplaced(_history.first);
      }
      releaseCapture(oldest);
      trimmed = true;
    }
    return trimmed;
  }

  void dispose() {
    _disposed = true;
    _decodedLru.clear();
    _itemAssetGeneration.clear();
    for (final item in _history) {
      _disposeCaptureMemoryOnly(item);
    }
    _history.clear();
  }
}
