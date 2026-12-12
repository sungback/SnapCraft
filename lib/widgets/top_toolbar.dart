import 'package:flutter/material.dart';
import 'package:screen_capturer/screen_capturer.dart';

import '../models/annotation.dart';
import '../services/agent_template_service.dart';
import '../theme/app_colors.dart';
import 'toolbar_action_row.dart';
import 'toolbar_markup_row.dart';

/// 앱 상단 2단 툴바:
/// 윗줄(`ToolbarActionRow`)은 캡처·OCR·내보내기·설정을, 아랫줄(`ToolbarMarkupRow`)은 마크업 도구·색상·굵기·Undo/Redo를 담당합니다.
class TopToolbar extends StatelessWidget {
  final bool hasActiveCapture;
  final bool isCapturing;
  final AnnotationTool selectedTool;
  final Color selectedColor;
  final double strokeWidth;
  final bool canUndo;
  final bool canRedo;
  final bool? canClear;
  final ValueChanged<CaptureMode> onTriggerCapture;
  final ValueChanged<AnnotationTool> onSelectTool;
  final ValueChanged<Color> onSelectColor;
  final ValueChanged<double> onSelectStrokeWidth;
  final VoidCallback onUndo;
  final VoidCallback onRedo;
  final VoidCallback onClearAnnotations;
  final VoidCallback onCopyClipboard;
  final VoidCallback onSaveFile;
  final String? saveDirectory;
  final bool autoSaveEnabled;
  final bool isExportBusy;
  final VoidCallback onChooseSaveDirectory;
  final VoidCallback onClearSaveDirectory;
  final VoidCallback? onToggleAutoSave;
  final VoidCallback onSaveFileAs;
  final VoidCallback onOpenShortcutSettings;
  final VoidCallback onOpenUpdateDialog;
  final String? availableUpdateVersion;
  final bool isCropping;
  final VoidCallback? onToggleCrop;
  final VoidCallback? onExtractText;
  final ValueChanged<String>? onCopyForAgent;
  final bool isPinned;
  final VoidCallback? onTogglePin;
  final VoidCallback? onOpenImageFile;
  final bool hasSelectedAnnotation;
  final VoidCallback? onDeleteSelectedAnnotation;
  final int captureDelaySeconds;
  final bool isCountingDown;
  final VoidCallback? onCycleCaptureDelay;
  final List<AgentPromptTemplate> agentTemplates;
  final VoidCallback? onManageAgentTemplates;
  final bool exportHalfScale;
  final bool beautifyExport;
  final VoidCallback? onToggleExportHalfScale;
  final VoidCallback? onToggleBeautifyExport;

  const TopToolbar({
    super.key,
    required this.hasActiveCapture,
    required this.isCapturing,
    required this.selectedTool,
    required this.selectedColor,
    required this.strokeWidth,
    required this.canUndo,
    required this.canRedo,
    this.canClear,
    required this.onTriggerCapture,
    required this.onSelectTool,
    required this.onSelectColor,
    required this.onSelectStrokeWidth,
    required this.onUndo,
    required this.onRedo,
    required this.onClearAnnotations,
    required this.onCopyClipboard,
    required this.onSaveFile,
    required this.saveDirectory,
    this.autoSaveEnabled = false,
    required this.isExportBusy,
    required this.onChooseSaveDirectory,
    required this.onClearSaveDirectory,
    this.onToggleAutoSave,
    required this.onSaveFileAs,
    required this.onOpenShortcutSettings,
    required this.onOpenUpdateDialog,
    this.availableUpdateVersion,
    this.isCropping = false,
    this.onToggleCrop,
    this.onExtractText,
    this.onCopyForAgent,
    this.isPinned = false,
    this.onTogglePin,
    this.onOpenImageFile,
    this.hasSelectedAnnotation = false,
    this.onDeleteSelectedAnnotation,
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

  static const List<Color> paletteColors = annotationPaletteColors;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ToolbarActionRow(
            hasActiveCapture: hasActiveCapture,
            isCapturing: isCapturing,
            onTriggerCapture: onTriggerCapture,
            onOpenImageFile: onOpenImageFile,
            onOpenShortcutSettings: onOpenShortcutSettings,
            onOpenUpdateDialog: onOpenUpdateDialog,
            availableUpdateVersion: availableUpdateVersion,
            onExtractText: onExtractText,
            onCopyForAgent: onCopyForAgent,
            isPinned: isPinned,
            onTogglePin: onTogglePin,
            onCopyClipboard: onCopyClipboard,
            onSaveFile: onSaveFile,
            saveDirectory: saveDirectory,
            autoSaveEnabled: autoSaveEnabled,
            isExportBusy: isExportBusy,
            onChooseSaveDirectory: onChooseSaveDirectory,
            onClearSaveDirectory: onClearSaveDirectory,
            onToggleAutoSave: onToggleAutoSave,
            onSaveFileAs: onSaveFileAs,
            captureDelaySeconds: captureDelaySeconds,
            isCountingDown: isCountingDown,
            onCycleCaptureDelay: onCycleCaptureDelay,
            agentTemplates: agentTemplates,
            onManageAgentTemplates: onManageAgentTemplates,
            exportHalfScale: exportHalfScale,
            beautifyExport: beautifyExport,
            onToggleExportHalfScale: onToggleExportHalfScale,
            onToggleBeautifyExport: onToggleBeautifyExport,
          ),
          const SizedBox(height: 10),
          ToolbarMarkupRow(
            hasActiveCapture: hasActiveCapture,
            selectedTool: selectedTool,
            selectedColor: selectedColor,
            strokeWidth: strokeWidth,
            paletteColors: paletteColors,
            canUndo: canUndo,
            canRedo: canRedo,
            canClear: canClear,
            isCropping: isCropping,
            hasSelectedAnnotation: hasSelectedAnnotation,
            onSelectTool: onSelectTool,
            onSelectColor: onSelectColor,
            onSelectStrokeWidth: onSelectStrokeWidth,
            onToggleCrop: onToggleCrop,
            onUndo: onUndo,
            onRedo: onRedo,
            onDeleteSelectedAnnotation: onDeleteSelectedAnnotation,
            onClearAnnotations: onClearAnnotations,
          ),
        ],
      ),
    );
  }
}
