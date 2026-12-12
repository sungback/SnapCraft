import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// AI 에이전트 복사 메뉴에서 사용하는 프롬프트 템플릿 모델
class AgentPromptTemplate {
  final String id;
  final String name;
  final String template;

  const AgentPromptTemplate({
    required this.id,
    required this.name,
    required this.template,
  });

  AgentPromptTemplate copyWith({String? id, String? name, String? template}) {
    return AgentPromptTemplate(
      id: id ?? this.id,
      name: name ?? this.name,
      template: template ?? this.template,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'template': template,
  };

  factory AgentPromptTemplate.fromJson(Map<String, dynamic> json) {
    return AgentPromptTemplate(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      template: (json['template'] as String?) ?? '',
    );
  }
}

/// 에이전트 프롬프트 템플릿 목록을 `SharedPreferences`에 저장·관리합니다.
class AgentTemplateService {
  AgentTemplateService({this._preferences});

  static final AgentTemplateService instance = AgentTemplateService();

  static const String storageKey = 'snap_craft_agent_templates';

  static const List<AgentPromptTemplate> defaultTemplates = [
    AgentPromptTemplate(
      id: 'default_debug',
      name: '기본: 분석 및 문제 설명',
      template: '[image: {path}] 이 스크린샷을 분석해서 문제를 설명해줘.',
    ),
    AgentPromptTemplate(
      id: 'default_detail',
      name: '상세: 화면 내용 설명',
      template: '[image: {path}] 이 화면에 보이는 내용을 상세히 설명해줘.',
    ),
    AgentPromptTemplate(
      id: 'default_markdown',
      name: '마크다운: ![스크린샷](경로)',
      template: '![스크린샷]({path})',
    ),
    AgentPromptTemplate(
      id: 'default_path',
      name: '경로만: 이미지 파일 절대경로',
      template: '{path}',
    ),
  ];

  SharedPreferences? _preferences;
  List<AgentPromptTemplate> _templates = List.of(defaultTemplates);

  List<AgentPromptTemplate> get templates => List.unmodifiable(_templates);

  Future<SharedPreferences> _getPreferences() async =>
      _preferences ??= await SharedPreferences.getInstance();

  Future<void> load() async {
    final prefs = await _getPreferences();
    final raw = prefs.getString(storageKey);
    if (raw == null || raw.trim().isEmpty) {
      _templates = List.of(defaultTemplates);
      return;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        _templates = List.of(defaultTemplates);
        return;
      }
      final parsed = decoded
          .whereType<Map>()
          .map(
            (m) => AgentPromptTemplate.fromJson(Map<String, dynamic>.from(m)),
          )
          .where((t) => t.id.isNotEmpty && t.name.trim().isNotEmpty)
          .toList();
      _templates = parsed.isEmpty ? List.of(defaultTemplates) : parsed;
    } catch (_) {
      _templates = List.of(defaultTemplates);
    }
  }

  Future<void> _save() async {
    final prefs = await _getPreferences();
    final encoded = jsonEncode(_templates.map((t) => t.toJson()).toList());
    await prefs.setString(storageKey, encoded);
  }

  Future<void> add(String name, String template) async {
    final trimmedName = name.trim();
    final trimmedTemplate = template.trim();
    if (trimmedName.isEmpty || trimmedTemplate.isEmpty) return;
    _templates = [
      ..._templates,
      AgentPromptTemplate(
        id: 'tpl_${DateTime.now().microsecondsSinceEpoch}',
        name: trimmedName,
        template: trimmedTemplate,
      ),
    ];
    await _save();
  }

  Future<void> update(String id, String name, String template) async {
    final trimmedName = name.trim();
    final trimmedTemplate = template.trim();
    if (trimmedName.isEmpty || trimmedTemplate.isEmpty) return;
    _templates = _templates
        .map(
          (t) => t.id == id
              ? t.copyWith(name: trimmedName, template: trimmedTemplate)
              : t,
        )
        .toList();
    await _save();
  }

  Future<void> delete(String id) async {
    if (_templates.length <= 1) return;
    _templates = _templates.where((t) => t.id != id).toList();
    await _save();
  }

  Future<void> resetDefaults() async {
    _templates = List.of(defaultTemplates);
    final prefs = await _getPreferences();
    await prefs.remove(storageKey);
  }
}
