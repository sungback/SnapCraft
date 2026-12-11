import 'package:flutter/material.dart';

import '../models/annotation.dart';
import '../models/capture_item.dart';
import '../theme/app_colors.dart';
import 'annotation_canvas.dart';

/// 화면 최상단 핀 고정(Always-on-Top) 플로팅 뷰
class PinnedCaptureView extends StatelessWidget {
  final CaptureItem captureItem;
  final AnnotationTool selectedTool;
  final Color selectedColor;
  final double strokeWidth;
  final ValueChanged<AnnotationItem> onAddAnnotation;
  final String? selectedAnnotationId;
  final ValueChanged<String?>? onSelectAnnotation;
  final ValueChanged<AnnotationItem>? onUpdateAnnotation;
  final ValueChanged<String>? onDeleteAnnotation;
  final VoidCallback onUnpin;

  const PinnedCaptureView({
    super.key,
    required this.captureItem,
    required this.selectedTool,
    required this.selectedColor,
    required this.strokeWidth,
    required this.onAddAnnotation,
    this.selectedAnnotationId,
    this.onSelectAnnotation,
    this.onUpdateAnnotation,
    this.onDeleteAnnotation,
    required this.onUnpin,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Column(
        children: [
          Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            color: AppColors.surface,
            child: Row(
              children: [
                const Icon(
                  Icons.push_pin_rounded,
                  size: 16,
                  color: AppColors.accent,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '핀 고정 (${captureItem.resolutionLabel})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Colors.white70,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: onUnpin,
                  tooltip: '원래 크기로 복귀',
                  icon: const Icon(Icons.open_in_full_rounded, size: 16),
                  color: Colors.white70,
                ),
              ],
            ),
          ),
          Expanded(
            child: AnnotationCanvas(
              key: ValueKey(captureItem.id),
              captureItem: captureItem,
              selectedTool: selectedTool,
              selectedColor: selectedColor,
              strokeWidth: strokeWidth,
              onAddAnnotation: onAddAnnotation,
              selectedAnnotationId: selectedAnnotationId,
              onSelectAnnotation: onSelectAnnotation,
              onUpdateAnnotation: onUpdateAnnotation,
              onDeleteAnnotation: onDeleteAnnotation,
            ),
          ),
        ],
      ),
    );
  }
}
