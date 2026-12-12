import 'package:flutter/material.dart';

import '../models/capture_item.dart';
import '../theme/app_colors.dart';

/// 앱 하단 상태 표시줄
class BottomStatusBar extends StatelessWidget {
  final String statusMessage;
  final CaptureItem? currentItem;
  final bool hideWindowDuringCapture;
  final VoidCallback onToggleHideWindow;
  final String appVersion;

  const BottomStatusBar({
    super.key,
    required this.statusMessage,
    required this.currentItem,
    required this.hideWindowDuringCapture,
    required this.onToggleHideWindow,
    required this.appVersion,
  });

  @override
  Widget build(BuildContext context) {
    final current = currentItem;
    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: const BoxDecoration(
        color: AppColors.statusBar,
        border: Border(top: BorderSide(color: Color(0xFF2B2E3B), width: 1)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.info_outline_rounded,
            size: 14,
            color: Colors.white54,
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              statusMessage,
              style: const TextStyle(fontSize: 12, color: Colors.white70),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (current != null) ...[
            Text(
              '해상도: ${current.resolutionLabel}  |  마크업: ${current.annotations.length}개',
              style: const TextStyle(fontSize: 11.5, color: Colors.white54),
            ),
            const SizedBox(width: 14),
          ],
          InkWell(
            onTap: onToggleHideWindow,
            borderRadius: BorderRadius.circular(4),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    hideWindowDuringCapture
                        ? Icons.check_box_rounded
                        : Icons.check_box_outline_blank_rounded,
                    size: 15,
                    color: hideWindowDuringCapture
                        ? AppColors.accent
                        : Colors.white54,
                  ),
                  const SizedBox(width: 5),
                  const Text(
                    '캡처 시 앱 창 자동 숨김',
                    style: TextStyle(fontSize: 11.5, color: Colors.white70),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            'v$appVersion',
            style: const TextStyle(
              fontSize: 11,
              color: Colors.white38,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
