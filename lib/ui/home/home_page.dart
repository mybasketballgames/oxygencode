import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gpt_markdown/gpt_markdown.dart';

import '../../agent/context.dart';
import '../../agent/workspace.dart';
import '../../agent/permissions.dart';
import '../../agent/tools/tool.dart' show TodoItem;
import '../../design/tokens.dart';
import '../../llm/protocol.dart';
import '../../llm/provider_config.dart';
import '../../features/chat/chat_controller.dart';
import '../../features/chat/subagent_runs.dart';
import 'subagents_page.dart';
import '../../features/settings/settings_controller.dart';
import '../../features/settings/settings_page.dart';
import '../../features/settings/workspace_files_page.dart';
import '../../plugins/plugin_manager.dart' show effectiveGreeting;

/// 应用主页:DeepSeek 风格的智能体会话界面。
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  final ScrollController _scrollController = ScrollController();
  int _lastMsgCount = -1;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _maybeScroll() {
    final chat = ref.read(chatControllerProvider);
    final count = chat.messages.length + chat.liveTools.length;
    if (chat.status == ChatStatus.streaming || count != _lastMsgCount) {
      _lastMsgCount = count;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_scrollController.hasClients) return;
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = OxyPalette.of(context);
    final chat = ref.watch(chatControllerProvider);
    final config = ref.watch(activeConfigProvider);
    _maybeScroll();

    // 权限审批卡监听。
    ref.listen<PendingApproval?>(pendingApprovalProvider, (prev, next) {
      if (next != null && prev == null) {
        _showApprovalDialog(next);
      }
    });

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.menu),
          tooltip: '会话列表',
          onPressed: () => _showSessionsDrawer(context),
        ),
        title: const Text('oxygencode'),
        actions: [
          IconButton(
            icon: const Icon(Icons.add_comment_outlined),
            tooltip: '新对话',
            onPressed: () =>
                ref.read(chatControllerProvider.notifier).newSession(),
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: '设置',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SettingsPage()),
            ),
          ),
        ],
      ),
      body: config == null
          ? _NoConfigView(p: p)
          : Column(
              children: [
                Expanded(
                  child: chat.messages.isEmpty && chat.liveTools.isEmpty
                      ? _EmptyGreeting(p: p)
                      : _MessageList(
                          messages: chat.messages,
                          liveTools: chat.liveTools,
                          streaming: chat.status == ChatStatus.streaming,
                          compacting: chat.status == ChatStatus.compacting,
                          error: chat.error,
                          scrollController: _scrollController,
                          canModify: chat.status == ChatStatus.idle,
                          todoRefresh: ref.watch(todoRefreshProvider),
                          onDeleteAt: (index) => ref
                              .read(chatControllerProvider.notifier)
                              .deleteMessageAt(index),
                          onRecall: () {
                            final text = ref
                                .read(chatControllerProvider.notifier)
                                .recallLastTurn();
                            if (!mounted) return;
                            if (text != null && text.isNotEmpty) {
                              Clipboard.setData(ClipboardData(text: text));
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('已撤回上一轮,原输入已复制到剪贴板'),
                                ),
                              );
                            } else {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('已撤回上一轮')),
                              );
                            }
                          },
                          onRetry: () => ref
                              .read(chatControllerProvider.notifier)
                              .retryLast(),
                        ),
                ),
                const _Composer(),
                const SizedBox(height: 6),
                Text(
                  '回答由 AI 生成,仅供参考',
                  style: TextStyle(fontSize: 11, color: p.textTertiary),
                ),
                const SizedBox(height: 6),
              ],
            ),
    );
  }

  void _showApprovalDialog(PendingApproval approval) {
    final p = OxyPalette.of(context);
    // 可通过点外部/返回键关闭:关闭视为拒绝,保证 Agent 循环不会悬挂。
    showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => PopScope<void>(
        canPop: true,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop && !approval.completer.isCompleted) {
            approval.completer.complete(
              const PermissionDecision(allowed: false),
            );
          }
        },
        child: AlertDialog(
          backgroundColor: p.canvas,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Row(
            children: [
              Icon(Icons.shield_outlined, size: 20, color: OxyColors.warning),
              const SizedBox(width: 8),
              Text(
                '需要授权:${approval.tool}',
                style: TextStyle(fontSize: 16, color: p.textPrimary),
              ),
            ],
          ),
          content: Container(
            width: double.maxFinite,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: p.surface1,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              approval.summary,
              style: TextStyle(
                fontSize: 13,
                fontFamily: 'monospace',
                color: p.textPrimary,
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                if (!approval.completer.isCompleted) {
                  approval.completer.complete(
                    const PermissionDecision(allowed: false),
                  );
                }
                Navigator.of(dialogContext).pop();
              },
              child: const Text('拒绝'),
            ),
            TextButton(
              onPressed: () {
                if (!approval.completer.isCompleted) {
                  approval.completer.complete(
                    const PermissionDecision(allowed: true, remember: true),
                  );
                }
                Navigator.of(dialogContext).pop();
              },
              child: const Text('本次会话允许'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: OxyColors.brand),
              onPressed: () {
                if (!approval.completer.isCompleted) {
                  approval.completer.complete(
                    const PermissionDecision(allowed: true),
                  );
                }
                Navigator.of(dialogContext).pop();
              },
              child: const Text('允许'),
            ),
          ],
        ),
      ),
    );
  }

  void _showSessionsDrawer(BuildContext context) {
    final p = OxyPalette.of(context);
    // 打开时刷新一次列表。
    ref.read(sessionsListProvider.notifier).reload();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(sheetContext).size.height * 0.62,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Text(
                      '会话列表',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: p.textPrimary,
                      ),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: () {
                        Navigator.pop(sheetContext);
                        ref.read(chatControllerProvider.notifier).newSession();
                      },
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('新对话'),
                    ),
                  ],
                ),
              ),
              // 用 Consumer 让列表随 sessionsListProvider 响应式刷新。
              Expanded(
                child: Consumer(
                  builder: (context, sheetRef, _) {
                    final sessions = sheetRef.watch(sessionsListProvider);
                    if (sessions.isEmpty) {
                      return Center(
                        child: Text(
                          '暂无历史会话',
                          style: TextStyle(fontSize: 13, color: p.textTertiary),
                        ),
                      );
                    }
                    return ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      itemCount: sessions.length,
                      itemBuilder: (context, i) {
                        final s = sessions[i];
                        return ListTile(
                          dense: true,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          leading: Icon(
                            Icons.chat_bubble_outline,
                            size: 18,
                            color: p.textTertiary,
                          ),
                          title: Text(
                            s.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              color: p.textPrimary,
                            ),
                          ),
                          subtitle: Text(
                            '${s.messageCount} 条消息 · ${_fmtTime(s.updatedAt)}',
                            style: TextStyle(
                              fontSize: 11,
                              color: p.textTertiary,
                            ),
                          ),
                          trailing: IconButton(
                            icon: Icon(
                              Icons.delete_outline,
                              size: 18,
                              color: p.textTertiary,
                            ),
                            onPressed: () => sheetRef
                                .read(sessionsListProvider.notifier)
                                .remove(s.id),
                          ),
                          onTap: () {
                            Navigator.pop(sheetContext);
                            ref
                                .read(chatControllerProvider.notifier)
                                .loadSession(s.id);
                          },
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _fmtTime(DateTime t) {
    final now = DateTime.now();
    if (t.year == now.year && t.month == now.month && t.day == now.day) {
      return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    }
    return '${t.month}/${t.day}';
  }
}

/// 未配置供应商时的引导视图。
class _NoConfigView extends StatelessWidget {
  const _NoConfigView({required this.p});

  final OxyPalette p;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: OxyColors.brand, width: 6),
              ),
              alignment: Alignment.center,
              child: const Text(
                'O',
                style: TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.w800,
                  color: OxyColors.brand,
                ),
              ),
            ),
            const SizedBox(height: 22),
            Text(
              '你好,我是 OxygenCode',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: p.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '开始前请添加一个模型供应商\n内置 28+ 国内外模板,API Key 本地加密存储',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.6,
                color: p.textSecondary,
              ),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: OxyColors.brand),
              icon: const Icon(Icons.settings_outlined, size: 18),
              label: const Text('前往设置'),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SettingsPage()),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 空态问候。
class _EmptyGreeting extends StatelessWidget {
  const _EmptyGreeting({required this.p});

  final OxyPalette p;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            effectiveGreeting() ?? '有什么可以帮您?',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w600,
              color: p.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'AI 编程助手 · 文件 · 命令 · 自动化\n输入 /help 查看命令',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, height: 1.6, color: p.textTertiary),
          ),
        ],
      ),
    );
  }
}

/// 任务清单卡(对话区顶部可折叠显示)。
class _TodoCard extends StatefulWidget {
  const _TodoCard({required this.todos, required this.p});
  final List<TodoItem> todos;
  final OxyPalette p;

  @override
  State<_TodoCard> createState() => _TodoCardState();
}

class _TodoCardState extends State<_TodoCard> {
  bool _expanded = true;

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    final todos = widget.todos;
    final done = todos.where((t) => t.status == 'completed').length;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: p.surface1,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Icon(Icons.checklist, size: 16, color: p.brand),
                  const SizedBox(width: 8),
                  Text(
                    '任务清单 $done/${todos.length}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                  const Spacer(),
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    size: 16,
                    color: p.textTertiary,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            LinearProgressIndicator(
              value: todos.isEmpty ? 0 : done / todos.length,
              color: p.brand,
              backgroundColor: p.surface2,
              minHeight: 3,
            ),
            const SizedBox(height: 4),
            for (final t in todos)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 3,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      t.status == 'completed'
                          ? Icons.check_box
                          : (t.status == 'in_progress'
                                ? Icons.indeterminate_check_box
                                : Icons.check_box_outline_blank),
                      size: 15,
                      color: t.status == 'completed' ? p.success : p.brand,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        t.subject,
                        style: TextStyle(
                          fontSize: 12,
                          color: t.status == 'completed'
                              ? p.textTertiary
                              : p.textSecondary,
                          decoration: t.status == 'completed'
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 6),
          ],
        ],
      ),
    );
  }
}

/// 计划折叠卡:嵌在输入区思考按钮上方,默认折叠,可展开/执行/放弃。
/// 输入框上方子智能体芯片行:展示本会话创建的子代理,点击进入只读详情。
class _SubagentChipRow extends StatelessWidget {
  const _SubagentChipRow({required this.runs, required this.p});

  final List<SubagentRun> runs;
  final OxyPalette p;

  @override
  Widget build(BuildContext context) {
    // 最多展示最近 6 条(旧的自动移出)。
    final shown = runs.length > 6 ? runs.sublist(runs.length - 6) : runs;
    return SizedBox(
      height: 30,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: shown.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, i) {
          final run = shown[i];
          final color = run.running
              ? Colors.blue
              : (run.ok ? Colors.green : Colors.red);
          return GestureDetector(
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => SubagentsPage(initialRunId: run.id),
              ),
            ),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: p.surface2,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: run.running
                      ? OxyColors.brand.withValues(alpha: 0.6)
                      : Colors.transparent,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.smart_toy_outlined,
                    size: 12,
                    color: OxyColors.brand,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    run.type,
                    style: TextStyle(fontSize: 11, color: p.textPrimary),
                  ),
                  const SizedBox(width: 6),
                  if (run.running)
                    const SizedBox(
                      width: 10,
                      height: 10,
                      child: CircularProgressIndicator(strokeWidth: 1.6),
                    )
                  else
                    Icon(
                      run.ok ? Icons.check_circle : Icons.error,
                      size: 12,
                      color: color,
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _PlanFoldCard extends StatefulWidget {
  const _PlanFoldCard({
    required this.plan,
    required this.p,
    required this.onExecute,
    required this.onDismiss,
  });

  final String plan;
  final OxyPalette p;
  final VoidCallback onExecute;
  final VoidCallback onDismiss;

  @override
  State<_PlanFoldCard> createState() => _PlanFoldCardState();
}

class _PlanFoldCardState extends State<_PlanFoldCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    return Container(
      decoration: BoxDecoration(
        color: p.surface1,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: OxyColors.brand.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Icon(
                    Icons.article_outlined,
                    size: 16,
                    color: OxyColors.brand,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '执行计划(点击${_expanded ? "收起" : "展开"})',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.close, size: 14, color: p.textTertiary),
                    onPressed: widget.onDismiss,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            const Divider(height: 1),
            Container(
              height: 180,
              padding: const EdgeInsets.all(10),
              child: SingleChildScrollView(
                child: DefaultTextStyle.merge(
                  style: TextStyle(fontSize: 12, color: p.textPrimary),
                  child: GptMarkdown(widget.plan),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
              child: Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: OxyColors.brand,
                  ),
                  icon: const Icon(Icons.play_arrow, size: 15),
                  label: const Text('执行计划'),
                  onPressed: widget.onExecute,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 消息列表。
class _MessageList extends StatelessWidget {
  const _MessageList({
    required this.messages,
    required this.liveTools,
    required this.streaming,
    required this.compacting,
    required this.error,
    required this.scrollController,
    required this.onDeleteAt,
    required this.onRecall,
    required this.onRetry,
    required this.canModify,
    required this.todoRefresh,
  });

  final List<ChatMessage> messages;
  final List<ToolRunView> liveTools;
  final bool streaming;
  final bool compacting;
  final String? error;
  final ScrollController scrollController;
  final void Function(int index) onDeleteAt;
  final VoidCallback onRecall;
  final VoidCallback onRetry;
  final bool canModify;
  final int todoRefresh;

  @override
  Widget build(BuildContext context) {
    final p = OxyPalette.of(context);
    final compactRow = compacting ? 1 : 0;
    final errorRow = error == null ? 0 : 1;
    final recallRow =
        (canModify && messages.any((m) => m.role == ChatRole.user)) ? 1 : 0;
    final totalExtra = liveTools.length + compactRow + errorRow + recallRow;
    return ListView.builder(
      controller: scrollController,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      itemCount: messages.length + totalExtra + 1,
      itemBuilder: (context, i) {
        // 顶部:任务清单卡(有任务时显示,可折叠)。
        if (i == 0) {
          return Consumer(
            builder: (context, ref, _) {
              final refresh = ref.watch(todoRefreshProvider);
              return FutureBuilder<List<TodoItem>>(
                key: ValueKey('todo-$refresh'),
                future: ref.read(chatControllerProvider.notifier).loadTodos(),
                builder: (context, snap) {
                  final todos = snap.data ?? const <TodoItem>[];
                  if (todos.isEmpty) return const SizedBox.shrink();
                  return _TodoCard(todos: todos, p: p);
                },
              );
            },
          );
        }
        final idx = i - 1;
        if (idx >= messages.length) {
          final j = idx - messages.length;
          if (j < liveTools.length) {
            final live = liveTools[j];
            return _ToolRunRow(
              tool: live.tool,
              summary: live.summary,
              ok: live.ok,
              p: p,
            );
          }
          final k = j - liveTools.length;
          if (compacting && k == 0) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: p.brand,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '正在压缩上下文…',
                    style: TextStyle(fontSize: 13, color: p.textTertiary),
                  ),
                ],
              ),
            );
          }
          if (recallRow == 1 && k == compactRow) {
            return Center(
              child: TextButton.icon(
                icon: Icon(Icons.undo, size: 14, color: p.textTertiary),
                label: Text(
                  '撤回上一轮',
                  style: TextStyle(fontSize: 12, color: p.textTertiary),
                ),
                onPressed: onRecall,
              ),
            );
          }
          // 错误行(含重试入口)。
          return Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  error ?? '',
                  style: TextStyle(fontSize: 12, color: p.danger),
                ),
                const SizedBox(height: 4),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  icon: Icon(Icons.refresh, size: 14, color: p.brand),
                  label: Text(
                    '重试',
                    style: TextStyle(fontSize: 12, color: p.brand),
                  ),
                  onPressed: onRetry,
                ),
              ],
            ),
          );
        }
        final m = messages[idx];
        if (m.role == ChatRole.system) {
          // 过程块分隔:每轮思考+工具调用后重新起一块。
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                Expanded(child: Divider(color: p.divider, height: 1)),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Text(
                    m.content,
                    style: TextStyle(fontSize: 10, color: p.textTertiary),
                  ),
                ),
                Expanded(child: Divider(color: p.divider, height: 1)),
              ],
            ),
          );
        }
        if (m.role == ChatRole.user) {
          return GestureDetector(
            onLongPress: () =>
                _showMessageActions(context, idx, m, isUser: true),
            child: _UserBubble(text: m.content, p: p),
          );
        }
        if (m.role == ChatRole.tool) {
          return _ToolResultsBlock(results: m.toolResults ?? const [], p: p);
        }
        return GestureDetector(
          onLongPress: () =>
              _showMessageActions(context, idx, m, isUser: false),
          child: _AssistantMessage(message: m, p: p),
        );
      },
    );
  }

  /// 消息长按操作:复制全文 / 删除该条。
  void _showMessageActions(
    BuildContext context,
    int index,
    ChatMessage m, {
    required bool isUser,
  }) {
    final p = OxyPalette.of(context);
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Icon(
                  Icons.copy_all_outlined,
                  size: 20,
                  color: p.brand,
                ),
                title: const Text('复制全文'),
                onTap: () {
                  final messenger = ScaffoldMessenger.of(context);
                  Clipboard.setData(ClipboardData(text: m.content));
                  Navigator.pop(sheetContext);
                  messenger.showSnackBar(
                    const SnackBar(content: Text('已复制到剪贴板')),
                  );
                },
              ),
              if (canModify)
                ListTile(
                  leading: Icon(
                    Icons.delete_outline,
                    size: 20,
                    color: p.danger,
                  ),
                  title: const Text('删除该条'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    onDeleteAt(index);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 用户气泡。
class _UserBubble extends StatelessWidget {
  const _UserBubble({required this.text, required this.p});

  final String text;
  final OxyPalette p;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.86,
        ),
        decoration: BoxDecoration(
          color: p.userBubble,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(16),
            topRight: Radius.circular(16),
            bottomLeft: Radius.circular(16),
            bottomRight: Radius.circular(4),
          ),
        ),
        child: Text(
          text,
          style: TextStyle(fontSize: 15, height: 1.5, color: p.userBubbleText),
        ),
      ),
    );
  }
}

/// 助手消息:思考面板 + Markdown 正文。
class _AssistantMessage extends StatefulWidget {
  const _AssistantMessage({required this.message, required this.p});

  final ChatMessage message;
  final OxyPalette p;

  @override
  State<_AssistantMessage> createState() => _AssistantMessageState();
}

class _AssistantMessageState extends State<_AssistantMessage> {
  bool _thinkingExpanded = false;

  @override
  Widget build(BuildContext context) {
    final m = widget.message;
    final p = widget.p;
    final thinking = m.thinking;

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (thinking != null && thinking.isNotEmpty)
            _ThinkingPanel(
              text: thinking,
              expanded: _thinkingExpanded,
              p: p,
              onToggle: () =>
                  setState(() => _thinkingExpanded = !_thinkingExpanded),
            ),
          if (m.content.isNotEmpty)
            DefaultTextStyle.merge(
              style: TextStyle(fontSize: 15, height: 1.5, color: p.textPrimary),
              child: GptMarkdown(
                m.content,
                useDollarSignsForLatex: true,
                // 代码块/行内码/表格深浅自适应,修复深色主题不变色问题。
                styleSheet: GptMarkdownStyleSheet(
                  codeBlock: CodeBlockStyle(
                    backgroundColor: p.surface1,
                    textColor: p.textPrimary,
                    borderColor: p.divider,
                  ),
                  inlineCode: InlineCodeStyle(
                    color: p.textPrimary,
                    backgroundColor: p.surface2,
                  ),
                  table: TableStyle(
                    borderColor: p.divider,
                    headerBackground: p.surface2,
                    rowStripeColor: p.surface1,
                  ),
                ),
              ),
            ),
          // 思考时长 + token 用量(仅在有数据时显示)。
          if (m.thinkingDurationMs != null || m.totalTokens > 0) ...[
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (m.thinkingDurationMs != null) ...[
                  Icon(Icons.bolt, size: 12, color: p.textTertiary),
                  const SizedBox(width: 3),
                  Text(
                    '思考 ${(m.thinkingDurationMs! / 1000).toStringAsFixed(1)}s',
                    style: TextStyle(fontSize: 10, color: p.textTertiary),
                  ),
                  const SizedBox(width: 8),
                ],
                if (m.totalTokens > 0) ...[
                  Icon(Icons.memory, size: 12, color: p.textTertiary),
                  const SizedBox(width: 3),
                  Text(
                    '${m.promptTokens}+${m.completionTokens} = ${m.totalTokens} tokens',
                    style: TextStyle(fontSize: 10, color: p.textTertiary),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// 思考面板。
class _ThinkingPanel extends StatelessWidget {
  const _ThinkingPanel({
    required this.text,
    required this.expanded,
    required this.p,
    required this.onToggle,
  });

  final String text;
  final bool expanded;
  final OxyPalette p;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: p.reasoningBg,
        borderRadius: BorderRadius.circular(10),
        border: Border(left: BorderSide(color: p.brand, width: 2)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onToggle,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.psychology_outlined,
                    size: 14,
                    color: p.textTertiary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '已深度思考',
                    style: TextStyle(fontSize: 12, color: p.textTertiary),
                  ),
                  const Spacer(),
                  Icon(
                    expanded
                        ? Icons.keyboard_arrow_up
                        : Icons.keyboard_arrow_down,
                    size: 16,
                    color: p.textTertiary,
                  ),
                ],
              ),
              if (expanded) ...[
                const SizedBox(height: 6),
                Text(
                  text,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.5,
                    fontStyle: FontStyle.italic,
                    color: p.textSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 实时工具运行行(可展开查看输出详情)。
class _ToolRunRow extends ConsumerStatefulWidget {
  const _ToolRunRow({
    required this.tool,
    required this.summary,
    required this.ok,
    required this.p,
  });

  final String tool;
  final String summary;
  final bool? ok;
  final OxyPalette p;

  @override
  ConsumerState<_ToolRunRow> createState() => _ToolRunRowState();
}

class _ToolRunRowState extends ConsumerState<_ToolRunRow> {
  bool? _expanded;
  bool _userToggled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 运行中(ok==null)始终展开,方便观察执行过程;完成后按设置决定。
    _expanded ??= widget.ok == null
        ? true
        : ref.watch(toolDetailExpandProvider);
  }

  @override
  void didUpdateWidget(covariant _ToolRunRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 工具执行完成:若用户未手动切换过,按设置决定折叠/展开。
    if (oldWidget.ok == null && widget.ok != null && !_userToggled) {
      _expanded = ref.read(toolDetailExpandProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    final running = widget.ok == null;
    final color = running
        ? p.textTertiary
        : (widget.ok! ? p.success : p.danger);
    final hasDetail = widget.summary.length > 60;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 3),
      decoration: BoxDecoration(
        color: p.surface1,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: hasDetail
                ? () => setState(() {
                    _userToggled = true;
                    _expanded = !(_expanded ?? false);
                  })
                : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: Row(
                children: [
                  running
                      ? SizedBox(
                          width: 13,
                          height: 13,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: p.brand,
                          ),
                        )
                      : Icon(
                          widget.ok!
                              ? Icons.check_circle_outline
                              : Icons.error_outline,
                          size: 15,
                          color: color,
                        ),
                  const SizedBox(width: 8),
                  Text(
                    widget.tool,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.summary.split('\n').first,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: p.textSecondary),
                    ),
                  ),
                  if (hasDetail)
                    Icon(
                      (_expanded ?? false)
                          ? Icons.keyboard_arrow_up
                          : Icons.keyboard_arrow_down,
                      size: 15,
                      color: p.textTertiary,
                    ),
                ],
              ),
            ),
          ),
          if ((_expanded ?? false) && hasDetail)
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxHeight: 200),
              margin: const EdgeInsets.fromLTRB(10, 0, 10, 8),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: p.canvas,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: p.divider),
              ),
              child: SingleChildScrollView(
                child: Text(
                  widget.summary,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.4,
                    fontFamily: 'monospace',
                    color: p.textSecondary,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 历史工具结果块:每行可展开查看完整输出(保持详细显示)。
class _ToolResultsBlock extends StatefulWidget {
  const _ToolResultsBlock({required this.results, required this.p});

  final List<ToolResultPayload> results;
  final OxyPalette p;

  @override
  State<_ToolResultsBlock> createState() => _ToolResultsBlockState();
}

class _ToolResultsBlockState extends State<_ToolResultsBlock> {
  final Set<int> _expanded = {};

  @override
  Widget build(BuildContext context) {
    final results = widget.results;
    final p = widget.p;
    if (results.isEmpty) return const SizedBox.shrink();
    return Column(
      children: [
        for (var i = 0; i < results.length; i++)
          Container(
            margin: const EdgeInsets.symmetric(vertical: 3),
            decoration: BoxDecoration(
              color: p.surface1,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              children: [
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => setState(() {
                    if (!_expanded.remove(i)) _expanded.add(i);
                  }),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          results[i].isError
                              ? Icons.error_outline
                              : Icons.check_circle_outline,
                          size: 15,
                          color: results[i].isError ? p.danger : p.success,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          results[i].toolName,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: p.textPrimary,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            results[i].content.split('\n').first,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: p.textSecondary,
                            ),
                          ),
                        ),
                        Icon(
                          _expanded.contains(i)
                              ? Icons.keyboard_arrow_up
                              : Icons.keyboard_arrow_down,
                          size: 15,
                          color: p.textTertiary,
                        ),
                      ],
                    ),
                  ),
                ),
                if (_expanded.contains(i))
                  Container(
                    width: double.infinity,
                    constraints: const BoxConstraints(maxHeight: 260),
                    margin: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: p.canvas,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: p.divider),
                    ),
                    child: SingleChildScrollView(
                      child: Text(
                        results[i].content,
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.4,
                          fontFamily: 'monospace',
                          color: p.textSecondary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 输入条:附件区 + 模式胶囊 + 文本框 + 三按钮(上下文圆圈/上传/发送)。
class _Composer extends ConsumerStatefulWidget {
  const _Composer();

  @override
  ConsumerState<_Composer> createState() => _ComposerState();
}

class _ComposerState extends ConsumerState<_Composer> {
  final TextEditingController _textCtrl = TextEditingController();
  final List<_Attachment> _attachments = [];

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = OxyPalette.of(context);
    final chat = ref.watch(chatControllerProvider);
    final config = ref.watch(activeConfigProvider);
    final streaming = chat.status == ChatStatus.streaming;
    final compacting = chat.status == ChatStatus.compacting;
    final thinkingLevel = ref.watch(thinkingLevelProvider);
    final webSearch = ref.watch(webSearchEnabledProvider);
    final contextLimit = ref.watch(contextLimitProvider);
    final planMode = ref.watch(permissionModeProvider) == PermissionMode.plan;
    final planText = ref.watch(planApprovalProvider);
    final subRuns = ref.watch(subagentRunsProvider);
    final busy = streaming || compacting;
    final hasContent =
        _textCtrl.text.trim().isNotEmpty || _attachments.isNotEmpty;
    final thinkingLabel = thinkingLevel == 0
        ? '深度思考'
        : '思考·${ThinkingLevelNotifier.labels[thinkingLevel]}';

    // 上下文用量圆圈数据。
    final usedTokens = ContextManager.estimateTokens(chat.messages);
    final ratio = contextLimit > 0
        ? (usedTokens / contextLimit).clamp(0.0, 1.0)
        : 0.0;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 附件 chips。
          if (_attachments.isNotEmpty) ...[
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (var i = 0; i < _attachments.length; i++)
                  _AttachmentChip(
                    attachment: _attachments[i],
                    p: p,
                    onRemove: () => setState(() => _attachments.removeAt(i)),
                  ),
              ],
            ),
            const SizedBox(height: 6),
          ],
          // 断网重连提示。
          if (chat.reconnecting > 0) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: OxyColors.warning.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: OxyColors.warning,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '网络中断,正在自动重连(${chat.reconnecting}/3)…',
                    style: TextStyle(fontSize: 11, color: OxyColors.warning),
                  ),
                ],
              ),
            ),
          ],
          // 排队提示。
          if (chat.queuedCount > 0) ...[
            Row(
              children: [
                Icon(Icons.low_priority, size: 13, color: p.textTertiary),
                const SizedBox(width: 6),
                Text(
                  '队列中 ${chat.queuedCount} 条,当前回复结束后自动发送',
                  style: TextStyle(fontSize: 11, color: p.textTertiary),
                ),
                const Spacer(),
                GestureDetector(
                  onTap: () =>
                      ref.read(chatControllerProvider.notifier).clearQueue(),
                  child: Text(
                    '清空',
                    style: TextStyle(fontSize: 11, color: p.textSecondary),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
          ],
          // 计划折叠卡(位于思考按钮上方;仅当前会话有计划时显示)。
          if (planText != null) ...[
            _PlanFoldCard(
              plan: planText,
              p: p,
              onExecute: () {
                ref.read(planApprovalProvider.notifier).set(null);
                ref
                    .read(permissionModeProvider.notifier)
                    .set(PermissionMode.defaultMode);
                ref
                    .read(chatControllerProvider.notifier)
                    .send('计划已获批准,请按计划开始执行;完成后汇报结果。');
              },
              onDismiss: () =>
                  ref.read(planApprovalProvider.notifier).set(null),
            ),
            const SizedBox(height: 8),
          ],
          // 子智能体芯片行(输入框上方,点击进入只读详情界面)。
          if (subRuns.isNotEmpty) ...[
            _SubagentChipRow(runs: subRuns, p: p),
            const SizedBox(height: 8),
          ],
          // 输入区:上方文本框,底部胶囊行 + 模型切换/上传/发送(语音)。
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 10, 10),
            decoration: BoxDecoration(
              color: p.surface1,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: p.divider),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _textCtrl,
                  minLines: 1,
                  maxLines: 6,
                  textInputAction: TextInputAction.send,
                  onSubmitted: busy ? null : (_) => _send(),
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    hintText: '发消息或按住说话',
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                  ),
                  style: TextStyle(fontSize: 16, color: p.textPrimary),
                ),
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _ModeCapsule(
                            icon: Icons.psychology_outlined,
                            label: thinkingLabel,
                            active: thinkingLevel > 0,
                            p: p,
                            onTap: _showThinkingSheet,
                          ),
                          _ModeCapsule(
                            icon: Icons.travel_explore,
                            label: '智能搜索',
                            active: webSearch,
                            p: p,
                            onTap: () => ref
                                .read(webSearchEnabledProvider.notifier)
                                .toggle(),
                          ),
                          if (planMode)
                            _ModeCapsule(
                              icon: Icons.article_outlined,
                              label: '计划·开',
                              active: true,
                              p: p,
                              onTap: () => ref
                                  .read(permissionModeProvider.notifier)
                                  .togglePlan(),
                            ),
                          _ContextRingButton(
                            ratio: ratio,
                            usedTokens: usedTokens,
                            limitTokens: contextLimit,
                            p: p,
                            onTap: _showContextLimitSheet,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    _ModelChip(
                      config: config,
                      p: p,
                      onTap: () => _showModelSheet(p),
                    ),
                    const SizedBox(width: 6),
                    _RoundIconButton(
                      icon: Icons.add,
                      p: p,
                      filled: _attachments.isNotEmpty,
                      onTap: _showUploadSheet,
                    ),
                    const SizedBox(width: 6),
                    if (hasContent || busy)
                      _SendButton(
                        streaming: busy,
                        hasQueuedText: busy && hasContent,
                        enabled: hasContent || busy,
                        p: p,
                        onTap: busy && !hasContent
                            ? () => ref
                                  .read(chatControllerProvider.notifier)
                                  .stop()
                            : _send,
                      )
                    else
                      _RoundIconButton(
                        icon: Icons.graphic_eq,
                        p: p,
                        onTap: () => ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('语音输入暂未开放')),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _send() async {
    final text = _textCtrl.text.trim();
    final native = <ChatAttachment>[];
    final workspacePaths = <String>[];
    for (final a in _attachments) {
      if (a.isWorkspace) {
        // 只有显式附加的工作区目录才以路径文字告知模型。
        workspacePaths.add(a.path);
        continue;
      }
      native.add(
        ChatAttachment(
          path: a.path,
          mime: a.mime,
          isImage: a.isImage,
          name: a.name,
          bytes: a.bytes,
        ),
      );
    }

    var finalText = text;
    if (workspacePaths.isNotEmpty) {
      final buf = StringBuffer(finalText);
      buf.writeln();
      buf.writeln('[工作区目录]');
      for (final path in workspacePaths) {
        buf.writeln('- $path');
      }
      finalText = buf.toString();
    }
    if (finalText.trim().isEmpty && native.isEmpty) return;

    // 图片/文件以原生多模态内容块直传,不向文本插入任何路径说明。
    ref
        .read(chatControllerProvider.notifier)
        .send(finalText, attachments: native);
    _textCtrl.clear();
    setState(() => _attachments.clear());
  }

  /// 上传弹层:文件 / 图片。
  void _showUploadSheet() {
    final p = OxyPalette.of(context);
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '添加附件(保存到工作区 uploads/)',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              ListTile(
                leading: Icon(Icons.image_outlined, color: p.brand),
                title: const Text('选择图片'),
                subtitle: Text(
                  '保存到工作区,可让 AI 查看元信息或处理',
                  style: TextStyle(fontSize: 11, color: p.textTertiary),
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _pickAndAttach(images: true);
                },
              ),
              ListTile(
                leading: Icon(Icons.upload_file_outlined, color: p.brand),
                title: const Text('选择文件'),
                subtitle: Text(
                  '任意类型,保存到工作区供 AI 读写',
                  style: TextStyle(fontSize: 11, color: p.textTertiary),
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _pickAndAttach(images: false);
                },
              ),
              ListTile(
                leading: Icon(Icons.folder_open_outlined, color: p.brand),
                title: const Text('浏览工作区文件'),
                subtitle: Text(
                  '逐层查看工作区内的全部文件并附加到对话',
                  style: TextStyle(fontSize: 11, color: p.textTertiary),
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const WorkspaceFilesPage(),
                    ),
                  );
                },
              ),
              const Divider(),
              FutureBuilder<List<WorkspaceInfo>>(
                future: Workspace.list(),
                builder: (context, snap) {
                  final list = snap.data ?? const <WorkspaceInfo>[];
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 4,
                        ),
                        child: Text(
                          '选择工作区(附加到对话)',
                          style: TextStyle(fontSize: 12, color: p.textTertiary),
                        ),
                      ),
                      if (list.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(
                            '暂无工作区,请到 设置 → 沙盒 新建',
                            style: TextStyle(
                              fontSize: 12,
                              color: p.textTertiary,
                            ),
                          ),
                        )
                      else
                        for (final w in list)
                          ListTile(
                            dense: true,
                            leading: Icon(
                              Icons.folder_outlined,
                              size: 18,
                              color: p.textSecondary,
                            ),
                            title: Text(
                              w.name,
                              style: TextStyle(
                                fontSize: 13,
                                color: p.textPrimary,
                              ),
                            ),
                            subtitle: Text(
                              w.path,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10,
                                color: p.textTertiary,
                              ),
                            ),
                            onTap: () {
                              Navigator.pop(sheetContext);
                              setState(() {
                                _attachments.add(
                                  _Attachment(
                                    name: '工作区:${w.name}',
                                    path: w.path,
                                    mime: 'inode/directory',
                                    isImage: false,
                                    isWorkspace: true,
                                  ),
                                );
                              });
                            },
                          ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickAndAttach({required bool images}) async {
    try {
      // file_picker 13.x:静态方法;pickFiles 返回列表(取消为空),pickFile 单选。
      final List<PlatformFile> picked;
      if (images) {
        picked = await FilePicker.pickFiles(type: FileType.image);
      } else {
        final single = await FilePicker.pickFile(type: FileType.any);
        picked = single == null ? const [] : [single];
      }
      if (picked.isEmpty) return;
      final ws = await Workspace.instance();
      final uploadDir = Directory('${ws.rootPath}/uploads');
      await uploadDir.create(recursive: true);
      final added = <_Attachment>[];
      const imageExts = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp'};
      for (final f in picked) {
        final srcPath = f.path;
        if (srcPath == null) continue;
        final stamp = DateTime.now().millisecondsSinceEpoch;
        final safeName = f.name.replaceAll(
          RegExp(r'[^\w.\-\u4e00-\u9fa5]'),
          '_',
        );
        final dest = '${uploadDir.path}/${stamp}_$safeName';
        await File(srcPath).copy(dest);
        final ext = (f.extension ?? '').toLowerCase();
        final isImage = imageExts.contains(ext);
        final mime = isImage
            ? switch (ext) {
                'jpg' || 'jpeg' => 'image/jpeg',
                'png' => 'image/png',
                'gif' => 'image/gif',
                'webp' => 'image/webp',
                'bmp' => 'image/bmp',
                _ => 'image/png',
              }
            : ext == 'pdf'
            ? 'application/pdf'
            : 'application/octet-stream';
        Uint8List? bytes;
        if (isImage || ext == 'pdf') {
          try {
            bytes = await File(dest).readAsBytes();
          } catch (_) {}
        }
        added.add(
          _Attachment(
            name: f.name,
            path: dest,
            mime: mime,
            isImage: isImage,
            bytes: bytes,
          ),
        );
      }
      if (!mounted) return;
      setState(() => _attachments.addAll(added));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('选择文件失败:$e')));
    }
  }

  /// 模型切换弹层:点击输入区右下角模型芯片打开。
  void _showModelSheet(OxyPalette p) {
    final configs = ref.read(providerConfigListProvider);
    final activeId = ref.read(activeConfigIdProvider);
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                '切换模型',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: p.textPrimary,
                ),
              ),
            ),
            if (configs.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  '请先在设置中添加模型供应商',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: p.textTertiary),
                ),
              )
            else
              for (final c in configs)
                ListTile(
                  dense: true,
                  leading: Icon(
                    c.id == activeId
                        ? Icons.check_circle
                        : Icons.radio_button_unchecked,
                    size: 18,
                    color: c.id == activeId ? p.brand : p.textTertiary,
                  ),
                  title: Text(
                    c.name,
                    style: TextStyle(fontSize: 13, color: p.textPrimary),
                  ),
                  subtitle: Text(
                    c.model,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: p.textTertiary),
                  ),
                  onTap: () async {
                    await ref.read(activeConfigIdProvider.notifier).set(c.id);
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  /// 思考强度选择弹层。
  void _showThinkingSheet() {
    final p = OxyPalette.of(context);
    final current = ref.read(thinkingLevelProvider);
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '思考强度',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '对支持思考的模型生效(如 Claude 扩展思考);其他厂商模型由模型自行决定。',
                style: TextStyle(fontSize: 11, color: p.textTertiary),
              ),
              const SizedBox(height: 12),
              for (var i = 0; i < ThinkingLevelNotifier.labels.length; i++)
                ListTile(
                  dense: true,
                  leading: Icon(
                    i == 0
                        ? Icons.do_not_disturb_outlined
                        : Icons.psychology_outlined,
                    size: 18,
                    color: i == current ? p.brand : p.textTertiary,
                  ),
                  title: Text(
                    i == 0
                        ? '关闭'
                        : '${ThinkingLevelNotifier.labels[i]}(约 ${ThinkingLevelNotifier.budgets[i]} tokens)',
                    style: TextStyle(fontSize: 14, color: p.textPrimary),
                  ),
                  trailing: i == current
                      ? Icon(Icons.check, size: 18, color: p.brand)
                      : null,
                  onTap: () {
                    ref.read(thinkingLevelProvider.notifier).set(i);
                    Navigator.pop(sheetContext);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 上下文额度选择弹层。
  void _showContextLimitSheet() {
    final p = OxyPalette.of(context);
    final current = ref.read(contextLimitProvider);
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '上下文额度(自动压缩阈值)',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '对话超过该 token 数时自动把历史压缩为摘要。额度越大单次可读内容越多,也更消耗模型额度。',
                style: TextStyle(fontSize: 11, color: p.textTertiary),
              ),
              const SizedBox(height: 12),
              for (final option in ContextLimitNotifier.options)
                ListTile(
                  dense: true,
                  leading: Icon(
                    Icons.memory,
                    size: 18,
                    color: option == current ? p.brand : p.textTertiary,
                  ),
                  title: Text(
                    '${ContextLimitNotifier.labelOf(option)} tokens',
                    style: TextStyle(fontSize: 14, color: p.textPrimary),
                  ),
                  trailing: option == current
                      ? Icon(Icons.check, size: 18, color: p.brand)
                      : null,
                  onTap: () {
                    ref.read(contextLimitProvider.notifier).set(option);
                    Navigator.pop(sheetContext);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 模式胶囊。
class _ModeCapsule extends StatelessWidget {
  const _ModeCapsule({
    required this.icon,
    required this.label,
    required this.active,
    required this.p,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final OxyPalette p;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: active
              ? (p.canvas == OxyColors.lightCanvas
                    ? OxyColors.brandSoftLight
                    : OxyColors.brandSoftDark)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: active ? p.brand : p.divider),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: active ? p.brand : p.textTertiary),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: active ? p.brand : p.textTertiary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 附件。
class _Attachment {
  _Attachment({
    required this.name,
    required this.path,
    required this.mime,
    required this.isImage,
    this.isWorkspace = false,
    this.bytes,
  });
  final String name;
  final String path;
  final String mime;
  final bool isImage;

  /// 工作区目录附件:以路径文字告知模型(与上传文件/图片的原生传输区分)。
  final bool isWorkspace;

  /// 选择时读取的原始字节,随消息以原生多模态内容块发送(不写入文本)。
  final Uint8List? bytes;
}

/// 附件 chip。
class _AttachmentChip extends StatelessWidget {
  const _AttachmentChip({
    required this.attachment,
    required this.p,
    required this.onRemove,
  });

  final _Attachment attachment;
  final OxyPalette p;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: p.surface1,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.divider),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            attachment.isImage ? Icons.image : Icons.description,
            size: 14,
            color: p.brand,
          ),
          const SizedBox(width: 5),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 140),
            child: Text(
              attachment.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: p.textSecondary),
            ),
          ),
          const SizedBox(width: 4),
          InkWell(
            onTap: onRemove,
            child: Icon(Icons.close, size: 13, color: p.textTertiary),
          ),
        ],
      ),
    );
  }
}

/// 上下文用量圆圈按钮(左键):环形进度 + 百分比,点击调节额度。
class _ContextRingButton extends StatelessWidget {
  const _ContextRingButton({
    required this.ratio,
    required this.usedTokens,
    required this.limitTokens,
    required this.p,
    required this.onTap,
  });

  final double ratio;
  final int usedTokens;
  final int limitTokens;
  final OxyPalette p;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ringColor = ratio > 0.9
        ? p.danger
        : (ratio > 0.7 ? p.warning : p.brand);
    return InkWell(
      borderRadius: BorderRadius.circular(22),
      onTap: onTap,
      child: SizedBox(
        width: 44,
        height: 44,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // 自绘确定进度圆环(0% 时为完整空环,无加载动画观感)。
            CustomPaint(
              size: const Size(38, 38),
              painter: _RingPainter(
                ratio: ratio.clamp(0.0, 1.0),
                color: ringColor,
                track: p.surface2,
              ),
            ),
            Text(
              '${(ratio * 100).round()}%',
              style: TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w600,
                color: p.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 环形进度画笔:背景全环 + 从 12 点方向顺时针的进度弧。
class _RingPainter extends CustomPainter {
  _RingPainter({required this.ratio, required this.color, required this.track});

  final double ratio;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width - 4) / 2;
    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round
      ..color = track;
    canvas.drawCircle(center, radius, trackPaint);
    if (ratio > 0) {
      final progressPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5
        ..strokeCap = StrokeCap.round
        ..color = color;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -3.141592653589793 / 2,
        2 * 3.141592653589793 * ratio,
        false,
        progressPaint,
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) =>
      oldDelegate.ratio != ratio ||
      oldDelegate.color != color ||
      oldDelegate.track != track;
}

/// 当前模型芯片(输入区右下角),点击切换供应商/模型。
class _ModelChip extends StatelessWidget {
  const _ModelChip({
    required this.config,
    required this.p,
    required this.onTap,
  });

  final ProviderConfig? config;
  final OxyPalette p;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final raw = config?.model ?? '选择模型';
    final label = raw.length > 14 ? '${raw.substring(0, 14)}…' : raw;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 132),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: p.surface2,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: p.divider),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.auto_awesome, size: 13, color: p.brand),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10, color: p.textSecondary),
              ),
            ),
            Icon(
              Icons.keyboard_arrow_down,
              size: 12,
              color: p.textTertiary,
            ),
          ],
        ),
      ),
    );
  }
}

/// 描边圆形图标按钮(输入区 + / 语音)。
class _RoundIconButton extends StatelessWidget {
  const _RoundIconButton({
    required this.icon,
    required this.p,
    required this.onTap,
    this.filled = false,
  });

  final IconData icon;
  final OxyPalette p;
  final VoidCallback onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: filled ? p.surface2 : Colors.transparent,
          border: filled ? null : Border.all(color: p.textPrimary, width: 1.5),
        ),
        alignment: Alignment.center,
        child: Icon(icon, size: 20, color: p.textPrimary),
      ),
    );
  }
}

/// 三态发送键:空闲=发送;忙碌且有输入=排队;忙碌且无输入=中断。
class _SendButton extends StatelessWidget {
  const _SendButton({
    required this.streaming,
    required this.enabled,
    required this.p,
    required this.onTap,
    this.hasQueuedText = false,
  });

  final bool streaming;
  final bool enabled;
  final OxyPalette p;
  final VoidCallback onTap;
  final bool hasQueuedText;

  @override
  Widget build(BuildContext context) {
    final bg = streaming
        ? (hasQueuedText ? p.surface2 : OxyColors.brandPressed)
        : (enabled ? OxyColors.brand : p.surface2);
    final fg = streaming
        ? (hasQueuedText ? p.brand : Colors.white)
        : (enabled ? Colors.white : p.textTertiary);
    return InkWell(
      borderRadius: BorderRadius.circular(22),
      onTap: onTap,
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
        alignment: Alignment.center,
        child: Icon(
          streaming
              ? (hasQueuedText ? Icons.playlist_add : Icons.stop)
              : Icons.arrow_upward,
          size: 22,
          color: fg,
        ),
      ),
    );
  }
}
