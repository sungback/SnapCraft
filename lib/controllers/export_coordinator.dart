import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';

import '../models/capture_item.dart';
import '../services/export_service.dart';
import '../services/export_settings_service.dart';

/// 클립보드 복사 요청 사유
enum ClipboardCopyReason { manual, redaction, blur, crop }

/// 내보내기 설정(저장 폴더/자동 저장/1x 축소/배경 꾸미기/창 자동 숨김),
/// 클립보드 복사 세대 관리, 에이전트 프롬프트 복사, PNG 저장을 전담합니다.
class ExportCoordinator {
  ExportCoordinator({
    required this._exportSettings,
    required this._exportService,
  });

  final ExportSettingsService _exportSettings;
  final ExportService _exportService;

  int _clipboardRequest = 0;
  bool _exportSettingsLoading = true;
  bool _exportBusy = false;
  bool _hideWindowDuringCapture = true;
  bool _disposed = false;

  String? get saveDirectory => _exportSettings.directory;
  bool get autoSaveEnabled => _exportSettings.autoSave;
  bool get exportHalfScale => _exportSettings.exportHalfScale;
  bool get beautifyExport => _exportSettings.beautifyExport;
  bool get isExportBusy => _exportSettingsLoading || _exportBusy;
  bool get hideWindowDuringCapture => _hideWindowDuringCapture;

  void invalidatePendingClipboard() {
    _clipboardRequest++;
  }

  Future<void> purgeClipboardFilesForItem(String itemId) {
    return _exportService.purgeClipboardFilesForItem(itemId);
  }

  Future<void> loadSettings({
    required void Function(String) onStatus,
    required VoidCallback onUpdated,
  }) async {
    try {
      await _exportSettings.load();
      _hideWindowDuringCapture = _exportSettings.hideWindowDuringCapture;
    } catch (e) {
      onStatus('저장 폴더 설정을 불러오지 못했습니다: $e');
    } finally {
      _exportSettingsLoading = false;
      onUpdated();
    }
  }

  void toggleHideWindowDuringCapture({required VoidCallback onUpdated}) {
    _hideWindowDuringCapture = !_hideWindowDuringCapture;
    onUpdated();
    unawaited(
      _exportSettings
          .setHideWindowDuringCapture(_hideWindowDuringCapture)
          .catchError((_) {}),
    );
  }

  Future<void> toggleExportHalfScale({
    required void Function(String) onStatus,
  }) async {
    if (_exportSettingsLoading || _exportBusy) return;
    final next = !_exportSettings.exportHalfScale;
    try {
      await _exportSettings.setExportHalfScale(next);
      if (_disposed) return;
      onStatus(
        next ? 'Retina 1x(50%) 축소 내보내기가 켜졌습니다.' : '원본 해상도 내보내기로 복원되었습니다.',
      );
    } catch (e) {
      if (!_disposed) {
        onStatus('1x 축소 설정 실패: $e');
      }
    }
  }

  Future<void> toggleBeautifyExport({
    required void Function(String) onStatus,
  }) async {
    if (_exportSettingsLoading || _exportBusy) return;
    final next = !_exportSettings.beautifyExport;
    try {
      await _exportSettings.setBeautifyExport(next);
      if (_disposed) return;
      onStatus(next ? '내보내기 배경 패딩·그림자 꾸미기가 켜졌습니다.' : '내보내기 배경 꾸미기가 꺼졌습니다.');
    } catch (e) {
      if (!_disposed) {
        onStatus('배경 꾸미기 설정 실패: $e');
      }
    }
  }

  Future<void> changeSaveDirectory({
    bool clear = false,
    required void Function(String) onStatus,
    required VoidCallback onUpdated,
  }) async {
    if (_exportSettingsLoading || _exportBusy) return;
    _exportBusy = true;
    onUpdated();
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
      onStatus(
        directory == null
            ? (hadAutoSave
                  ? '저장 폴더 지정을 해제하고 자동 저장을 껐습니다.'
                  : '저장 폴더 지정을 해제했습니다.')
            : 'PNG 저장 폴더: $directory',
      );
    } catch (e) {
      if (!_disposed) {
        onStatus('저장 폴더 설정 실패: $e');
      }
    } finally {
      _exportBusy = false;
      onUpdated();
    }
  }

  Future<void> toggleAutoSave({
    required void Function(String) onStatus,
    required VoidCallback onUpdated,
  }) async {
    if (_exportSettingsLoading || _exportBusy) return;
    _exportBusy = true;
    onUpdated();
    try {
      if (_exportSettings.autoSave) {
        await _exportSettings.setAutoSave(false);
        if (_disposed) return;
        onStatus('캡처 시 자동 저장을 껐습니다.');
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
        onStatus('캡처 시 자동 저장 켜짐: ${_exportSettings.directory}');
      }
    } catch (e) {
      if (!_disposed) {
        onStatus('자동 저장 설정 실패: $e');
      }
    } finally {
      _exportBusy = false;
      onUpdated();
    }
  }

  Future<bool> copyForAgent(
    CaptureItem item,
    String template, {
    required bool Function() isStillSelected,
    required void Function(String) onStatus,
  }) async {
    final request = ++_clipboardRequest;
    bool isCurrent() =>
        !_disposed && request == _clipboardRequest && isStillSelected();
    try {
      final text = await _exportService.copyForAgent(
        item,
        template: template,
        shouldCopy: isCurrent,
        halfScale: _exportSettings.exportHalfScale,
        beautify: _exportSettings.beautifyExport,
      );
      if (!isCurrent() || text == null) return false;
      onStatus('에이전트용 프롬프트가 클립보드에 복사되었습니다.');
      return true;
    } catch (e) {
      if (isCurrent()) {
        onStatus('에이전트 복사 실패: $e');
      }
      return false;
    }
  }

  Future<bool> copyToClipboard(
    CaptureItem item, {
    required ClipboardCopyReason reason,
    required bool Function() isStillSelected,
    required void Function(String) onStatus,
  }) async {
    final request = ++_clipboardRequest;
    bool isCurrent() =>
        !_disposed && request == _clipboardRequest && isStillSelected();

    onStatus(switch (reason) {
      ClipboardCopyReason.redaction => '보안 가림 이미지를 클립보드에 자동 복사 중...',
      ClipboardCopyReason.blur => '블러 이미지를 클립보드에 자동 복사 중...',
      ClipboardCopyReason.crop => '잘라낸 이미지를 클립보드에 자동 복사 중...',
      ClipboardCopyReason.manual => '클립보드에 이미지 복사 중...',
    });

    final ok = await _exportService.copyToClipboard(
      item,
      shouldCopy: isCurrent,
      halfScale: _exportSettings.exportHalfScale,
      beautify: _exportSettings.beautifyExport,
    );
    if (!isCurrent()) return false;

    onStatus(switch (reason) {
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
    });
    return ok;
  }

  Future<String?> saveToFile(
    CaptureItem item, {
    bool chooseLocation = false,
    required void Function(String) onStatus,
    required VoidCallback onUpdated,
  }) async {
    if (_exportSettingsLoading || _exportBusy) return null;
    final directory = chooseLocation ? null : _exportSettings.directory;
    _exportBusy = true;
    onUpdated();

    try {
      final savedPath = await _exportService.saveToFile(
        item,
        directory: directory,
        halfScale: _exportSettings.exportHalfScale,
        beautify: _exportSettings.beautifyExport,
      );
      if (_disposed || savedPath == null) return null;

      onStatus('파일 저장 완료: $savedPath');
      return savedPath;
    } catch (e) {
      if (!_disposed) {
        onStatus('파일 저장 실패: $e · PNG 저장 옵션에서 폴더를 변경하거나 다른 위치에 저장하세요.');
      }
      return null;
    } finally {
      _exportBusy = false;
      onUpdated();
    }
  }

  /// 캡처 직후 자동 저장이 켜져 있으면 저장을 실행하고 상태 접미사를 반환합니다.
  Future<String?> autoSaveIfEnabled(CaptureItem item) async {
    if (!_exportSettings.autoSave || _exportSettings.directory == null) {
      return null;
    }
    try {
      final savedPath = await _exportService.saveToFile(
        item,
        directory: _exportSettings.directory!,
        halfScale: _exportSettings.exportHalfScale,
        beautify: _exportSettings.beautifyExport,
      );
      if (_disposed || savedPath == null) return null;
      return ' · 자동 저장 완료: $savedPath';
    } catch (saveError) {
      if (_disposed) return null;
      return ' · 자동 저장 실패: $saveError';
    }
  }

  void dispose() {
    _disposed = true;
    _clipboardRequest++;
  }
}
