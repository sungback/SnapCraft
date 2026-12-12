import 'package:flutter/material.dart';
import 'package:screen_capturer/screen_capturer.dart';

import '../services/agent_template_service.dart';
import '../services/hotkey_service.dart';
import '../theme/app_colors.dart';

enum _SaveAction {
  chooseDirectory,
  clearDirectory,
  toggleAutoSave,
  toggleHalfScale,
  toggleBeautify,
  saveAs,
}

const String _manageTemplatesValue = '__snapcraft_manage_agent_templates__';

/// 상단 툴바 1행: 화면 캡처 버튼, 파일 열기, 단축키/업데이트, OCR, 에이전트 복사, 핀 고정, 클립보드/PNG 저장 액션
class ToolbarActionRow extends StatelessWidget {
  final bool hasActiveCapture;
  final bool isCapturing;
  final ValueChanged<CaptureMode> onTriggerCapture;
  final VoidCallback? onOpenImageFile;
  final VoidCallback onOpenShortcutSettings;
  final VoidCallback onOpenUpdateDialog;
  final String? availableUpdateVersion;
  final VoidCallback? onExtractText;
  final ValueChanged<String>? onCopyForAgent;
  final bool isPinned;
  final VoidCallback? onTogglePin;
  final VoidCallback onCopyClipboard;
  final VoidCallback onSaveFile;
  final String? saveDirectory;
  final bool autoSaveEnabled;
  final bool isExportBusy;
  final VoidCallback onChooseSaveDirectory;
  final VoidCallback onClearSaveDirectory;
  final VoidCallback? onToggleAutoSave;
  final VoidCallback onSaveFileAs;
  final int captureDelaySeconds;
  final bool isCountingDown;
  final VoidCallback? onCycleCaptureDelay;
  final List<AgentPromptTemplate> agentTemplates;
  final VoidCallback? onManageAgentTemplates;
  final bool exportHalfScale;
  final bool beautifyExport;
  final VoidCallback? onToggleExportHalfScale;
  final VoidCallback? onToggleBeautifyExport;

  const ToolbarActionRow({
    super.key,
    required this.hasActiveCapture,
    required this.isCapturing,
    required this.onTriggerCapture,
    this.onOpenImageFile,
    required this.onOpenShortcutSettings,
    required this.onOpenUpdateDialog,
    this.availableUpdateVersion,
    this.onExtractText,
    this.onCopyForAgent,
    this.isPinned = false,
    this.onTogglePin,
    required this.onCopyClipboard,
    required this.onSaveFile,
    required this.saveDirectory,
    required this.autoSaveEnabled,
    required this.isExportBusy,
    required this.onChooseSaveDirectory,
    required this.onClearSaveDirectory,
    this.onToggleAutoSave,
    required this.onSaveFileAs,
    this.captureDelaySeconds = 0,
    this.isCountingDown = false,
    this.onCycleCaptureDelay,
    this.agentTemplates = AgentTemplateService.defaultTemplates,
    this.onManageAgentTemplates,
    this.exportHalfScale = false,
    this.beautifyExport = false,
    this.onToggleExportHalfScale,
    this.onToggleBeautifyExport,
  });

  static const double compactBreakpoint = 1220;

  @override
  Widget build(BuildContext context) {
    final hotkeyService = HotkeyService.instance;

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < compactBreakpoint;
        final gap = compact ? 5.0 : 8.0;
        final groupGap = compact ? 6.0 : 12.0;

        return Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          runSpacing: 8,
          children: [
            _buildCaptureButton(
              icon: Icons.crop_free_rounded,
              label: '영역 캡처',
              shortcut: hotkeyService.formatHotKey(CaptureMode.region),
              primary: true,
              compact: compact,
              onPressed: isCapturing || isCountingDown
                  ? null
                  : () => onTriggerCapture(CaptureMode.region),
            ),
            SizedBox(width: gap),
            _buildCaptureButton(
              icon: Icons.fullscreen_rounded,
              label: '전체 화면',
              shortcut: hotkeyService.formatHotKey(CaptureMode.screen),
              compact: compact,
              onPressed: isCapturing || isCountingDown
                  ? null
                  : () => onTriggerCapture(CaptureMode.screen),
            ),
            SizedBox(width: gap),
            _buildCaptureButton(
              icon: Icons.web_asset_rounded,
              label: '창 캡처',
              shortcut: hotkeyService.formatHotKey(CaptureMode.window),
              compact: compact,
              onPressed: isCapturing || isCountingDown
                  ? null
                  : () => onTriggerCapture(CaptureMode.window),
            ),
            if (onCycleCaptureDelay != null) ...[
              SizedBox(width: compact ? 4 : 6),
              _buildDelayButton(compact: compact),
            ],
            SizedBox(width: compact ? 4 : 6),
            Tooltip(
              message: '이미지 파일 열기 (Cmd/Ctrl + O)',
              child: IconButton(
                onPressed: isCapturing ? null : onOpenImageFile,
                icon: const Icon(Icons.folder_open_rounded, size: 20),
                color: Colors.white70,
                style: IconButton.styleFrom(
                  backgroundColor: AppColors.control,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
            ),
            SizedBox(width: compact ? 4 : 6),
            Tooltip(
              message: '글로벌 단축키 설정',
              child: IconButton(
                onPressed: onOpenShortcutSettings,
                icon: const Icon(Icons.keyboard_alt_outlined, size: 20),
                color: Colors.white70,
                style: IconButton.styleFrom(
                  backgroundColor: AppColors.control,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
            ),
            SizedBox(width: compact ? 4 : 6),
            _buildUpdateButton(),
            SizedBox(width: groupGap),
            Tooltip(
              message: '화면 텍스트 추출 (로컬 OCR)',
              child: FilledButton.tonalIcon(
                onPressed: hasActiveCapture ? onExtractText : null,
                icon: const Icon(Icons.document_scanner_rounded, size: 17),
                label: const Text('텍스트 추출'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.control,
                  foregroundColor: AppColors.accent,
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? 10 : 12,
                    vertical: 12,
                  ),
                ),
              ),
            ),
            SizedBox(width: gap),
            _buildAgentCopyMenu(compact: compact),
            SizedBox(width: gap),
            _buildPinButton(),
            SizedBox(width: gap),
            FilledButton.tonalIcon(
              onPressed: hasActiveCapture ? onCopyClipboard : null,
              icon: const Icon(Icons.copy_rounded, size: 17),
              label: const Text('클립보드 복사'),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF2B3040),
                foregroundColor: Colors.white,
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 11 : 14,
                  vertical: 12,
                ),
              ),
            ),
            SizedBox(width: gap),
            FilledButton.icon(
              onPressed: hasActiveCapture && !isExportBusy ? onSaveFile : null,
              icon: const Icon(Icons.download_rounded, size: 18),
              label: const Text('PNG 저장'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 12 : 16,
                  vertical: 12,
                ),
              ),
            ),
            _buildSaveOptionsMenu(),
          ],
        );
      },
    );
  }

  /// 새 버전이 감지되면 초록색 업데이트 배지 버튼을, 평소에는 버전/업데이트 확인 아이콘 버튼을 표시합니다.
  Widget _buildUpdateButton() {
    if (availableUpdateVersion != null) {
      return FilledButton.tonalIcon(
        onPressed: onOpenUpdateDialog,
        icon: const Icon(
          Icons.system_update_alt_rounded,
          size: 16,
          color: Color(0xFF34D399),
        ),
        label: Text(
          'v$availableUpdateVersion 업데이트',
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: Color(0xFF6EE7B7),
          ),
        ),
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFF10B981).withValues(alpha: 0.16),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(
              color: const Color(0xFF10B981).withValues(alpha: 0.45),
            ),
          ),
        ),
      );
    }

    return Tooltip(
      message: '버전 및 업데이트 확인',
      child: IconButton(
        onPressed: onOpenUpdateDialog,
        icon: const Icon(Icons.system_update_alt_rounded, size: 20),
        color: Colors.white70,
        style: IconButton.styleFrom(
          backgroundColor: const Color(0xFF282B36),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
    );
  }

  Widget _buildDelayButton({required bool compact}) {
    final active = captureDelaySeconds > 0;
    return Tooltip(
      message: active
          ? '지연 캡처: $captureDelaySeconds초 (클릭하여 변경)'
          : '지연 캡처 타이머 (0s / 3s / 5s)',
      child: InkWell(
        onTap: isCapturing || isCountingDown ? null : onCycleCaptureDelay,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 7 : 9,
            vertical: 9,
          ),
          decoration: BoxDecoration(
            color: active
                ? const Color(0xFF3B82F6).withValues(alpha: 0.22)
                : AppColors.control,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: active ? const Color(0xFF60A5FA) : Colors.transparent,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.timer_outlined,
                size: 17,
                color: active ? const Color(0xFF60A5FA) : Colors.white70,
              ),
              if (active) ...[
                const SizedBox(width: 3),
                Text(
                  '${captureDelaySeconds}s',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF93C5FD),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAgentCopyMenu({required bool compact}) {
    return PopupMenuButton<String>(
      tooltip: '에이전트용 템플릿 복사 (AI 프롬프트)',
      enabled: hasActiveCapture || onManageAgentTemplates != null,
      onSelected: (value) {
        if (value == _manageTemplatesValue) {
          onManageAgentTemplates?.call();
        } else if (hasActiveCapture) {
          onCopyForAgent?.call(value);
        }
      },
      itemBuilder: (_) => [
        for (final tpl in agentTemplates)
          PopupMenuItem(
            value: tpl.template,
            enabled: hasActiveCapture,
            child: Text(tpl.name),
          ),
        if (onManageAgentTemplates != null) ...const [
          PopupMenuDivider(),
          PopupMenuItem(
            value: _manageTemplatesValue,
            child: Row(
              children: [
                Icon(Icons.tune_rounded, size: 16),
                SizedBox(width: 8),
                Text('템플릿 관리…'),
              ],
            ),
          ),
        ],
      ],
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 9 : 11,
          vertical: 10,
        ),
        decoration: BoxDecoration(
          color: const Color(0xFF282B36),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFF383C4A)),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.smart_toy_outlined, size: 17, color: Color(0xFF34D399)),
            SizedBox(width: 6),
            Text(
              '에이전트 복사',
              style: TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            Icon(Icons.arrow_drop_down_rounded, size: 18, color: Colors.white70),
          ],
        ),
      ),
    );
  }

  Widget _buildPinButton() {
    return Tooltip(
      message: isPinned ? '화면 핀 고정 해제' : '화면 최상단 핀 고정 (Always-on-Top)',
      child: IconButton(
        onPressed: hasActiveCapture ? onTogglePin : null,
        icon: Icon(
          isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
          size: 19,
        ),
        color: isPinned ? const Color(0xFF60A5FA) : Colors.white70,
        style: IconButton.styleFrom(
          backgroundColor: isPinned
              ? const Color(0xFF3B82F6).withValues(alpha: 0.25)
              : const Color(0xFF282B36),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: isPinned
                ? const BorderSide(color: Color(0xFF60A5FA), width: 1.2)
                : BorderSide.none,
          ),
        ),
      ),
    );
  }

  /// PNG 저장 버튼 옆 드롭다운: 저장 폴더 지정/변경/해제, 캡처 시 자동 저장, 다른 위치에 저장 메뉴를 제공합니다.
  Widget _buildSaveOptionsMenu() {
    return PopupMenuButton<_SaveAction>(
      tooltip: autoSaveEnabled ? 'PNG 저장 옵션 (자동 저장 켜짐)' : 'PNG 저장 옵션',
      enabled: !isExportBusy,
      icon: Icon(
        Icons.arrow_drop_down_rounded,
        color: autoSaveEnabled ? const Color(0xFF34D399) : null,
      ),
      onSelected: (action) {
        switch (action) {
          case _SaveAction.chooseDirectory:
            onChooseSaveDirectory();
          case _SaveAction.clearDirectory:
            onClearSaveDirectory();
          case _SaveAction.toggleAutoSave:
            onToggleAutoSave?.call();
          case _SaveAction.toggleHalfScale:
            onToggleExportHalfScale?.call();
          case _SaveAction.toggleBeautify:
            onToggleBeautifyExport?.call();
          case _SaveAction.saveAs:
            onSaveFileAs();
        }
      },
      itemBuilder: (_) => [
        if (saveDirectory != null)
          PopupMenuItem<_SaveAction>(
            enabled: false,
            child: Tooltip(
              message: saveDirectory!,
              child: Text(
                saveDirectory!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        PopupMenuItem(
          value: _SaveAction.chooseDirectory,
          child: Text(saveDirectory == null ? '저장 폴더 지정…' : '저장 폴더 변경…'),
        ),
        PopupMenuItem(
          value: _SaveAction.clearDirectory,
          enabled: saveDirectory != null,
          child: const Text('저장 폴더 지정 해제'),
        ),
        CheckedPopupMenuItem<_SaveAction>(
          value: _SaveAction.toggleAutoSave,
          checked: autoSaveEnabled,
          child: const Text('캡처 시 자동 저장'),
        ),
        if (onToggleExportHalfScale != null)
          CheckedPopupMenuItem<_SaveAction>(
            value: _SaveAction.toggleHalfScale,
            checked: exportHalfScale,
            child: const Text('Retina 1x(50%) 축소 내보내기'),
          ),
        if (onToggleBeautifyExport != null)
          CheckedPopupMenuItem<_SaveAction>(
            value: _SaveAction.toggleBeautify,
            checked: beautifyExport,
            child: const Text('배경 패딩·그림자 꾸미기'),
          ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: _SaveAction.saveAs,
          enabled: hasActiveCapture,
          child: const Text('다른 위치에 저장…'),
        ),
      ],
    );
  }

  Widget _buildCaptureButton({
    required IconData icon,
    required String label,
    required String shortcut,
    required VoidCallback? onPressed,
    required bool compact,
    bool primary = false,
  }) {
    return Tooltip(
      message: shortcut.isEmpty ? label : '$label ($shortcut)',
      child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: primary
              ? const Color(0xFF4F46E5)
              : const Color(0xFF282C37),
          foregroundColor: Colors.white,
          elevation: 0,
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 10 : 12,
            vertical: 10,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(
              color: primary
                  ? const Color(0xFF6366F1)
                  : const Color(0xFF363B49),
            ),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17),
            const SizedBox(width: 7),
            Text(
              label,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
            if (!compact && shortcut.isNotEmpty) ...[
              const SizedBox(width: 7),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black26,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  shortcut,
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: Colors.white70,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
