import 'package:flutter/material.dart';

/// 텍스트 주석 입력 다이얼로그를 표시하고, 확정 시 입력 문자열(취소 시 null)을 반환합니다.
Future<String?> showTextAnnotationDialog(BuildContext context) async {
  final controller = TextEditingController();
  final enteredText = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: const Color(0xFF222530),
      title: const Text(
        '텍스트 주석 추가',
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
      content: TextField(
        controller: controller,
        autofocus: true,
        maxLines: 3,
        minLines: 1,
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
          onPressed: () => Navigator.of(context).pop(controller.text),
          child: const Text('추가'),
        ),
      ],
    ),
  );

  // Wait for the dialog route to release its text field before disposal.
  WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
  return enteredText;
}
