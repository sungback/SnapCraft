import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:screen_capturer/screen_capturer.dart';

import '../models/annotation.dart';
import '../models/capture_item.dart';
import '../services/capture_files.dart';
import '../services/capture_service.dart';
import '../services/export_service.dart';
import '../services/export_settings_service.dart';
import '../services/history_storage_service.dart';
import '../services/ocr_service.dart';

/// 클립보드 복사 요청 사유
enum ClipboardCopyReason { manual, redaction, blur, crop }

/// 워크스페이스의 캡처 히스토리, 마크업 편집, 자르기, 내보내기 상태를 관리합니다.
class WorkspaceController extends ChangeNotifier {
  static const int maxHistoryItems = 20;
  static const int maxHistoryBytes = 256 * 1024 * 1024;
  static const int maxDecodedInMemory = 3;

  WorkspaceController({
    ExportSettingsService? exportSettings,
    CaptureService? captureService,
    ExportService? exportService,
    OcrService? ocrService,
    HistoryStorageService? historyStorage,
  }) : _exportSettings = exportSettings ?? ExportSettingsService(),
       _captureService = captureService ?? CaptureService.instance,
       _exportService = exportService ?? ExportService.instance,
       _ocrService = ocrService ?? OcrService.instance,
       _historyStorage =
           historyStorage ??
           (Platform.environment.containsKey('FLUTTER_TEST')
               ? null
               : HistoryStorageService.instance);

  final ExportSettingsService _exportSettings;
  final CaptureService _captureService;
  final ExportService _exportService;
  final OcrService _ocrService;
  final HistoryStorageService? _historyStorage;
  final List<CaptureItem> _history = [];
  final List<String> _decodedLru = <String>[];
  final Map<String, Future<bool>> _loadingImages = <String, Future<bool>>{};
  final Set<Future<void>> _persistenceTasks = <Future<void>>{};

  CaptureItem? _selectedItem;
  String? _selectedAnnotationId;
  int _clipboardRequest = 0;

  AnnotationTool _selectedTool = AnnotationTool.pen;
  Color _selectedColor = annotationPaletteColors.first;
  double _strokeWidth = 5.0;

  bool _isCropping = false;
  Rect? _cropRect;

  bool _isOcrRunning = false;
  bool _isCapturing = false;
  bool _isApplyingCrop = false;
  bool _isOpeningFile = false;
  bool _exportSettingsLoading = true;
  bool _exportBusy = false;
  bool _hideWindowDuringCapture = true;
  int _captureDelaySeconds = 0;
  int? _countdownRemaining;
  Timer? _delayTimer;
  bool _disposed = false;
  String _statusMessage = '준비됨 · 상단 버튼 또는 글로벌 단축키로 화면을 캡처하세요.';

  List<CaptureItem> get history => List.unmodifiable(_history);
  CaptureItem? get selectedItem => _selectedItem;
  String? get selectedAnnotationId => _selectedAnnotationId;
  AnnotationTool get selectedTool => _selectedTool;
  Color get selectedColor => _selectedColor;
  double get strokeWidth => _strokeWidth;
  bool get isCropping => _isCropping;
  Rect? get cropRect => _cropRect;
  bool get isOcrRunning => _isOcrRunning;
  bool get isCapturing => _isCapturing;
  int get captureDelaySeconds => _captureDelaySeconds;
  int? get countdownRemaining => _countdownRemaining;
  bool get isCountingDown => _countdownRemaining != null;
  String? get saveDirectory => _exportSettings.directory;
  bool get autoSaveEnabled => _exportSettings.autoSave;
  bool get exportHalfScale => _exportSettings.exportHalfScale;
  bool get beautifyExport => _exportSettings.beautifyExport;
  bool get isExportBusy => _exportSettingsLoading || _exportBusy;
  bool get hideWindowDuringCapture => _hideWindowDuringCapture;
  String get statusMessage => _statusMessage;

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _disposeOrphanCapture(CaptureItem? item) {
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
  /// 현재 프레임의 `CustomPainter`가 그리기를 마친 뒤 `dispose()`해야 렌더링 중 크래시가 나지 않습니다.
  void _releaseCapture(CaptureItem item) {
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
        .catchError((Object _) {})
        .whenComplete(() => _persistenceTasks.remove(tracked));
    _persistenceTasks.add(tracked);
  }

  void _scheduleSaveIndex() {
    final storage = _historyStorage;
    if (storage == null || _disposed) return;
    _trackPersistenceTask(
      storage.saveIndex(
        items: List<CaptureItem>.of(_history),
        selectedId: _selectedItem?.id,
      ),
    );
  }

  void _persistItemAndSaveIndex(CaptureItem item) {
    final storage = _historyStorage;
    if (storage == null || _disposed) return;
    _trackPersistenceTask(() async {
      await storage.persistItemAssets(item);
      if (_disposed) return;
      await storage.saveIndex(
        items: List<CaptureItem>.of(_history),
        selectedId: _selectedItem?.id,
      );
      if (item.persistedPath != null &&
          item.persistedPath != item.filePath &&
          item.filePath.contains('snap_craft_captures')) {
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

  void _touchDecodedLru(CaptureItem item) {
    if (!item.isImageLoaded) return;
    _decodedLru.remove(item.id);
    _decodedLru.add(item.id);
    _evictExcessDecodedImages();
  }

  void _evictExcessDecodedImages() {
    while (_decodedLru.length > maxDecodedInMemory) {
      String? evictId;
      for (final id in _decodedLru) {
        if (id != _selectedItem?.id) {
          evictId = id;
          break;
        }
      }
      if (evictId == null) break;
      _decodedLru.remove(evictId);

      CaptureItem? candidate;
      for (final item in _history) {
        if (item.id == evictId) {
          candidate = item;
          break;
        }
      }
      if (candidate == null || !candidate.isImageLoaded) continue;
      // 디스크에 복원 가능한 원본 파일이 존재할 때만 풀해상도 메모리를 내립니다.
      if (!File(candidate.effectiveFilePath).existsSync()) continue;

      final detached = candidate.detachFullImage();
      _disposeUiImagePostFrame(detached);
    }
  }

  /// 지정된 항목의 풀해상도 `ui.Image`가 메모리에 없으면 디스크에서 지연 디코딩합니다.
  Future<bool> ensureItemImageLoaded(CaptureItem item) {
    if (_disposed || item.isDisposed) return Future<bool>.value(false);
    if (item.isImageLoaded) {
      _touchDecodedLru(item);
      return Future<bool>.value(true);
    }
    final pending = _loadingImages[item.id];
    if (pending != null) return pending;

    late final Future<bool> loadTask;
    loadTask = () async {
      try {
        final file = File(item.effectiveFilePath);
        if (!await file.exists()) {
          if (!_disposed && _selectedItem?.id == item.id) {
            _statusMessage = '캡처 원본 파일을 찾을 수 없습니다.';
            _notify();
          }
          return false;
        }
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty) return false;
        final decoded = await CaptureFiles.decodeImage(bytes);
        if (_disposed ||
            item.isDisposed ||
            !_history.any((e) => e.id == item.id)) {
          decoded.dispose();
          return false;
        }
        item.attachDecodedImage(decoded, originalBytes: bytes);
        _touchDecodedLru(item);
        _notify();
        return true;
      } catch (e) {
        if (!_disposed && _selectedItem?.id == item.id) {
          _statusMessage = '이미지 불러오기 실패: $e';
          _notify();
        }
        return false;
      } finally {
        _loadingImages.remove(item.id);
      }
    }();
    _loadingImages[item.id] = loadTask;
    return loadTask;
  }

  /// 앱 시작 시 영구 저장소에서 최근 캡처 히스토리와 마크업을 복원합니다.
  /// 비선택 항목은 썸네일만 로드하고, 선택된 항목 1개만 풀해상도로 디코딩합니다.
  Future<void> loadPersistedHistory() async {
    final storage = _historyStorage;
    if (storage == null || _disposed) return;

    final loaded = await storage.loadHistory();
    if (_disposed) {
      for (final item in loaded.items) {
        item.dispose();
      }
      return;
    }

    final existingIds = _history.map((e) => e.id).toSet();
    for (final item in loaded.items) {
      if (existingIds.contains(item.id) ||
          _history.length >= maxHistoryItems) {
        item.dispose();
        continue;
      }
      _history.add(item);
      existingIds.add(item.id);
    }

    if (_selectedItem == null && _history.isNotEmpty) {
      CaptureItem target = _history.first;
      if (loaded.selectedId != null) {
        for (final item in _history) {
          if (item.id == loaded.selectedId) {
            target = item;
            break;
          }
        }
      }
      _selectedItem = target;
      _notify();
      await ensureItemImageLoaded(target);
    } else {
      _notify();
    }

    _trackPersistenceTask(
      storage.cleanOrphanFiles(_history.map((e) => e.id).toSet()),
    );
  }

  /// 히스토리 보관 개수(20개) 또는 디스크 백업이 없는 메모리 전용 항목의 바이트 한도(256MB)를 넘으면 가장 오래된 항목부터 비웁니다.
  /// 단, 현재 선택된 항목이 지워지면 가장 최신 항목으로 선택을 옮깁니다.
  bool _trimHistory() {
    int inMemoryOnlySize(CaptureItem item) {
      if (item.persistedPath != null || _historyStorage != null) return 0;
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
      if (_selectedItem?.id == oldest.id) {
        _selectedItem = _history.first;
      }
      _releaseCapture(oldest);
      trimmed = true;
    }
    return trimmed;
  }

  void setStatusMessage(String message) {
    _statusMessage = message;
    _notify();
  }

  /// 다른 캡처를 선택하면 진행 중이던 자르기와 주석 선택을 초기화하고,
  /// 이전 항목의 대기 중이던 비동기 클립보드 복사 요청도 세대 번호(`_clipboardRequest`)를 올려 무효화합니다.
  void selectItem(CaptureItem item) {
    _clipboardRequest++;
    _isCropping = false;
    _cropRect = null;
    _selectedAnnotationId = null;
    _selectedItem = item;
    if (item.isImageLoaded) {
      _touchDecodedLru(item);
    } else {
      unawaited(ensureItemImageLoaded(item));
    }
    _notify();
    _scheduleSaveIndex();
  }

  void selectTool(AnnotationTool tool) {
    _selectedTool = tool;
    if (_isCropping) {
      _isCropping = false;
      _cropRect = null;
    }
    if (tool != AnnotationTool.select) {
      _selectedAnnotationId = null;
    }
    _notify();
  }

  void selectColor(Color color) {
    _selectedColor = color;
    final current = _selectedItem;
    final selectedId = _selectedAnnotationId;
    if (current != null && selectedId != null) {
      final idx = current.annotations.indexWhere((a) => a.id == selectedId);
      if (idx != -1) {
        final ann = current.annotations[idx];
        if (ann.tool != AnnotationTool.redaction &&
            ann.tool != AnnotationTool.blur &&
            ann.color != color) {
          _clipboardRequest++;
          current.pushUndoSnapshot('${ann.tool.label} 색상 변경');
          current.annotations[idx] = ann.copyWith(color: color);
          _statusMessage = '${ann.tool.label} 주석 색상을 변경했습니다.';
          _scheduleSaveIndex();
        }
      }
    }
    _notify();
  }

  void selectStrokeWidth(double width) {
    _strokeWidth = width;
    final current = _selectedItem;
    final selectedId = _selectedAnnotationId;
    var triggerBlurCopy = false;
    if (current != null && selectedId != null) {
      final idx = current.annotations.indexWhere((a) => a.id == selectedId);
      if (idx != -1) {
        final ann = current.annotations[idx];
        if (ann.tool != AnnotationTool.redaction && ann.strokeWidth != width) {
          _clipboardRequest++;
          current.pushUndoSnapshot('${ann.tool.label} 굵기 변경');
          current.annotations[idx] = ann.copyWith(strokeWidth: width);
          _statusMessage = '${ann.tool.label} 주석 굵기를 변경했습니다.';
          triggerBlurCopy = ann.tool == AnnotationTool.blur;
          _scheduleSaveIndex();
        }
      }
    }
    _notify();
    if (triggerBlurCopy) {
      unawaited(copyToClipboard(reason: ClipboardCopyReason.blur));
    }
  }

  void selectAnnotation(String? id) {
    if (_selectedAnnotationId == id) return;
    _selectedAnnotationId = id;
    _notify();
  }

  void setCropRect(Rect? rect) {
    _cropRect = rect;
    _notify();
  }

  void toggleHideWindowDuringCapture() {
    _hideWindowDuringCapture = !_hideWindowDuringCapture;
    _notify();
    unawaited(
      _exportSettings
          .setHideWindowDuringCapture(_hideWindowDuringCapture)
          .catchError((_) {}),
    );
  }

  /// 지연 캡처 시간(0초 → 3초 → 5초 → 0초)을 순환합니다.
  void cycleCaptureDelay() {
    final next = switch (_captureDelaySeconds) {
      0 => 3,
      3 => 5,
      _ => 0,
    };
    setCaptureDelay(next);
  }

  void setCaptureDelay(int seconds) {
    _captureDelaySeconds = seconds;
    _statusMessage = seconds == 0
        ? '지연 캡처가 꺼졌습니다 (즉시 캡처).'
        : '지연 캡처가 $seconds초로 설정되었습니다.';
    _notify();
  }

  void cancelPendingCapture() {
    if (_delayTimer == null && _countdownRemaining == null) return;
    _delayTimer?.cancel();
    _delayTimer = null;
    _countdownRemaining = null;
    _statusMessage = '지연 캡처가 취소되었습니다.';
    _notify();
  }

  Future<void> toggleExportHalfScale() async {
    if (_exportSettingsLoading || _exportBusy) return;
    final next = !_exportSettings.exportHalfScale;
    try {
      await _exportSettings.setExportHalfScale(next);
      if (_disposed) return;
      _statusMessage = next
          ? 'Retina 1x(50%) 축소 내보내기가 켜졌습니다.'
          : '원본 해상도 내보내기로 복원되었습니다.';
      _notify();
    } catch (e) {
      if (!_disposed) {
        _statusMessage = '1x 축소 설정 실패: $e';
        _notify();
      }
    }
  }

  Future<void> toggleBeautifyExport() async {
    if (_exportSettingsLoading || _exportBusy) return;
    final next = !_exportSettings.beautifyExport;
    try {
      await _exportSettings.setBeautifyExport(next);
      if (_disposed) return;
      _statusMessage = next
          ? '내보내기 배경 패딩·그림자 꾸미기가 켜졌습니다.'
          : '내보내기 배경 꾸미기가 꺼졌습니다.';
      _notify();
    } catch (e) {
      if (!_disposed) {
        _statusMessage = '배경 꾸미기 설정 실패: $e';
        _notify();
      }
    }
  }

  Future<void> loadExportSettings() async {
    try {
      await _exportSettings.load();
      _hideWindowDuringCapture = _exportSettings.hideWindowDuringCapture;
    } catch (e) {
      _statusMessage = '저장 폴더 설정을 불러오지 못했습니다: $e';
    } finally {
      _exportSettingsLoading = false;
      _notify();
    }
  }

  @visibleForTesting
  bool addCaptureItem(CaptureItem item) {
    _history.insert(0, item);
    _selectedItem = item;
    _selectedAnnotationId = null;
    _touchDecodedLru(item);
    final trimmed = _trimHistory();
    _persistItemAndSaveIndex(item);
    return trimmed;
  }

  /// 화면 캡처를 실행하고, 완료되면 히스토리 추가·클립보드 자동 복사·(옵션 켜짐 시) 자동 저장까지 이어서 처리합니다.
  /// 지연 캡처가 설정되어 있으면 카운트다운 후 실행합니다.
  Future<void> triggerCapture(CaptureMode mode) async {
    if (_isCapturing || isCountingDown) return;

    if (_captureDelaySeconds > 0) {
      final modeName = switch (mode) {
        CaptureMode.region => '영역 캡처',
        CaptureMode.screen => '전체 화면 캡처',
        CaptureMode.window => '창 캡처',
      };
      _countdownRemaining = _captureDelaySeconds;
      _statusMessage = '$_countdownRemaining초 후 $modeName 시작... (ESC로 취소)';
      _notify();

      _delayTimer?.cancel();
      _delayTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (_disposed) {
          timer.cancel();
          _delayTimer = null;
          return;
        }
        final remaining = (_countdownRemaining ?? 1) - 1;
        if (remaining <= 0) {
          timer.cancel();
          _delayTimer = null;
          _countdownRemaining = null;
          unawaited(_executeCapture(mode));
        } else {
          _countdownRemaining = remaining;
          _statusMessage = '$remaining초 후 $modeName 시작... (ESC로 취소)';
          _notify();
        }
      });
      return;
    }

    await _executeCapture(mode);
  }

  Future<void> _executeCapture(CaptureMode mode) async {
    if (_isCapturing || _disposed) return;
    _clipboardRequest++;

    _isCapturing = true;
    _isCropping = false;
    _cropRect = null;
    _selectedAnnotationId = null;
    _statusMessage = '화면 캡처 진행 중... (ESC 키를 누르면 취소됩니다)';
    _notify();

    try {
      final item = await _captureService.capture(
        mode,
        hideAppWindow: _hideWindowDuringCapture,
      );
      if (_disposed) {
        _disposeOrphanCapture(item);
        return;
      }

      if (item == null) {
        _statusMessage = '캡처가 취소되었습니다.';
      } else {
        final trimmed = addCaptureItem(item);
        _statusMessage =
            '${item.modeLabel} 완료 (${item.resolutionLabel}) · '
            '${item.copiedToClipboard ? '클립보드에 자동 복사되었습니다.' : '클립보드 복사에 실패했습니다. 복사 버튼으로 다시 시도하세요.'}'
            '${trimmed ? ' · 보관 한도에 도달해 오래된 캡처를 정리했습니다.' : ''}';
      }
      _notify();

      if (item != null &&
          _exportSettings.autoSave &&
          _exportSettings.directory != null) {
        try {
          final savedPath = await _exportService.saveToFile(
            item,
            directory: _exportSettings.directory!,
            halfScale: _exportSettings.exportHalfScale,
            beautify: _exportSettings.beautifyExport,
          );
          if (!_disposed && savedPath != null) {
            _statusMessage = '$_statusMessage · 자동 저장 완료: $savedPath';
            _notify();
          }
        } catch (saveError) {
          if (!_disposed) {
            _statusMessage = '$_statusMessage · 자동 저장 실패: $saveError';
            _notify();
          }
        }
      }
    } catch (error) {
      if (!_disposed) {
        _statusMessage = '캡처에 실패했습니다. 화면 기록 권한을 확인한 후 다시 시도하세요. ($error)';
        _notify();
      }
    } finally {
      _isCapturing = false;
      _notify();
    }
  }

  /// 사용자가 고른 외부 이미지 파일을 불러와 새 작업 항목으로 추가합니다.
  Future<void> openImageFile() async {
    if (_isCapturing || _isOpeningFile) return;
    _isOpeningFile = true;
    try {
      if (Platform.isMacOS) await FilePicker.skipEntitlementsChecks();
      final result = await FilePicker.pickFiles(
        dialogTitle: '이미지 파일 열기',
        type: FileType.image,
      );
      final path = result?.files.firstOrNull?.path;
      if (path == null || path.isEmpty || _disposed) return;

      final item = await _captureService.createFromFile(path);
      if (_disposed) {
        _disposeOrphanCapture(item);
        return;
      }
      if (item == null) {
        _statusMessage = '이미지 파일을 불러올 수 없습니다.';
        _notify();
        return;
      }

      _clipboardRequest++;
      _isCropping = false;
      _cropRect = null;
      final trimmed = addCaptureItem(item);
      _statusMessage =
          '이미지 열기 완료 (${item.resolutionLabel})'
          '${trimmed ? ' · 보관 한도에 도달해 오래된 항목을 정리했습니다.' : ''}';
      _notify();
    } catch (e) {
      if (!_disposed) {
        _statusMessage = '이미지 열기 실패: $e';
        _notify();
      }
    } finally {
      _isOpeningFile = false;
    }
  }

  /// 클립보드에 들어 있는 이미지를 읽어와 새 작업 항목으로 붙여넣습니다.
  Future<void> importFromClipboard() async {
    if (_isCapturing) return;
    try {
      final bytes = await Pasteboard.image;
      if (_disposed) return;
      if (bytes == null || bytes.isEmpty) {
        _statusMessage = '클립보드에 붙여넣을 이미지가 없습니다.';
        _notify();
        return;
      }

      final item = await _captureService.createFromBytes(
        bytes,
        prefix: 'paste',
      );
      if (_disposed) {
        _disposeOrphanCapture(item);
        return;
      }
      if (item == null) return;

      _clipboardRequest++;
      _isCropping = false;
      _cropRect = null;
      final trimmed = addCaptureItem(item);
      _statusMessage =
          '클립보드 이미지 붙여넣기 완료 (${item.resolutionLabel})'
          '${trimmed ? ' · 보관 한도에 도달해 오래된 항목을 정리했습니다.' : ''}';
      _notify();
    } catch (e) {
      if (!_disposed) {
        _statusMessage = '클립보드 이미지 불러오기 실패: $e';
        _notify();
      }
    }
  }

  void _syncSelection(CaptureItem item) {
    if (_selectedAnnotationId != null &&
        !item.annotations.any((a) => a.id == _selectedAnnotationId)) {
      _selectedAnnotationId = null;
    }
  }

  void addAnnotation(AnnotationItem annotation) {
    final current = _selectedItem;
    if (current == null) return;
    current.pushUndoSnapshot('${annotation.tool.label} 추가');
    current.annotations.add(annotation);
    _selectedAnnotationId = annotation.id;
    _statusMessage = '${annotation.tool.label} 주석이 추가되었습니다.';
    _notify();
    _scheduleSaveIndex();

    if (annotation.tool == AnnotationTool.redaction) {
      unawaited(copyToClipboard(reason: ClipboardCopyReason.redaction));
    } else if (annotation.tool == AnnotationTool.blur) {
      unawaited(copyToClipboard(reason: ClipboardCopyReason.blur));
    } else {
      _clipboardRequest++;
    }
  }

  void updateAnnotation(AnnotationItem updated) {
    final current = _selectedItem;
    if (current == null) return;
    final idx = current.annotations.indexWhere((a) => a.id == updated.id);
    if (idx == -1) return;
    _clipboardRequest++;
    current.pushUndoSnapshot('${updated.tool.label} 수정');
    current.annotations[idx] = updated;
    _selectedAnnotationId = updated.id;
    _statusMessage = '${updated.tool.label} 주석을 수정했습니다.';
    _notify();
    _scheduleSaveIndex();

    if (updated.tool == AnnotationTool.redaction) {
      unawaited(copyToClipboard(reason: ClipboardCopyReason.redaction));
    } else if (updated.tool == AnnotationTool.blur) {
      unawaited(copyToClipboard(reason: ClipboardCopyReason.blur));
    }
  }

  void deleteSelectedAnnotation([String? id]) {
    final current = _selectedItem;
    final targetId = id ?? _selectedAnnotationId;
    if (current == null || targetId == null) return;
    final idx = current.annotations.indexWhere((a) => a.id == targetId);
    if (idx == -1) return;
    _clipboardRequest++;
    current.pushUndoSnapshot('${current.annotations[idx].tool.label} 삭제');
    final removed = current.annotations.removeAt(idx);
    if (_selectedAnnotationId == targetId) {
      _selectedAnnotationId = null;
    }
    _statusMessage = '${removed.tool.label} 주석을 삭제했습니다.';
    _notify();
    _scheduleSaveIndex();
  }

  void undo() {
    final current = _selectedItem;
    if (current == null) return;
    final previous = current.undo();
    if (previous == null) return;
    _clipboardRequest++;
    // Undo 후 선택된 주석 ID가 현재 목록에서 사라졌다면 선택 표시도 함께 해제
    _syncSelection(current);
    _statusMessage = '실행 취소됨 (${previous.actionLabel})';
    _notify();
    _scheduleSaveIndex();
  }

  void redo() {
    final current = _selectedItem;
    if (current == null) return;
    final next = current.redo();
    if (next == null) return;
    _clipboardRequest++;
    // Undo 후 선택된 주석 ID가 현재 목록에서 사라졌다면 선택 표시도 함께 해제
    _syncSelection(current);
    _statusMessage = '다시 실행됨 (${next.actionLabel})';
    _notify();
    _scheduleSaveIndex();
  }

  void clearAnnotations() {
    final current = _selectedItem;
    if (current == null || current.annotations.isEmpty) return;
    _clipboardRequest++;
    current.pushUndoSnapshot('마크업 전체 초기화');
    current.annotations.clear();
    _selectedAnnotationId = null;
    _statusMessage = '모든 마크업 주석을 초기화했습니다.';
    _notify();
    _scheduleSaveIndex();
  }

  void toggleCrop() {
    if (_isCropping) {
      cancelCrop();
    } else {
      startCrop();
    }
  }

  void startCrop() {
    if (_selectedItem == null) return;
    _isCropping = true;
    _cropRect = null;
    _statusMessage = '자르기 모드 · 마우스 드래그로 영역을 지정하세요. (Enter: 적용, ESC: 취소)';
    _notify();
  }

  void cancelCrop() {
    if (!_isCropping) return;
    _isCropping = false;
    _cropRect = null;
    _statusMessage = '자르기가 취소되었습니다.';
    _notify();
  }

  /// 현재 지정된 `cropRect` 영역으로 이미지와 마크업을 잘라 새 캡처 항목으로 교체합니다.
  /// 원본을 대체한 뒤 기존 이미지 리소스는 해제하고, 잘라낸 결과를 클립보드에 자동 복사합니다.
  Future<void> applyCrop() async {
    final current = _selectedItem;
    final cropRect = _cropRect;
    if (current == null || cropRect == null || !_isCropping || _isApplyingCrop) {
      return;
    }
    if (cropRect.width < 10 || cropRect.height < 10) {
      _statusMessage = '자르기 영역이 너무 작습니다 (최소 10x10 px).';
      _notify();
      return;
    }

    _isApplyingCrop = true;
    try {
      final cropped = await _exportService.cropCapture(
        item: current,
        cropRect: cropRect,
      );
      if (_disposed || _selectedItem?.id != current.id) {
        _disposeOrphanCapture(cropped);
        return;
      }

      final idx = _history.indexWhere((e) => e.id == current.id);
      if (idx == -1) {
        _disposeOrphanCapture(cropped);
        return;
      }
      _history[idx] = cropped;
      _touchDecodedLru(cropped);
      _trimHistory();
      _selectedItem = cropped;
      _selectedAnnotationId = null;
      _isCropping = false;
      _cropRect = null;
      _statusMessage = '이미지를 잘라냈습니다 (${cropped.resolutionLabel}) · 클립보드에 자동 복사 중...';
      _notify();

      _releaseCapture(current);
      _persistItemAndSaveIndex(cropped);
      unawaited(copyToClipboard(reason: ClipboardCopyReason.crop));
    } catch (e) {
      if (!_disposed) {
        _statusMessage = '자르기 실패: $e';
        _notify();
      }
    } finally {
      _isApplyingCrop = false;
    }
  }

  /// 현재 선택된 캡처에서 텍스트(OCR)를 추출합니다.
  /// 반환값은 본문 텍스트, 빈 결과 안내, 오류 메시지 중 하나를 담습니다.
  Future<({String? text, String? emptyMessage, String? errorMessage})>
  extractText() async {
    final current = _selectedItem;
    if (current == null || _isOcrRunning) {
      return (text: null, emptyMessage: null, errorMessage: null);
    }
    _isOcrRunning = true;
    _statusMessage = '화면 텍스트 인식(OCR) 중...';
    _notify();

    try {
      final text = await _ocrService.recognizeText(current);
      if (_disposed) {
        return (text: null, emptyMessage: null, errorMessage: null);
      }
      if (text == null || text.trim().isEmpty) {
        _statusMessage = '인식된 텍스트가 없습니다.';
        _notify();
        return (
          text: null,
          emptyMessage: '화면에서 인식된 텍스트가 없습니다.',
          errorMessage: null,
        );
      }

      _statusMessage = '텍스트를 추출하여 클립보드에 복사했습니다 (${text.length}자).';
      _notify();
      return (text: text, emptyMessage: null, errorMessage: null);
    } catch (e) {
      if (!_disposed) {
        _statusMessage = '텍스트 추출 실패: $e';
        _notify();
      }
      return (text: null, emptyMessage: null, errorMessage: '텍스트 추출 실패: $e');
    } finally {
      _isOcrRunning = false;
      _notify();
    }
  }

  Future<bool> copyForAgent(String template) async {
    final current = _selectedItem;
    if (current == null) return false;
    try {
      final text = await _exportService.copyForAgent(
        current,
        template: template,
        halfScale: _exportSettings.exportHalfScale,
        beautify: _exportSettings.beautifyExport,
      );
      if (_disposed || text == null) return false;
      _statusMessage = '에이전트용 프롬프트가 클립보드에 복사되었습니다.';
      _notify();
      return true;
    } catch (e) {
      if (!_disposed) {
        _statusMessage = '에이전트 복사 실패: $e';
        _notify();
      }
      return false;
    }
  }

  /// 현재 편집 상태를 클립보드에 복사합니다.
  /// `_clipboardRequest` 세대 번호를 비교해, 복사 도중 사용자가 다른 캡처를 고르거나 편집을 취소하면 오래된 복사를 중단합니다.
  Future<bool> copyToClipboard({
    ClipboardCopyReason reason = ClipboardCopyReason.manual,
  }) async {
    final current = _selectedItem;
    if (current == null) return false;
    final request = ++_clipboardRequest;
    bool isCurrent() =>
        !_disposed &&
        request == _clipboardRequest &&
        _selectedItem == current;

    _statusMessage = switch (reason) {
      ClipboardCopyReason.redaction => '보안 가림 이미지를 클립보드에 자동 복사 중...',
      ClipboardCopyReason.blur => '블러 이미지를 클립보드에 자동 복사 중...',
      ClipboardCopyReason.crop => '잘라낸 이미지를 클립보드에 자동 복사 중...',
      ClipboardCopyReason.manual => '클립보드에 이미지 복사 중...',
    };
    _notify();

    final ok = await _exportService.copyToClipboard(
      current,
      shouldCopy: isCurrent,
      halfScale: _exportSettings.exportHalfScale,
      beautify: _exportSettings.beautifyExport,
    );
    if (!isCurrent()) return false;

    _statusMessage = switch (reason) {
      ClipboardCopyReason.redaction =>
        ok
            ? '보안 가림이 반영된 이미지를 클립보드에 자동 복사했습니다.'
            : '보안 가림 이미지 자동 복사에 실패했습니다. 복사 버튼으로 다시 시도하세요.',
      ClipboardCopyReason.blur =>
        ok
            ? '블러가 반영된 이미지를 클립보드에 자동 복사했습니다.'
            : '블러 이미지 자동 복사에 실패했습니다. 복사 버튼으로 다시 시도하세요.',
      ClipboardCopyReason.crop =>
        ok
            ? '잘라낸 이미지를 클립보드에 자동 복사했습니다.'
            : '잘라낸 이미지 자동 복사에 실패했습니다. 복사 버튼으로 다시 시도하세요.',
      ClipboardCopyReason.manual =>
        ok ? '마크업이 반영된 이미지를 클립보드에 복사했습니다!' : '클립보드 복사에 실패했습니다.',
    };
    _notify();
    return ok;
  }

  /// PNG 자동/기본 저장 폴더를 변경하거나(`clear: false`) 지정 해제(`clear: true`)합니다.
  Future<void> changeSaveDirectory({bool clear = false}) async {
    if (_exportSettingsLoading || _exportBusy) return;
    _exportBusy = true;
    _notify();
    try {
      String? directory;
      if (!clear) {
        String? initialDirectory;
        final previousDirectory = _exportSettings.directory;
        if (previousDirectory != null) {
          try {
            if (await Directory(previousDirectory).exists()) {
              initialDirectory = previousDirectory;
            }
          } on FileSystemException {
            // A disconnected or inaccessible folder must not block choosing another.
          }
        }
        if (_disposed) return;
        if (Platform.isMacOS) await FilePicker.skipEntitlementsChecks();
        directory = await FilePicker.getDirectoryPath(
          dialogTitle: 'PNG 저장 폴더 지정',
          initialDirectory: initialDirectory,
        );
        if (directory == null || directory.isEmpty || _disposed) return;
      }
      final hadAutoSave = _exportSettings.autoSave;
      await _exportSettings.setDirectory(directory);
      if (_disposed) return;
      _statusMessage = directory == null
          ? (hadAutoSave
                ? '저장 폴더 지정을 해제하고 자동 저장을 껐습니다.'
                : '저장 폴더 지정을 해제했습니다.')
          : 'PNG 저장 폴더: $directory';
      _notify();
    } catch (e) {
      if (!_disposed) {
        _statusMessage = '저장 폴더 설정 실패: $e';
        _notify();
      }
    } finally {
      _exportBusy = false;
      _notify();
    }
  }

  /// 캡처 직후 자동 저장 옵션을 켜거나 끕니다. 저장 폴더가 아직 없으면 먼저 폴더 선택 창을 엽니다.
  Future<void> toggleAutoSave() async {
    if (_exportSettingsLoading || _exportBusy) return;
    _exportBusy = true;
    _notify();
    try {
      if (_exportSettings.autoSave) {
        await _exportSettings.setAutoSave(false);
        if (_disposed) return;
        _statusMessage = '캡처 시 자동 저장을 껐습니다.';
      } else {
        if (_exportSettings.directory == null) {
          if (Platform.isMacOS) await FilePicker.skipEntitlementsChecks();
          final directory = await FilePicker.getDirectoryPath(
            dialogTitle: '자동 저장할 PNG 폴더 지정',
          );
          if (directory == null || directory.isEmpty || _disposed) return;
          await _exportSettings.setDirectory(directory);
        }
        await _exportSettings.setAutoSave(true);
        if (_disposed) return;
        _statusMessage = '캡처 시 자동 저장 켜짐: ${_exportSettings.directory}';
      }
      _notify();
    } catch (e) {
      if (!_disposed) {
        _statusMessage = '자동 저장 설정 실패: $e';
        _notify();
      }
    } finally {
      _exportBusy = false;
      _notify();
    }
  }

  /// 현재 캡처(마크업 포함)를 PNG 파일로 저장합니다. `chooseLocation`이 true면 매번 저장 위치를 물어봅니다.
  Future<String?> saveToFile({bool chooseLocation = false}) async {
    final current = _selectedItem;
    if (current == null || _exportSettingsLoading || _exportBusy) return null;
    final directory = chooseLocation ? null : _exportSettings.directory;
    _exportBusy = true;
    _notify();

    try {
      final savedPath = await _exportService.saveToFile(
        current,
        directory: directory,
        halfScale: _exportSettings.exportHalfScale,
        beautify: _exportSettings.beautifyExport,
      );
      if (_disposed || savedPath == null) return null;

      _statusMessage = '파일 저장 완료: $savedPath';
      _notify();
      return savedPath;
    } catch (e) {
      if (!_disposed) {
        _statusMessage = '파일 저장 실패: $e · PNG 저장 옵션에서 폴더를 변경하거나 다른 위치에 저장하세요.';
        _notify();
      }
      return null;
    } finally {
      _exportBusy = false;
      _notify();
    }
  }

  void deleteCaptureItem(CaptureItem item) {
    _clipboardRequest++;
    _isCropping = false;
    _cropRect = null;
    _selectedAnnotationId = null;
    final idx = _history.indexWhere((e) => e.id == item.id);
    _history.removeWhere((e) => e.id == item.id);
    if (_selectedItem?.id == item.id) {
      if (_history.isEmpty) {
        _selectedItem = null;
      } else {
        final nextIdx = idx.clamp(0, _history.length - 1);
        _selectedItem = _history[nextIdx];
      }
    }
    _statusMessage = '캡처 항목을 목록에서 삭제했습니다.';
    _notify();
    _releaseCapture(item);
    _scheduleSaveIndex();
    final nextSelected = _selectedItem;
    if (nextSelected != null && !nextSelected.isImageLoaded) {
      unawaited(ensureItemImageLoaded(nextSelected));
    }
    unawaited(_exportService.purgeClipboardFilesForItem(item.id));
  }

  @override
  void dispose() {
    _disposed = true;
    _delayTimer?.cancel();
    _delayTimer = null;
    _clipboardRequest++;
    _decodedLru.clear();
    for (final item in _history) {
      _disposeCaptureMemoryOnly(item);
    }
    _history.clear();
    super.dispose();
  }
}
