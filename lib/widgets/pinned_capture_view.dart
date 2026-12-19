import 'dart:async';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../models/annotation.dart';
import '../models/capture_item.dart';
import '../theme/app_colors.dart';
import 'annotation_canvas.dart';

/// 화면 최상단 핀 고정(Always-on-Top) 플로팅 뷰: 투명도 조절 및 빠른 클립보드 복사를 지원합니다.
class PinnedCaptureView extends StatefulWidget {
  final GlobalKey<AnnotationCanvasState>? canvasKey;
  final CaptureItem captureItem;
  final AnnotationTool selectedTool;
  final Color selectedColor;
  final double strokeWidth;
  final ValueChanged<AnnotationItem> onAddAnnotation;
  final String? selectedAnnotationId;
  final ValueChanged<String?>? onSelectAnnotation;
  final ValueChanged<AnnotationItem>? onUpdateAnnotation;
  final ValueChanged<String>? onDeleteAnnotation;
  final VoidCallback? onCopyClipboard;
  final VoidCallback onUnpin;

  const PinnedCaptureView({
    super.key,
    this.canvasKey,
    required this.captureItem,
    required this.selectedTool,
    required this.selectedColor,
    required this.strokeWidth,
    required this.onAddAnnotation,
    this.selectedAnnotationId,
    this.onSelectAnnotation,
    this.onUpdateAnnotation,
    this.onDeleteAnnotation,
    this.onCopyClipboard,
    required this.onUnpin,
  });

  @override
  State<PinnedCaptureView> createState() => _PinnedCaptureViewState();
}

class _PinnedCaptureViewState extends State<PinnedCaptureView> {
  double _opacity = 1.0;

  void _updateOpacity(double value) {
    setState(() => _opacity = value);
    unawaited(
      Future<void>(() async {
        try {
          await windowManager.setOpacity(value);
        } catch (_) {}
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Column(
        children: [
          Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            color: AppColors.surface,
            child: Row(
              children: [
                const Icon(
                  Icons.push_pin_rounded,
                  size: 15,
                  color: AppColors.accent,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '핀 고정 (${widget.captureItem.resolutionLabel})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Colors.white70,
                    ),
                  ),
                ),
                Tooltip(
                  message: '창 투명도 (${(_opacity * 100).round()}%)',
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.opacity_rounded,
                        size: 14,
                        color: Colors.white54,
                      ),
                      SizedBox(
                        width: 76,
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 2.5,
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 5.5,
                            ),
                            overlayShape: const RoundSliderOverlayShape(
                              overlayRadius: 10,
                            ),
                          ),
                          child: Slider(
                            value: _opacity,
                            min: 0.25,
                            max: 1.0,
                            onChanged: _updateOpacity,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.onCopyClipboard != null)
                  IconButton(
                    onPressed: widget.onCopyClipboard,
                    tooltip: '클립보드 복사',
                    icon: const Icon(Icons.copy_rounded, size: 15),
                    color: Colors.white70,
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 28,
                      height: 28,
                    ),
                  ),
                IconButton(
                  onPressed: widget.onUnpin,
                  tooltip: '원래 크기로 복귀',
                  icon: const Icon(Icons.open_in_full_rounded, size: 16),
                  color: Colors.white70,
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 28,
                    height: 28,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: AnnotationCanvas(
              key: widget.canvasKey ?? ValueKey(widget.captureItem.id),
              captureItem: widget.captureItem,
              selectedTool: widget.selectedTool,
              selectedColor: widget.selectedColor,
              strokeWidth: widget.strokeWidth,
              onAddAnnotation: widget.onAddAnnotation,
              selectedAnnotationId: widget.selectedAnnotationId,
              onSelectAnnotation: widget.onSelectAnnotation,
              onUpdateAnnotation: widget.onUpdateAnnotation,
              onDeleteAnnotation: widget.onDeleteAnnotation,
            ),
          ),
        ],
      ),
    );
  }
}
