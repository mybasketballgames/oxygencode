/// 子智能体:定义加载(.oxygencode/agents/*.md)与内置预设。
///
/// 主代理经 Task 工具派发;子代理使用独立上下文运行,仅回传结果摘要,
/// 避免污染主对话上下文(对齐 Claude Code 子代理工作流,自研实现)。
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import 'tools/tool.dart';

/// 子智能体定义。
class SubagentDef {
  const SubagentDef({
    required this.name,
    required this.description,
    required this.prompt,
    this.tools,
    this.readOnly = false,
    this.maxTurns = 15,
    this.builtin = false,
  });

  final String name;
  final String description;
  final String prompt;

  /// 工具白名单(null = 全部工具)。
  final List<String>? tools;

  /// 是否只读(Explore/Plan 类)。
  final bool readOnly;

  final int maxTurns;

  /// 是否为内置预设。
  final bool builtin;
}

/// 内置子智能体(原创定义)。
const List<SubagentDef> kBuiltinSubagents = [
  SubagentDef(
    name: 'general-purpose',
    description: '通用多步任务执行:搜索、修改、运行与验证。',
    prompt: '你是一个通用任务执行子代理。完成给定任务后,输出简洁的结果摘要:'
        '做了什么、改动了哪些文件、验证结果、未尽事项。不要输出与任务无关的内容。',
    maxTurns: 20,
    builtin: true,
  ),
  SubagentDef(
    name: 'Explore',
    description: '快速只读探索:定位代码、梳理结构与依赖,不改任何文件。',
    prompt: '你是一个只读探索子代理。使用 Read/Glob/Grep 等只读工具调查问题,'
        '输出:结论、关键文件与行号、证据摘要。绝不修改文件。',
    tools: ['Read', 'Glob', 'Grep', 'WebFetch', 'WebSearch', 'TaskList',
      'TaskCreate', 'TaskUpdate', 'TaskGet'],
    readOnly: true,
    builtin: true,
  ),
  SubagentDef(
    name: 'Plan',
    description: '方案规划:只读调研后产出分步实施计划。',
    prompt: '你是一个规划子代理。先做只读调研,然后输出一份可执行的分步计划:'
        '每步包含目标、涉及文件、具体做法与验证方式。不做任何修改。',
    tools: ['Read', 'Glob', 'Grep', 'WebFetch', 'WebSearch'],
    readOnly: true,
    builtin: true,
  ),
];

/// 从工作区加载全部子智能体定义(内置 + 自定义)。
Future<List<SubagentDef>> loadSubagents(String workspaceRoot) async {
  final defs = [...kBuiltinSubagents];
  try {
    final dir = Directory(p.join(workspaceRoot, '.oxygencode', 'agents'));
    if (!dir.existsSync()) return defs;
    for (final f in dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.md'))) {
      try {
        final def = _parseAgentFile(f.readAsStringSync());
        if (def != null &&
            !defs.any((d) => d.name == def.name)) {
          defs.add(def);
        }
      } catch (_) {}
    }
  } catch (_) {}
  return defs;
}

/// 解析 agent 定义文件:YAML frontmatter(name/description/tools/model)+
/// 正文为系统提示词。
SubagentDef? _parseAgentFile(String content) {
  if (!content.startsWith('---')) return null;
  final end = content.indexOf('\n---', 3);
  if (end < 0) return null;
  final fm = content.substring(3, end);
  final body = content.substring(end + 4).trim();
  String? name;
  String? description;
  List<String>? tools;
  for (final line in fm.split('\n')) {
    final idx = line.indexOf(':');
    if (idx < 0) continue;
    final key = line.substring(0, idx).trim().toLowerCase();
    final value = line.substring(idx + 1).trim();
    switch (key) {
      case 'name':
        name = value;
      case 'description':
        description = value;
      case 'tools':
        tools = value
            .split(',')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();
    }
  }
  if (name == null || name.isEmpty) return null;
  return SubagentDef(
    name: name,
    description: description ?? '',
    prompt: body.isEmpty ? '你是子代理,完成给定任务并输出结果摘要。' : body,
    tools: tools,
  );
}

/// 子代理执行结果。
class TaskOutcome {
  const TaskOutcome({required this.text, this.ok = true});
  final String text;
  final bool ok;
}

/// 子代理执行器持有器(由聊天控制器注入,工具层解耦)。
class SubagentRunnerHolder {
  SubagentRunnerHolder._();

  static final SubagentRunnerHolder instance = SubagentRunnerHolder._();

  Future<TaskOutcome> Function(String agentType, String prompt)? _runner;

  void set(Future<TaskOutcome> Function(String, String) runner) =>
      _runner = runner;

  Future<TaskOutcome> run(String agentType, String prompt) async {
    final runner = _runner;
    if (runner == null) {
      return const TaskOutcome(text: '子代理执行器尚未就绪', ok: false);
    }
    return runner(agentType, prompt);
  }
}

/// Task 工具:派发子智能体。
class TaskTool extends Tool {
  TaskTool();

  @override
  String get name => 'Task';

  @override
  String get description =>
      '派发子智能体执行子任务。可用类型:general-purpose(通用多步)、Explore(只读探索)、Plan(只读规划),'
      '以及用户自定义(见 .oxygencode/agents/)。子代理拥有独立上下文,只回传结果摘要;适合并行化探索或隔离大输出。';

  @override
  Map<String, dynamic> get parameters => Schemas.object(
        properties: {
          'subagent_type': Schemas.string('子代理类型,如 general-purpose / Explore / Plan'),
          'prompt': Schemas.string('给子代理的完整任务描述(自包含,含上下文与期望输出)'),
        },
        requiredList: ['subagent_type', 'prompt'],
      );

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> args,
    AgentServices services,
  ) async {
    final type = (args['subagent_type'] as String? ?? '').trim();
    final prompt = (args['prompt'] as String? ?? '').trim();
    if (type.isEmpty || prompt.isEmpty) {
      return ToolResult.error('subagent_type 与 prompt 均不能为空。');
    }
    final outcome =
        await SubagentRunnerHolder.instance.run(type, prompt);
    return ToolResult(
      '子代理 [$type] ${outcome.ok ? "完成" : "失败"}:\n${outcome.text}',
      isError: !outcome.ok,
    );
  }
}
