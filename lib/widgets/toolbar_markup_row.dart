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

  static const double compactBreakpoint = 1340;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < compactBreakpoint;
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _buildToolChip(
                tool: AnnotationTool.select,
                icon: Icons.near_me_rounded,
                compact: compact,
              ),
              _buildToolChip(
                tool: AnnotationTool.pen,
                icon: Icons.edit_rounded,
                compact: compact,
              ),
              _buildToolChip(
                tool: AnnotationTool.highlighter,
                icon: Icons.border_color_rounded,
                compact: compact,
              ),
              _buildToolChip(
                tool: AnnotationTool.rectangle,
                icon: Icons.crop_din_rounded,
                compact: compact,
              ),
              _buildToolChip(
                tool: AnnotationTool.ellipse,
                icon: Icons.circle_outlined,
                compact: compact,
              ),
              _buildToolChip(
                tool: AnnotationTool.arrow,
                icon: Icons.north_east_rounded,
                compact: compact,
              ),
              _buildToolChip(
                tool: AnnotationTool.text,
                icon: Icons.title_rounded,
                compact: compact,
              ),
              _buildToolChip(
                tool: AnnotationTool.stepCounter,
                icon: Icons.format_list_numbered_rounded,
                compact: compact,
              ),
              _buildToolChip(
                tool: AnnotationTool.redaction,
                icon: Icons.shield_rounded,
                compact: compact,
              ),
              _buildToolChip(
                tool: AnnotationTool.blur,
                icon: Icons.blur_on_rounded,
                compact: compact,
              ),
              _buildCropButton(compact: compact),
              _buildVerticalDivider(compact: compact),
              for (final color in paletteColors)
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: compact ? 1.5 : 3),
                  child: InkWell(
                    onTap: () => onSelectColor(color),
                    borderRadius: BorderRadius.circular(14),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      width: selectedColor == color
                          ? (compact ? 20 : 24)
                          : (compact ? 17 : 20),
                      height: selectedColor == color
                          ? (compact ? 20 : 24)
                          : (compact ? 17 : 20),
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
              _buildVerticalDivider(compact: compact),
              _buildStrokeOption(
                label: '세밀',
                widthValue: 3.0,
                compact: compact,
              ),
              SizedBox(width: compact ? 3 : 4),
              _buildStrokeOption(
                label: '보통',
                widthValue: 5.0,
                compact: compact,
              ),
              SizedBox(width: compact ? 3 : 4),
              _buildStrokeOption(
                label: '굵게',
                widthValue: 9.0,
                compact: compact,
              ),
              _buildVerticalDivider(compact: compact),
              _buildActionIconButton(
                onPressed: hasActiveCapture && canUndo ? onUndo : null,
                tooltip: '실행 취소 (Cmd/Ctrl + Z)',
                icon: Icons.undo_rounded,
                size: 19,
                compact: compact,
              ),
              _buildActionIconButton(
                onPressed: hasActiveCapture && canRedo ? onRedo : null,
                tooltip: '다시 실행 (Cmd/Ctrl + Shift + Z)',
                icon: Icons.redo_rounded,
                size: 19,
                compact: compact,
              ),
              if (onDeleteSelectedAnnotation != null)
                _buildActionIconButton(
                  onPressed: hasActiveCapture && hasSelectedAnnotation
                      ? onDeleteSelectedAnnotation
                      : null,
                  tooltip: '선택한 주석 삭제 (Delete)',
                  icon: Icons.backspace_outlined,
                  size: 18,
                  compact: compact,
                ),
              _buildActionIconButton(
                onPressed: hasActiveCapture && (canClear ?? canUndo)
                    ? onClearAnnotations
                    : null,
                tooltip: '마크업 모두 지우기',
                icon: Icons.delete_sweep_outlined,
                size: 20,
                compact: compact,
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildActionIconButton({
    required VoidCallback? onPressed,
    required String tooltip,
    required IconData icon,
    required double size,
    required bool compact,
  }) {
    return IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      icon: Icon(icon, size: size),
      visualDensity: compact ? VisualDensity.compact : null,
      padding: compact ? EdgeInsets.zero : null,
      constraints: compact
          ? const BoxConstraints.tightFor(width: 30, height: 30)
          : null,
    );
  }

  Widget _buildToolChip({
    required AnnotationTool tool,
    required IconData icon,
    required bool compact,
  }) {
    final isSelected = selectedTool == tool;
    return Padding(
      padding: EdgeInsets.only(right: compact ? 3 : 6),
      child: Semantics(
        label: tool.label,
        button: true,
        selected: isSelected,
        child: Tooltip(
          message: '${tool.label} (${tool.tooltip})',
          child: InkWell(
            onTap: () => onSelectTool(tool),
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 6 : 10,
                vertical: 7,
              ),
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
                  if (!compact) ...[
                    const SizedBox(width: 5),
                    Text(
                      tool.label,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: isSelected
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: isSelected ? Colors.white : Colors.white70,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCropButton({required bool compact}) {
    return Padding(
      padding: EdgeInsets.only(right: compact ? 3 : 6),
      child: Semantics(
        label: '자르기',
        button: true,
        selected: isCropping,
        child: Tooltip(
          message: isCropping ? '자르기 취소 (ESC)' : '이미지 자르기 (Crop)',
          child: InkWell(
            onTap: hasActiveCapture ? onToggleCrop : null,
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 6 : 10,
                vertical: 7,
              ),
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
                  if (!compact) ...[
                    const SizedBox(width: 5),
                    Text(
                      '자르기',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: isCropping
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: isCropping
                            ? Colors.white
                            : (hasActiveCapture
                                  ? Colors.white70
                                  : Colors.white24),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStrokeOption({
    required String label,
    required double widthValue,
    required bool compact,
  }) {
    final isSelected = (strokeWidth - widthValue).abs() < 0.5;
    return InkWell(
      onTap: () => onSelectStrokeWidth(widthValue),
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 6 : 8,
          vertical: 5,
        ),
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

  Widget _buildVerticalDivider({required bool compact}) {
    return Container(
      height: 22,
      width: 1,
      margin: EdgeInsets.symmetric(horizontal: compact ? 5 : 10),
      color: AppColors.borderSubtle,
    );
  }
}
