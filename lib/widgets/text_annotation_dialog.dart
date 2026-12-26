import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// 텍스트 주석 입력/편집 다이얼로그를 표시하고, 확정 시 입력 문자열(취소 시 null)을 반환합니다.
Future<String?> showTextAnnotationDialog(
  BuildContext context, {
  String? initialText,
}) {
  return showDialog<String>(
    context: context,
    builder: (context) => _TextAnnotationDialog(initialText: initialText),
  );
}

class _TextAnnotationDialog extends StatefulWidget {
  final String? initialText;
  const _TextAnnotationDialog({this.initialText});

  @override
  State<_TextAnnotationDialog> createState() => _TextAnnotationDialogState();
}

class _TextAnnotationDialogState extends State<_TextAnnotationDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialText ?? '',
  );

  bool get _isEditing => widget.initialText != null;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.panel,
      title: Text(
        _isEditing ? '텍스트 주석 편집' : '텍스트 주석 추가',
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLines: 3,
        minLines: 1,
        textInputAction: TextInputAction.done,
        decoration: const InputDecoration(
          hintText: '이미지에 표시할 텍스트를 입력하세요',
          border: OutlineInputBorder(),
        ),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: Text(_isEditing ? '적용' : '추가'),
        ),
      ],
    );
  }
}
