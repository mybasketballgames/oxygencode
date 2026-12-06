/// 子智能体界面:查看已创建子代理的完整对话轨迹,并与主对话折叠对照。
///
/// 只读视图:此处不提供输入,提示用户返回主对话交流。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/tokens.dart';
import '../../llm/protocol.dart';
import '../../features/chat/chat_controller.dart';
import '../../features/chat/subagent_runs.dart';

/// 子智能体界面。
class SubagentsPage extends ConsumerStatefulWidget {
  const SubagentsPage({super.key, this.initialRunId});

  /// 进入时默认展开的运行记录。
  final String? initialRunId;

  @override
  ConsumerState<SubagentsPage> createState() => _SubagentsPageState();
}

class _SubagentsPageState extends ConsumerState<SubagentsPage> {
  String? _expandedId;

  @override
  void initState() {
    super.initState();
    _expandedId = widget.initialRunId;
  }

  @override
  Widget build(BuildContext context) {
    final runs = ref.watch(subagentRunsProvider);
    final chat = ref.watch(chatControllerProvider);
    final p = OxyPalette.of(context);

    return Scaffold(
      backgroundColor: p.canvas,
      appBar: AppBar(
        title: Text('子智能体(${runs.length})',
            style: TextStyle(fontSize: 17, color: p.textPrimary)),
        backgroundColor: p.canvas,
        elevation: 0,
      ),
      body: runs.isEmpty
          ? _emptyBody(p)
          : ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
              children: [
                _mainConversationTile(chat, p),
                const SizedBox(height: 8),
                for (final run in runs.reversed)
                  _runTile(run, p),
              ],
            ),
      bottomNavigationBar: _readOnlyBar(p),
    );
  }

  Widget _emptyBody(OxyPalette p) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.smart_toy_outlined, size: 48, color: p.textSecondary),
            const SizedBox(height: 12),
            Text('还没有子智能体运行记录',
                style: TextStyle(fontSize: 14, color: p.textPrimary)),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Text(
                '主对话使用 Task 工具派发子代理后,这里会展示其完整对话过程。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: p.textSecondary),
              ),
            ),
          ],
        ),
      );

  /// 主对话(折叠,只读展示)。
  Widget _mainConversationTile(ChatState chat, OxyPalette p) {
    final msgs = chat.messages
        .where((m) => m.role != ChatRole.system && m.content.trim().isNotEmpty)
        .toList();
    return Container(
      decoration: BoxDecoration(
        color: p.surface1,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 12),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          initiallyExpanded: false,
          title: Text('主对话(${msgs.length} 条消息)',
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: p.textPrimary)),
          subtitle: Text('折叠显示 · 只读',
              style: TextStyle(fontSize: 11, color: p.textSecondary)),
          iconColor: p.textSecondary,
          collapsedIconColor: p.textSecondary,
          children: [
            if (msgs.isEmpty)
              Text('主对话暂无内容',
                  style: TextStyle(fontSize: 12, color: p.textSecondary))
            else
              for (final m in msgs) _miniBubble(m, p),
          ],
        ),
      ),
    );
  }

  /// 单次子代理运行(折叠展开对话轨迹)。
  Widget _runTile(SubagentRun run, OxyPalette p) {
    final expanded = _expandedId == run.id;
    final statusColor = run.running
        ? Colors.blue
        : (run.ok ? Colors.green : Colors.red);
    return Container(
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: p.surface1,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color: expanded ? OxyColors.brand.withValues(alpha: 0.5) : p.divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: PageStorageKey(run.id),
          tilePadding: const EdgeInsets.symmetric(horizontal: 12),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          initiallyExpanded: expanded,
          onExpansionChanged: (v) =>
              setState(() => _expandedId = v ? run.id : null),
          title: Row(
            children: [
              Icon(Icons.smart_toy_outlined,
                  size: 16, color: OxyColors.brand),
              const SizedBox(width: 6),
              Expanded(
                child: Text(run.type,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: p.textPrimary)),
              ),
              _statusChip(run, statusColor),
            ],
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              '${_hhmm(run.startedAt)} · ${run.elapsedLabel} · ${run.turns.length} 条记录',
              style: TextStyle(fontSize: 11, color: p.textSecondary),
            ),
          ),
          iconColor: p.textSecondary,
          collapsedIconColor: p.textSecondary,
          children: [
            _promptBubble(run, p),
            if (run.turns.isEmpty && !run.running)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text('无过程记录',
                    style: TextStyle(fontSize: 12, color: p.textSecondary)),
              )
            else
              for (final t in run.turns) _turnBubble(t, p),
            if (run.summary.isNotEmpty) _summaryBox(run, p),
          ],
        ),
      ),
    );
  }

  Widget _statusChip(SubagentRun run, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (run.running)
              const SizedBox(
                width: 10,
                height: 10,
                child: CircularProgressIndicator(strokeWidth: 1.6),
              )
            else
              Icon(run.ok ? Icons.check_circle : Icons.error,
                  size: 12, color: color),
            const SizedBox(width: 4),
            Text(run.statusLabel,
                style: TextStyle(fontSize: 10, color: color)),
          ],
        ),
      );

  Widget _promptBubble(SubagentRun run, OxyPalette p) => Container(
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: OxyColors.brand.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: OxyColors.brand.withValues(alpha: 0.25)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(Icons.description_outlined,
                  size: 12, color: OxyColors.brand),
              const SizedBox(width: 4),
              Text('派发任务',
                  style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: OxyColors.brand)),
            ]),
            const SizedBox(height: 6),
            Text(run.prompt,
                style: TextStyle(
                    fontSize: 12, height: 1.45, color: p.textPrimary)),
          ],
        ),
      );

  Widget _turnBubble(SubagentTurn t, OxyPalette p) {
    final isTool = t.role == 'tool';
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: t.isError
            ? Colors.red.withValues(alpha: 0.08)
            : p.surface2,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
            color: t.isError
                ? Colors.red.withValues(alpha: 0.3)
                : p.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(
              isTool ? Icons.build_circle_outlined : Icons.chat_bubble_outline,
              size: 12,
              color: t.isError ? Colors.red : p.textSecondary,
            ),
            const SizedBox(width: 4),
            Text(
              isTool ? (t.tool ?? '工具') : '子代理回复',
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: t.isError ? Colors.red : p.textSecondary),
            ),
            if (t.running) ...[
              const SizedBox(width: 6),
              const SizedBox(
                width: 10,
                height: 10,
                child: CircularProgressIndicator(strokeWidth: 1.6),
              ),
            ],
          ]),
          const SizedBox(height: 4),
          Text(t.text,
              style: TextStyle(
                  fontSize: 12, height: 1.45, color: p.textPrimary)),
        ],
      ),
    );
  }

  Widget _summaryBox(SubagentRun run, OxyPalette p) => Container(
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: run.ok
              ? Colors.green.withValues(alpha: 0.08)
              : Colors.red.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(
                run.ok ? Icons.check_circle_outline : Icons.error_outline,
                size: 12,
                color: run.ok ? Colors.green : Colors.red,
              ),
              const SizedBox(width: 4),
              Text(run.ok ? '结果摘要(回传主对话)' : '失败原因',
                  style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: run.ok ? Colors.green : Colors.red)),
            ]),
            const SizedBox(height: 6),
            Text(run.summary,
                style: TextStyle(
                    fontSize: 12, height: 1.45, color: p.textPrimary)),
          ],
        ),
      );

  Widget _miniBubble(ChatMessage m, OxyPalette p) {
    final isUser = m.role == ChatRole.user;
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: isUser ? OxyColors.brand.withValues(alpha: 0.06) : p.surface2,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(isUser ? '用户' : '助手',
              style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: p.textSecondary)),
          const SizedBox(height: 3),
          Text(m.content, maxLines: 6, overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 12, height: 1.4, color: p.textPrimary)),
        ],
      ),
    );
  }

  Widget _readOnlyBar(OxyPalette p) => SafeArea(
        top: false,
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          decoration: BoxDecoration(
            color: p.surface1,
            border: Border(top: BorderSide(color: p.divider)),
          ),
          child: Row(
            children: [
              Icon(Icons.lock_outline, size: 16, color: p.textSecondary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '子智能体界面为只读视图，无法在此对话。请返回主对话继续交流。',
                  style: TextStyle(fontSize: 12, color: p.textSecondary),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).maybePop(),
                child: Text('返回主对话',
                    style: TextStyle(
                        fontSize: 12, color: OxyColors.brand)),
              ),
            ],
          ),
        ),
      );

  String _hhmm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}
