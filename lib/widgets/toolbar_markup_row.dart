import 'package:flutter/material.dart';

import '../models/annotation.dart';
import '../theme/app_colors.dart';

/// 상단 툴바 2행: 마크업 도구 선택, 자르기 토글, 8색 팔레트, 선 굵기(세밀/보통/굵게), Undo/Redo/삭제/전체 지우기
class ToolbarMarkupRow extends StatelessWidget {
  final bool hasActiveCapture;
  final AnnotationTool selectedTool;
  final Color selectedColor;
  final double strokeWidth;
  final List<Color> paletteColors;
  final bool canUndo;
  final bool canRedo;
  final bool? canClear;
  final bool isCropping;
  final bool hasSelectedAnnotation;
  final ValueChanged<AnnotationTool> onSelectTool;
  final ValueChanged<Color> onSelectColor;
  final ValueChanged<double> onSelectStrokeWidth;
  final VoidCallback? onToggleCrop;
  final VoidCallback onUndo;
  final VoidCallback onRedo;
  final VoidCallback? onDeleteSelectedAnnotation;
  final VoidCallback onClearAnnotations;

  const ToolbarMarkupRow({
    super.key,
    required this.hasActiveCapture,
    required this.selectedTool,
    required this.selectedColor,
    required this.strokeWidth,
    required this.paletteColors,
    required this.canUndo,
    required this.canRedo,
    this.canClear,
    required this.isCropping,
    required this.hasSelectedAnnotation,
    required this.onSelectTool,
    required this.onSelectColor,
    required this.onSelectStrokeWidth,
    this.onToggleCrop,
    required this.onUndo,
    required this.onRedo,
    this.onDeleteSelectedAnnotation,
    required this.onClearAnnotations,
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _buildToolChip(tool: AnnotationTool.select, icon: Icons.near_me_rounded),
          _buildToolChip(tool: AnnotationTool.pen, icon: Icons.edit_rounded),
          _buildToolChip(
            tool: AnnotationTool.highlighter,
            icon: Icons.border_color_rounded,
          ),
          _buildToolChip(
            tool: AnnotationTool.rectangle,
            icon: Icons.crop_din_rounded,
          ),
          _buildToolChip(
            tool: AnnotationTool.arrow,
            icon: Icons.north_east_rounded,
          ),
          _buildToolChip(tool: AnnotationTool.text, icon: Icons.title_rounded),
          _buildToolChip(
            tool: AnnotationTool.stepCounter,
            icon: Icons.format_list_numbered_rounded,
          ),
          _buildToolChip(
            tool: AnnotationTool.redaction,
            icon: Icons.shield_rounded,
          ),
          _buildToolChip(
            tool: AnnotationTool.blur,
            icon: Icons.blur_on_rounded,
          ),
          _buildCropButton(),
          _buildVerticalDivider(),
          for (final color in paletteColors)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: InkWell(
                onTap: () => onSelectColor(color),
                borderRadius: BorderRadius.circular(14),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  width: selectedColor == color ? 24 : 20,
                  height: selectedColor == color ? 24 : 20,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: selectedColor == color
                          ? Colors.white
                          : Colors.white24,
                      width: selectedColor == color ? 2.5 : 1,
                    ),
                    boxShadow: selectedColor == color
                        ? [
                            BoxShadow(
                              color: color.withValues(alpha: 0.55),
                              blurRadius: 6,
                            ),
                          ]
                        : null,
                  ),
                ),
              ),
            ),
          _buildVerticalDivider(),
          _buildStrokeOption(label: '세밀', widthValue: 3.0),
          const SizedBox(width: 4),
          _buildStrokeOption(label: '보통', widthValue: 5.0),
          const SizedBox(width: 4),
          _buildStrokeOption(label: '굵게', widthValue: 9.0),
          _buildVerticalDivider(),
          IconButton(
            onPressed: hasActiveCapture && canUndo ? onUndo : null,
            tooltip: '실행 취소 (Cmd/Ctrl + Z)',
            icon: const Icon(Icons.undo_rounded, size: 19),
          ),
          IconButton(
            onPressed: hasActiveCapture && canRedo ? onRedo : null,
            tooltip: '다시 실행 (Cmd/Ctrl + Shift + Z)',
            icon: const Icon(Icons.redo_rounded, size: 19),
          ),
          if (onDeleteSelectedAnnotation != null)
            IconButton(
              onPressed: hasActiveCapture && hasSelectedAnnotation
                  ? onDeleteSelectedAnnotation
                  : null,
              tooltip: '선택한 주석 삭제 (Delete)',
              icon: const Icon(Icons.backspace_outlined, size: 18),
            ),
          IconButton(
            onPressed: hasActiveCapture && (canClear ?? canUndo)
                ? onClearAnnotations
                : null,
            tooltip: '마크업 모두 지우기',
            icon: const Icon(Icons.delete_sweep_outlined, size: 20),
          ),
        ],
      ),
    );
  }

  Widget _buildToolChip({
    required AnnotationTool tool,
    required IconData icon,
  }) {
    final isSelected = selectedTool == tool;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Tooltip(
        message: '${tool.label} (${tool.tooltip})',
        child: InkWell(
          onTap: () => onSelectTool(tool),
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: isSelected
                  ? AppColors.primary.withValues(alpha: 0.22)
                  : AppColors.chip,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isSelected
                    ? AppColors.accent
                    : AppColors.borderSubtle,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: isSelected ? const Color(0xFF60A5FA) : Colors.white70,
                ),
                const SizedBox(width: 5),
                Text(
                  tool.label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                    color: isSelected ? Colors.white : Colors.white70,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCropButton() {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Tooltip(
        message: isCropping ? '자르기 취소 (ESC)' : '이미지 자르기 (Crop)',
        child: InkWell(
          onTap: hasActiveCapture ? onToggleCrop : null,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: isCropping
                  ? const Color(0xFF3B82F6).withValues(alpha: 0.3)
                  : const Color(0xFF262934),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isCropping
                    ? const Color(0xFF60A5FA)
                    : const Color(0xFF323644),
                width: isCropping ? 1.5 : 1.0,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.crop_rounded,
                  size: 16,
                  color: isCropping
                      ? const Color(0xFF60A5FA)
                      : (hasActiveCapture ? Colors.white70 : Colors.white24),
                ),
                const SizedBox(width: 5),
                Text(
                  '자르기',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: isCropping ? FontWeight.w600 : FontWeight.w400,
                    color: isCropping
                        ? Colors.white
                        : (hasActiveCapture ? Colors.white70 : Colors.white24),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStrokeOption({
    required String label,
    required double widthValue,
  }) {
    final isSelected = (strokeWidth - widthValue).abs() < 0.5;
    return InkWell(
      onTap: () => onSelectStrokeWidth(widthValue),
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: isSelected
              ? Colors.white.withValues(alpha: 0.14)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: isSelected ? Colors.white38 : Colors.white12,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            color: isSelected ? Colors.white : Colors.white60,
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
          ),
        ),
      ),
    );
  }

  Widget _buildVerticalDivider() {
    return Container(
      height: 22,
      width: 1,
      margin: const EdgeInsets.symmetric(horizontal: 10),
      color: AppColors.borderSubtle,
    );
  }
}
