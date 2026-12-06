/// 子智能体运行记录(UI 层)。
///
/// 每次 Task 工具派发子代理都会生成一条 [SubagentRun],记录其完整对话轨迹
/// (提示词、工具调用、回复),供输入框上方芯片与子智能体只读界面展示。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 子代理对话单条记录。
class SubagentTurn {
  const SubagentTurn({
    required this.role,
    required this.text,
    this.tool,
    this.isError = false,
    this.running = false,
  });

  /// 'user' | 'assistant' | 'tool'
  final String role;

  /// 展示文本(工具行为参数摘要/结果预览)。
  final String text;

  /// 工具名(role == 'tool' 时非空)。
  final String? tool;

  final bool isError;

  /// 工具是否仍在执行中。
  final bool running;
}

/// 一次子代理运行。
class SubagentRun {
  SubagentRun({
    required this.id,
    required this.type,
    required this.prompt,
    required this.startedAt,
  });

  final String id;
  final String type;
  final String prompt;
  final DateTime startedAt;

  DateTime? finishedAt;
  bool running = true;
  bool ok = false;

  /// 最终摘要(完成文本/失败原因)。
  String summary = '';

  final List<SubagentTurn> turns = [];

  String get statusLabel => running ? '运行中' : (ok ? '已完成' : '失败');

  /// 结束时间或当前时间。
  DateTime get effectiveEnd => finishedAt ?? DateTime.now();

  String get elapsedLabel {
    final d = effectiveEnd.difference(startedAt);
    final s = d.inSeconds;
    if (s < 60) return '$s 秒';
    return '${d.inMinutes} 分 ${s % 60} 秒';
  }
}

/// 全局子代理运行记录(跨会话累积,新对话时清空)。
class SubagentRunsNotifier extends Notifier<List<SubagentRun>> {
  @override
  List<SubagentRun> build() => [];

  /// 新建一条运行记录,返回 id。
  String startRun(String type, String prompt) {
    final run = SubagentRun(
      id: 'sa-${DateTime.now().microsecondsSinceEpoch}',
      type: type,
      prompt: prompt,
      startedAt: DateTime.now(),
    );
    state = [...state, run];
    return run.id;
  }

  /// 追加一条对话记录。
  void appendTurn(String id, SubagentTurn turn) {
    _mutate(id, (r) => r.turns.add(turn));
  }

  /// 将运行中(role=='tool' && running)且工具名匹配的最后一条标记完成。
  void completeToolTurn(String id, String tool, String resultPreview,
      {required bool ok}) {
    _mutate(id, (r) {
      for (final t in r.turns.reversed) {
        if (t.role == 'tool' && t.tool == tool && t.running) {
          r.turns[r.turns.indexOf(t)] = SubagentTurn(
            role: 'tool',
            tool: tool,
            text:
                '${t.text}\n→ ${ok ? "完成" : "失败"}: ${_clip(resultPreview, 400)}',
            isError: !ok,
          );
          break;
        }
      }
    });
  }

  /// 结束运行。
  void finishRun(String id, {required bool ok, required String summary}) {
    _mutate(id, (r) {
      // 清理残留的 running 工具标记。
      for (var i = 0; i < r.turns.length; i++) {
        final t = r.turns[i];
        if (t.running) {
          r.turns[i] = SubagentTurn(
            role: t.role,
            tool: t.tool,
            text: t.text,
            isError: t.isError,
          );
        }
      }
      r
        ..running = false
        ..ok = ok
        ..finishedAt = DateTime.now()
        ..summary = _clip(summary, 4000);
    });
  }

  /// 用完整消息轨迹重建对话记录(AgentCompleted 时调用,保真)。
  void replaceTurns(String id, List<SubagentTurn> turns) {
    _mutate(id, (r) {
      r.turns.clear();
      r.turns.addAll(turns);
    });
  }

  void clear() => state = [];

  void _mutate(String id, void Function(SubagentRun) fn) {
    for (final r in state) {
      if (r.id == id) fn(r);
    }
    // 重新赋值列表以触发监听者重建。
    state = List<SubagentRun>.from(state);
  }
}

String _clip(String s, int max) =>
    s.length <= max ? s : '${s.substring(0, max)}…(已截断)';

final subagentRunsProvider =
    NotifierProvider<SubagentRunsNotifier, List<SubagentRun>>(
        SubagentRunsNotifier.new);
