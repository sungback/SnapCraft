import 'package:flutter/material.dart';
import 'package:screen_capturer/screen_capturer.dart';

import '../models/annotation.dart';
import 'toolbar_action_row.dart';
import 'toolbar_markup_row.dart';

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
  });

  static const List<Color> paletteColors = [
    Color(0xFFFF3B30), // Red
    Color(0xFFFF9500), // Orange
    Color(0xFFFFCC00), // Yellow
    Color(0xFF34C759), // Green
    Color(0xFF00C7BE), // Teal
    Color(0xFF007AFF), // Blue
    Color(0xFFAF52DE), // Purple
    Color(0xFFFFFFFF), // White
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF1E2028),
        border: Border(bottom: BorderSide(color: Color(0xFF2E323E), width: 1)),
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
