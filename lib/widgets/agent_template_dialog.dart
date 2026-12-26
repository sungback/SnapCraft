import 'package:flutter/material.dart';

import '../services/agent_template_service.dart';
import '../theme/app_colors.dart';

/// 에이전트 프롬프트 템플릿을 추가·수정·삭제·초기화하는 관리 다이얼로그
Future<void> showAgentTemplateDialog(
  BuildContext context, {
  required AgentTemplateService service,
  required VoidCallback onUpdated,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) =>
        _AgentTemplateDialog(service: service, onUpdated: onUpdated),
  );
}

class _AgentTemplateDialog extends StatefulWidget {
  final AgentTemplateService service;
  final VoidCallback onUpdated;

  const _AgentTemplateDialog({required this.service, required this.onUpdated});

  @override
  State<_AgentTemplateDialog> createState() => _AgentTemplateDialogState();
}

class _AgentTemplateDialogState extends State<_AgentTemplateDialog> {
  Future<void> _openEditor({AgentPromptTemplate? existing}) async {
    final result = await showDialog<({String name, String template})>(
      context: context,
      builder: (_) => _TemplateEditorDialog(existing: existing),
    );
    if (result == null || !mounted) return;
    if (existing == null) {
      await widget.service.add(result.name, result.template);
    } else {
      await widget.service.update(existing.id, result.name, result.template);
    }
    if (!mounted) return;
    setState(() {});
    widget.onUpdated();
  }

  Future<void> _deleteTemplate(AgentPromptTemplate item) async {
    await widget.service.delete(item.id);
    if (!mounted) return;
    setState(() {});
    widget.onUpdated();
  }

  Future<void> _resetDefaults() async {
    await widget.service.resetDefaults();
    if (!mounted) return;
    setState(() {});
    widget.onUpdated();
  }

  @override
  Widget build(BuildContext context) {
    final templates = widget.service.templates;
    return AlertDialog(
      backgroundColor: AppColors.dialogSurface,
      title: const Row(
        children: [
          Icon(
            Icons.smart_toy_outlined,
            size: 22,
            color: AppColors.successLight,
          ),
          SizedBox(width: 10),
          Text(
            '에이전트 프롬프트 템플릿 관리',
            style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600),
          ),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              '템플릿 본문에 {path}를 포함하면 복사 시 임시 이미지 절대 경로로 치환됩니다.',
              style: TextStyle(fontSize: 12.5, color: Colors.white60),
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: templates.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final tpl = templates[index];
                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.control,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppColors.borderSubtle),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                tpl.name,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                tpl.template,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: Colors.white54,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: '수정',
                          onPressed: () => _openEditor(existing: tpl),
                          icon: const Icon(Icons.edit_outlined, size: 17),
                          color: Colors.white70,
                        ),
                        IconButton(
                          tooltip: templates.length <= 1
                              ? '최소 1개 템플릿 필요'
                              : '삭제',
                          onPressed: templates.length <= 1
                              ? null
                              : () => _deleteTemplate(tpl),
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            size: 17,
                          ),
                          color: templates.length <= 1
                              ? Colors.white24
                              : Colors.redAccent,
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _resetDefaults, child: const Text('기본값 복원')),
        TextButton.icon(
          onPressed: _openEditor,
          icon: const Icon(Icons.add_rounded, size: 18),
          label: const Text('새 템플릿'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('닫기'),
        ),
      ],
    );
  }
}

class _TemplateEditorDialog extends StatefulWidget {
  final AgentPromptTemplate? existing;

  const _TemplateEditorDialog({this.existing});

  @override
  State<_TemplateEditorDialog> createState() => _TemplateEditorDialogState();
}

class _TemplateEditorDialogState extends State<_TemplateEditorDialog> {
  late final TextEditingController _nameController = TextEditingController(
    text: widget.existing?.name ?? '',
  );
  late final TextEditingController _templateController = TextEditingController(
    text: widget.existing?.template ?? '[image: {path}] ',
  );

  @override
  void dispose() {
    _nameController.dispose();
    _templateController.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _nameController.text.trim();
    final template = _templateController.text.trim();
    if (name.isEmpty || template.isEmpty) return;
    Navigator.of(context).pop((name: name, template: template));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.dialogSurface,
      title: Text(
        widget.existing == null ? '새 템플릿 추가' : '템플릿 수정',
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _nameController,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: '템플릿 이름',
                hintText: '예: 버그 리포트 요약',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _templateController,
              maxLines: 3,
              minLines: 2,
              decoration: const InputDecoration(
                labelText: '프롬프트 내용 ({path} 포함 가능)',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(widget.existing == null ? '추가' : '저장'),
        ),
      ],
    );
  }
}
