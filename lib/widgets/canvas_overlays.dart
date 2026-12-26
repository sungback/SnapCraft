import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// 캔버스 우측 하단에 떠 있는 줌(확대/축소/100% 복원) 및 선택 주석 삭제 플로팅 컨트롤 바
class CanvasZoomControls extends StatelessWidget {
  final double zoom;
  final double minZoom;
  final double maxZoom;
  final bool showDeleteSelected;
  final VoidCallback? onDeleteSelected;
  final VoidCallback? onZoomOut;
  final VoidCallback onResetZoom;
  final VoidCallback? onZoomIn;

  const CanvasZoomControls({
    super.key,
    required this.zoom,
    required this.minZoom,
    required this.maxZoom,
    required this.showDeleteSelected,
    this.onDeleteSelected,
    this.onZoomOut,
    required this.onResetZoom,
    this.onZoomIn,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface.withValues(alpha: 0.92),
      elevation: 8,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.borderStrong),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showDeleteSelected && onDeleteSelected != null) ...[
              _buildControlButton(
                tooltip: '선택한 주석 삭제 (Delete)',
                onTap: onDeleteSelected,
                child: const Icon(
                  Icons.delete_outline_rounded,
                  size: 17,
                  color: Colors.redAccent,
                ),
              ),
              Container(
                width: 1,
                height: 16,
                margin: const EdgeInsets.symmetric(horizontal: 4),
                color: AppColors.borderStrong,
              ),
            ],
            _buildControlButton(
              tooltip: '축소',
              onTap: zoom > minZoom ? onZoomOut : null,
              child: Icon(
                Icons.zoom_out_rounded,
                size: 17,
                color: zoom > minZoom ? Colors.white70 : Colors.white24,
              ),
            ),
            _buildControlButton(
              tooltip: '100%로 초기화',
              onTap: onResetZoom,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Text(
                '${(zoom * 100).round()}%',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
            _buildControlButton(
              tooltip: '확대',
              onTap: zoom < maxZoom ? onZoomIn : null,
              child: Icon(
                Icons.zoom_in_rounded,
                size: 17,
                color: zoom < maxZoom ? Colors.white70 : Colors.white24,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Uses Listener instead of GestureDetector/IconButton so canvas drag tests
  // find a single drawing GestureDetector under AnnotationCanvas.
  Widget _buildControlButton({
    required String tooltip,
    required VoidCallback? onTap,
    required Widget child,
    EdgeInsetsGeometry padding = const EdgeInsets.all(6),
  }) {
    return Tooltip(
      message: tooltip,
      child: MouseRegion(
        cursor: onTap != null ? SystemMouseCursors.click : MouseCursor.defer,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: onTap == null
              ? null
              : (event) {
                  if ((event.buttons & kPrimaryMouseButton) != 0) {
                    onTap();
                  }
                },
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

/// 자르기 모드일 때 캔버스 하단에 표시되는 픽셀 크기 안내 및 취소/적용 액션 바
class CanvasCropBar extends StatelessWidget {
  final Rect? cropRect;
  final VoidCallback? onApplyCrop;
  final VoidCallback? onCancelCrop;

  const CanvasCropBar({
    super.key,
    required this.cropRect,
    this.onApplyCrop,
    this.onCancelCrop,
  });

  @override
  Widget build(BuildContext context) {
    final canApply =
        cropRect != null && cropRect!.width >= 10 && cropRect!.height >= 10;

    return Material(
      color: AppColors.surface,
      elevation: 12,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.primary, width: 1.2),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (cropRect != null &&
                cropRect!.width >= 1 &&
                cropRect!.height >= 1) ...[
              Text(
                '${cropRect!.width.round()} x ${cropRect!.height.round()} px',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 14),
            ] else ...[
              const Text(
                '자르고자 하는 영역을 드래그하세요',
                style: TextStyle(color: Colors.white70, fontSize: 12.5),
              ),
              const SizedBox(width: 14),
            ],
            OutlinedButton.icon(
              onPressed: onCancelCrop,
              icon: const Icon(Icons.close_rounded, size: 16),
              label: const Text('취소 (ESC)'),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white70,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: canApply ? onApplyCrop : null,
              icon: const Icon(Icons.check_rounded, size: 16),
              label: const Text('자르기 적용 (Enter)'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
