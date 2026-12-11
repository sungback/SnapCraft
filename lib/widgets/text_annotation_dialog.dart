import 'package:flutter/material.dart';

/// 텍스트 주석 입력 다이얼로그를 표시하고, 확정 시 입력 문자열(취소 시 null)을 반환합니다.
Future<String?> showTextAnnotationDialog(BuildContext context) {
  return showDialog<String>(
    context: context,
    builder: (context) => const _TextAnnotationDialog(),
  );
}

class _TextAnnotationDialog extends StatefulWidget {
  const _TextAnnotationDialog();

  @override
  State<_TextAnnotationDialog> createState() => _TextAnnotationDialogState();
}

class _TextAnnotationDialogState extends State<_TextAnnotationDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF222530),
      title: const Text(
        '텍스트 주석 추가',
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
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
          child: const Text('추가'),
        ),
      ],
    );
  }
}
