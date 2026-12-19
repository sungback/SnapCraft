import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:screen_capturer/screen_capturer.dart';

import '../models/annotation.dart';
import '../models/capture_item.dart';
import '../services/capture_service.dart';
import '../services/export_service.dart';
import '../services/export_settings_service.dart';
import '../services/history_storage_service.dart';
import '../services/ocr_service.dart';
import 'export_coordinator.dart';
import 'history_store.dart';

export 'export_coordinator.dart' show ClipboardCopyReason;

/// 워크스페이스의 선택 항목, 캡처 트리거, 마크업 편집, 자르기, OCR 상태를 조율합니다.
/// 히스토리/LRU/영속화는 [HistoryStore]에, 내보내기/설정/클립보드는 [ExportCoordinator]에 위임합니다.
class WorkspaceController extends ChangeNotifier {
  static const int maxHistoryItems = HistoryStore.maxHistoryItems;
  static const int maxHistoryBytes = HistoryStore.maxHistoryBytes;
  static const int maxDecodedInMemory = HistoryStore.maxDecodedInMemory;

  WorkspaceController({
    ExportSettingsService? exportSettings,
    CaptureService? captureService,
    ExportService? exportService,
    OcrService? ocrService,
    HistoryStorageService? historyStorage,
  }) : _captureService = captureService ?? CaptureService.instance,
       _exportService = exportService ?? ExportService.instance,
       _ocrService = ocrService ?? OcrService.instance {
    final resolvedStorage =
        historyStorage ??
        (Platform.environment.containsKey('FLUTTER_TEST')
            ? null
            : HistoryStorageService.instance);
    _historyStore = HistoryStore(
      exportService: _exportService,
      historyStorage: resolvedStorage,
    );
    _exportCoordinator = ExportCoordinator(
      exportSettings: exportSettings ?? ExportSettingsService(),
      exportService: _exportService,
    );
  }

  final CaptureService _captureService;
  final ExportService _exportService;
  final OcrService _ocrService;
  late final HistoryStore _historyStore;
  late final ExportCoordinator _exportCoordinator;

  CaptureItem? _selectedItem;
  String? _selectedAnnotationId;

  AnnotationTool _selectedTool = AnnotationTool.pen;
  Color _selectedColor = annotationPaletteColors.first;
  double _strokeWidth = 5.0;

  bool _isCropping = false;
  Rect? _cropRect;

  bool _isOcrRunning = false;
  bool _isCapturing = false;
  bool _isApplyingCrop = false;
  bool _isOpeningFile = false;
  int _captureDelaySeconds = 0;
  int? _countdownRemaining;
  Timer? _delayTimer;
  bool _disposed = false;
  String _statusMessage = '준비됨 · 상단 버튼 또는 글로벌 단축키로 화면을 캡처하세요.';

  List<CaptureItem> get history => _historyStore.items;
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
  String? get saveDirectory => _exportCoordinator.saveDirectory;
  bool get autoSaveEnabled => _exportCoordinator.autoSaveEnabled;
  bool get exportHalfScale => _exportCoordinator.exportHalfScale;
  bool get beautifyExport => _exportCoordinator.beautifyExport;
  bool get isExportBusy => _exportCoordinator.isExportBusy;
  bool get hideWindowDuringCapture =>
      _exportCoordinator.hideWindowDuringCapture;
  String get statusMessage => _statusMessage;

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _setStatus(String message) {
    _statusMessage = message;
    _notify();
  }

  void setStatusMessage(String message) => _setStatus(message);

  /// 대기 중인 모든 히스토리 영속화 작업이 끝날 때까지 기다립니다.
  Future<void> flushPersistence() => _historyStore.flushPersistence();

  /// 지정된 항목의 풀해상도 `ui.Image`가 메모리에 없으면 디스크에서 지연 디코딩합니다.
  Future<bool> ensureItemImageLoaded(CaptureItem item) {
    return _historyStore.ensureItemImageLoaded(
      item,
      selectedIdProvider: () => _selectedItem?.id,
      onStatusMessage: _setStatus,
      onUpdated: _notify,
    );
  }

  /// 앱 시작 시 영구 저장소에서 최근 캡처 히스토리와 마크업을 복원합니다.
  Future<void> loadPersistedHistory() {
    return _historyStore.loadPersistedHistory(
      currentSelectedProvider: () => _selectedItem,
      onSelectInitial: (target) => _selectedItem = target,
      onUpdated: _notify,
      ensureLoaded: ensureItemImageLoaded,
    );
  }

  void selectItem(CaptureItem item) {
    _exportCoordinator.invalidatePendingClipboard();
    _isCropping = false;
    _cropRect = null;
    _selectedAnnotationId = null;
    _selectedItem = item;
    if (item.isImageLoaded) {
      _historyStore.touchDecodedLru(item, selectedId: _selectedItem?.id);
    } else {
      unawaited(ensureItemImageLoaded(item));
    }
    _notify();
    _historyStore.scheduleSaveIndex(selectedId: _selectedItem?.id);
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
          _exportCoordinator.invalidatePendingClipboard();
          current.pushUndoSnapshot('${ann.tool.label} 색상 변경');
          current.annotations[idx] = ann.copyWith(color: color);
          _statusMessage = '${ann.tool.label} 주석 색상을 변경했습니다.';
          _historyStore.scheduleSaveIndex(selectedId: _selectedItem?.id);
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
          _exportCoordinator.invalidatePendingClipboard();
          current.pushUndoSnapshot('${ann.tool.label} 굵기 변경');
          current.annotations[idx] = ann.copyWith(strokeWidth: width);
          _statusMessage = '${ann.tool.label} 주석 굵기를 변경했습니다.';
          triggerBlurCopy = ann.tool == AnnotationTool.blur;
          if (triggerBlurCopy) {
            _historyStore.syncSensitiveItemPersistence(
              current,
              selectedIdProvider: () => _selectedItem?.id,
              onUpdated: _notify,
            );
          } else {
            _historyStore.scheduleSaveIndex(selectedId: _selectedItem?.id);
          }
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
    _exportCoordinator.toggleHideWindowDuringCapture(onUpdated: _notify);
  }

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

  Future<void> toggleExportHalfScale() =>
      _exportCoordinator.toggleExportHalfScale(onStatus: _setStatus);

  Future<void> toggleBeautifyExport() =>
      _exportCoordinator.toggleBeautifyExport(onStatus: _setStatus);

  Future<void> loadExportSettings() => _exportCoordinator.loadSettings(
    onStatus: (msg) => _statusMessage = msg,
    onUpdated: _notify,
  );

  @visibleForTesting
  bool addCaptureItem(CaptureItem item) {
    _historyStore.insertFirst(item);
    _selectedItem = item;
    _selectedAnnotationId = null;
    _historyStore.touchDecodedLru(item, selectedId: _selectedItem?.id);
    final trimmed = _historyStore.trim(
      selectedId: _selectedItem?.id,
      onSelectedReplaced: (replacement) => _selectedItem = replacement,
    );
    _historyStore.persistItemAndSaveIndex(
      item,
      selectedIdProvider: () => _selectedItem?.id,
      onUpdated: _notify,
    );
    return trimmed;
  }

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
    _exportCoordinator.invalidatePendingClipboard();

    _isCapturing = true;
    _isCropping = false;
    _cropRect = null;
    _selectedAnnotationId = null;
    _statusMessage = '화면 캡처 진행 중... (ESC 키를 누르면 취소됩니다)';
    _notify();

    try {
      final item = await _captureService.capture(
        mode,
        hideAppWindow: _exportCoordinator.hideWindowDuringCapture,
        halfScale: _exportCoordinator.exportHalfScale,
        beautify: _exportCoordinator.beautifyExport,
      );
      if (_disposed) {
        _historyStore.disposeOrphanCapture(item);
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

      if (item != null) {
        final suffix = await _exportCoordinator.autoSaveIfEnabled(item);
        if (suffix != null && !_disposed) {
          _statusMessage = '$_statusMessage$suffix';
          _notify();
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
        _historyStore.disposeOrphanCapture(item);
        return;
      }
      if (item == null) {
        _setStatus('이미지 파일을 불러올 수 없습니다.');
        return;
      }

      _exportCoordinator.invalidatePendingClipboard();
      _isCropping = false;
      _cropRect = null;
      final trimmed = addCaptureItem(item);
      _setStatus(
        '이미지 열기 완료 (${item.resolutionLabel})'
        '${trimmed ? ' · 보관 한도에 도달해 오래된 항목을 정리했습니다.' : ''}',
      );
    } catch (e) {
      if (!_disposed) {
        _setStatus('이미지 열기 실패: $e');
      }
    } finally {
      _isOpeningFile = false;
    }
  }

  Future<void> importFromClipboard() async {
    if (_isCapturing) return;
    try {
      final bytes = await Pasteboard.image;
      if (_disposed) return;
      if (bytes == null || bytes.isEmpty) {
        _setStatus('클립보드에 붙여넣을 이미지가 없습니다.');
        return;
      }

      final item = await _captureService.createFromBytes(
        bytes,
        prefix: 'paste',
      );
      if (_disposed) {
        _historyStore.disposeOrphanCapture(item);
        return;
      }
      if (item == null) return;

      _exportCoordinator.invalidatePendingClipboard();
      _isCropping = false;
      _cropRect = null;
      final trimmed = addCaptureItem(item);
      _setStatus(
        '클립보드 이미지 붙여넣기 완료 (${item.resolutionLabel})'
        '${trimmed ? ' · 보관 한도에 도달해 오래된 항목을 정리했습니다.' : ''}',
      );
    } catch (e) {
      if (!_disposed) {
        _setStatus('클립보드 이미지 불러오기 실패: $e');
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
    if (annotation.tool == AnnotationTool.redaction ||
        annotation.tool == AnnotationTool.blur) {
      _historyStore.syncSensitiveItemPersistence(
        current,
        selectedIdProvider: () => _selectedItem?.id,
        onUpdated: _notify,
      );
    } else {
      _historyStore.scheduleSaveIndex(selectedId: _selectedItem?.id);
    }

    if (annotation.tool == AnnotationTool.redaction) {
      unawaited(copyToClipboard(reason: ClipboardCopyReason.redaction));
    } else if (annotation.tool == AnnotationTool.blur) {
      unawaited(copyToClipboard(reason: ClipboardCopyReason.blur));
    } else {
      _exportCoordinator.invalidatePendingClipboard();
    }
  }

  void updateAnnotation(AnnotationItem updated) {
    final current = _selectedItem;
    if (current == null) return;
    final idx = current.annotations.indexWhere((a) => a.id == updated.id);
    if (idx == -1) return;
    final previous = current.annotations[idx];
    final touchesSensitive =
        previous.tool == AnnotationTool.redaction ||
        previous.tool == AnnotationTool.blur ||
        updated.tool == AnnotationTool.redaction ||
        updated.tool == AnnotationTool.blur;
    _exportCoordinator.invalidatePendingClipboard();
    current.pushUndoSnapshot('${updated.tool.label} 수정');
    current.annotations[idx] = updated;
    _selectedAnnotationId = updated.id;
    _statusMessage = '${updated.tool.label} 주석을 수정했습니다.';
    _notify();
    if (touchesSensitive) {
      _historyStore.syncSensitiveItemPersistence(
        current,
        selectedIdProvider: () => _selectedItem?.id,
        onUpdated: _notify,
      );
    } else {
      _historyStore.scheduleSaveIndex(selectedId: _selectedItem?.id);
    }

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
    _exportCoordinator.invalidatePendingClipboard();
    current.pushUndoSnapshot('${current.annotations[idx].tool.label} 삭제');
    final removed = current.annotations.removeAt(idx);
    if (_selectedAnnotationId == targetId) {
      _selectedAnnotationId = null;
    }
    _statusMessage = '${removed.tool.label} 주석을 삭제했습니다.';
    _notify();
    if (removed.tool == AnnotationTool.redaction ||
        removed.tool == AnnotationTool.blur) {
      _historyStore.syncSensitiveItemPersistence(
        current,
        selectedIdProvider: () => _selectedItem?.id,
        onUpdated: _notify,
      );
    } else {
      _historyStore.scheduleSaveIndex(selectedId: _selectedItem?.id);
    }
  }

  void undo() {
    final current = _selectedItem;
    if (current == null) return;
    final hadSensitive = current.hasSensitiveAnnotations;
    final previous = current.undo();
    if (previous == null) return;
    _exportCoordinator.invalidatePendingClipboard();
    _syncSelection(current);
    _statusMessage = '실행 취소됨 (${previous.actionLabel})';
    _notify();
    if (hadSensitive || current.hasSensitiveAnnotations) {
      _historyStore.syncSensitiveItemPersistence(
        current,
        selectedIdProvider: () => _selectedItem?.id,
        onUpdated: _notify,
      );
    } else {
      _historyStore.scheduleSaveIndex(selectedId: _selectedItem?.id);
    }
  }

  void redo() {
    final current = _selectedItem;
    if (current == null) return;
    final hadSensitive = current.hasSensitiveAnnotations;
    final next = current.redo();
    if (next == null) return;
    _exportCoordinator.invalidatePendingClipboard();
    _syncSelection(current);
    _statusMessage = '다시 실행됨 (${next.actionLabel})';
    _notify();
    if (hadSensitive || current.hasSensitiveAnnotations) {
      _historyStore.syncSensitiveItemPersistence(
        current,
        selectedIdProvider: () => _selectedItem?.id,
        onUpdated: _notify,
      );
    } else {
      _historyStore.scheduleSaveIndex(selectedId: _selectedItem?.id);
    }
  }

  void clearAnnotations() {
    final current = _selectedItem;
    if (current == null || current.annotations.isEmpty) return;
    final hadSensitive = current.hasSensitiveAnnotations;
    _exportCoordinator.invalidatePendingClipboard();
    current.pushUndoSnapshot('마크업 전체 초기화');
    current.annotations.clear();
    _selectedAnnotationId = null;
    _statusMessage = '모든 마크업 주석을 초기화했습니다.';
    _notify();
    if (hadSensitive) {
      _historyStore.syncSensitiveItemPersistence(
        current,
        selectedIdProvider: () => _selectedItem?.id,
        onUpdated: _notify,
      );
    } else {
      _historyStore.scheduleSaveIndex(selectedId: _selectedItem?.id);
    }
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
    _setStatus('자르기 모드 · 마우스 드래그로 영역을 지정하세요. (Enter: 적용, ESC: 취소)');
  }

  void cancelCrop() {
    if (!_isCropping) return;
    _isCropping = false;
    _cropRect = null;
    _setStatus('자르기가 취소되었습니다.');
  }

  Future<void> applyCrop() async {
    final current = _selectedItem;
    final cropRect = _cropRect;
    if (current == null || cropRect == null || !_isCropping || _isApplyingCrop) {
      return;
    }
    if (cropRect.width < 10 || cropRect.height < 10) {
      _setStatus('자르기 영역이 너무 작습니다 (최소 10x10 px).');
      return;
    }

    _isApplyingCrop = true;
    try {
      final cropped = await _exportService.cropCapture(
        item: current,
        cropRect: cropRect,
      );
      if (_disposed || _selectedItem?.id != current.id) {
        _historyStore.disposeOrphanCapture(cropped);
        return;
      }

      final idx = _historyStore.indexOfId(current.id);
      if (idx == -1) {
        _historyStore.disposeOrphanCapture(cropped);
        return;
      }
      _historyStore.replaceAt(idx, cropped);
      _historyStore.touchDecodedLru(cropped, selectedId: _selectedItem?.id);
      _historyStore.trim(
        selectedId: _selectedItem?.id,
        onSelectedReplaced: (replacement) => _selectedItem = replacement,
      );
      _selectedItem = cropped;
      _selectedAnnotationId = null;
      _isCropping = false;
      _cropRect = null;
      _setStatus('이미지를 잘라냈습니다 (${cropped.resolutionLabel}) · 클립보드에 자동 복사 중...');

      _historyStore.releaseCapture(current);
      _historyStore.persistItemAndSaveIndex(
        cropped,
        selectedIdProvider: () => _selectedItem?.id,
        onUpdated: _notify,
      );
      unawaited(copyToClipboard(reason: ClipboardCopyReason.crop));
    } catch (e) {
      if (!_disposed) {
        _setStatus('자르기 실패: $e');
      }
    } finally {
      _isApplyingCrop = false;
    }
  }

  Future<({String? text, String? emptyMessage, String? errorMessage})>
  extractText() async {
    final current = _selectedItem;
    if (current == null || _isOcrRunning) {
      return (text: null, emptyMessage: null, errorMessage: null);
    }
    _isOcrRunning = true;
    _setStatus('화면 텍스트 인식(OCR) 중...');

    try {
      final text = await _ocrService.recognizeText(current);
      if (_disposed) {
        return (text: null, emptyMessage: null, errorMessage: null);
      }
      if (text == null || text.trim().isEmpty) {
        _setStatus('인식된 텍스트가 없습니다.');
        return (
          text: null,
          emptyMessage: '화면에서 인식된 텍스트가 없습니다.',
          errorMessage: null,
        );
      }

      _setStatus('텍스트를 추출하여 클립보드에 복사했습니다 (${text.length}자).');
      return (text: text, emptyMessage: null, errorMessage: null);
    } catch (e) {
      if (!_disposed) {
        _setStatus('텍스트 추출 실패: $e');
      }
      return (text: null, emptyMessage: null, errorMessage: '텍스트 추출 실패: $e');
    } finally {
      _isOcrRunning = false;
      _notify();
    }
  }

  Future<bool> copyForAgent(String template) {
    final current = _selectedItem;
    if (current == null) return Future<bool>.value(false);
    return _exportCoordinator.copyForAgent(
      current,
      template,
      onStatus: _setStatus,
    );
  }

  Future<bool> copyToClipboard({
    ClipboardCopyReason reason = ClipboardCopyReason.manual,
  }) {
    final current = _selectedItem;
    if (current == null) return Future<bool>.value(false);
    return _exportCoordinator.copyToClipboard(
      current,
      reason: reason,
      isStillSelected: () => !_disposed && _selectedItem == current,
      onStatus: _setStatus,
    );
  }

  Future<void> changeSaveDirectory({bool clear = false}) =>
      _exportCoordinator.changeSaveDirectory(
        clear: clear,
        onStatus: _setStatus,
        onUpdated: _notify,
      );

  Future<void> toggleAutoSave() => _exportCoordinator.toggleAutoSave(
    onStatus: _setStatus,
    onUpdated: _notify,
  );

  Future<String?> saveToFile({bool chooseLocation = false}) {
    final current = _selectedItem;
    if (current == null) return Future<String?>.value(null);
    return _exportCoordinator.saveToFile(
      current,
      chooseLocation: chooseLocation,
      onStatus: _setStatus,
      onUpdated: _notify,
    );
  }

  void deleteCaptureItem(CaptureItem item) {
    _exportCoordinator.invalidatePendingClipboard();
    _isCropping = false;
    _cropRect = null;
    _selectedAnnotationId = null;
    final idx = _historyStore.indexOfId(item.id);
    _historyStore.removeById(item.id);
    if (_selectedItem?.id == item.id) {
      if (_historyStore.isEmpty) {
        _selectedItem = null;
      } else {
        final nextIdx = idx.clamp(0, _historyStore.length - 1);
        _selectedItem = _historyStore[nextIdx];
      }
    }
    _setStatus('캡처 항목을 목록에서 삭제했습니다.');
    _historyStore.releaseCapture(item);
    _historyStore.scheduleSaveIndex(selectedId: _selectedItem?.id);
    final nextSelected = _selectedItem;
    if (nextSelected != null && !nextSelected.isImageLoaded) {
      unawaited(ensureItemImageLoaded(nextSelected));
    }
    unawaited(_exportCoordinator.purgeClipboardFilesForItem(item.id));
  }

  @override
  void dispose() {
    _disposed = true;
    _delayTimer?.cancel();
    _delayTimer = null;
    _exportCoordinator.dispose();
    _historyStore.dispose();
    super.dispose();
  }
}
