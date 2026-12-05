import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gpt_markdown/gpt_markdown.dart';

import '../../design/tokens.dart';
import '../../llm/protocol.dart';
import '../../features/chat/chat_controller.dart';
import '../../features/settings/settings_controller.dart';
import '../../features/settings/settings_page.dart';

/// 应用主页:DeepSeek 风格的会话界面。
///
/// 无供应商配置时显示引导;配置就绪后进入消息流 + 输入条的标准布局。
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = OxyPalette.of(context);
    final chat = ref.watch(chatControllerProvider);
    final config = ref.watch(activeConfigProvider);

    if (chat.status == ChatStatus.streaming) {
      _scrollToBottom();
    }

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.menu),
          tooltip: '会话列表',
          onPressed: () => _showSessionsSheet(context),
        ),
        title: const Text('oxygencode'),
        actions: [
          IconButton(
            icon: const Icon(Icons.add_comment_outlined),
            tooltip: '新对话',
            onPressed: () => ref.read(chatControllerProvider.notifier).clear(),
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
                  child: chat.messages.isEmpty
                      ? _EmptyGreeting(p: p)
                      : _MessageList(
                          messages: chat.messages,
                          streaming: chat.status == ChatStatus.streaming,
                          error: chat.error,
                          scrollController: _scrollController,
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

  void _showSessionsSheet(BuildContext context) {
    final p = OxyPalette.of(context);
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.history, size: 36, color: p.textTertiary),
              const SizedBox(height: 12),
              Text(
                '会话列表(M2 提供)',
                style: TextStyle(fontSize: 14, color: p.textSecondary),
              ),
              const SizedBox(height: 4),
              Text(
                '会话持久化与多会话管理将在 Agent 内核里程碑上线',
                style: TextStyle(fontSize: 12, color: p.textTertiary),
              ),
            ],
          ),
        ),
      ),
    );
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
              style: TextStyle(fontSize: 13, height: 1.6, color: p.textSecondary),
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

/// 无消息时的空态问候。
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
            '有什么可以帮您?',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w600,
              color: p.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'AI 编程助手 · 代码 · 项目 · 自动化',
            style: TextStyle(fontSize: 13, color: p.textTertiary),
          ),
        ],
      ),
    );
  }
}

/// 消息列表。
class _MessageList extends StatelessWidget {
  const _MessageList({
    required this.messages,
    required this.streaming,
    required this.error,
    required this.scrollController,
  });

  final List<ChatMessage> messages;
  final bool streaming;
  final String? error;
  final ScrollController scrollController;

  @override
  Widget build(BuildContext context) {
    final p = OxyPalette.of(context);
    return ListView.builder(
      controller: scrollController,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      itemCount: messages.length + (error == null ? 0 : 1),
      itemBuilder: (context, i) {
        if (i >= messages.length) {
          return Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              error!,
              style: TextStyle(fontSize: 12, color: p.danger),
            ),
          );
        }
        final m = messages[i];
        if (m.role == ChatRole.user) {
          return _UserBubble(text: m.content, p: p);
        }
        return _AssistantMessage(
          message: m,
          isStreaming: streaming && i == messages.length - 1,
          p: p,
        );
      },
    );
  }
}

/// 用户气泡:右对齐、淡蓝底、非对称圆角。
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

/// 助手消息:思考面板(可折叠)+ Markdown 正文。
class _AssistantMessage extends StatefulWidget {
  const _AssistantMessage({
    required this.message,
    required this.isStreaming,
    required this.p,
  });

  final ChatMessage message;
  final bool isStreaming;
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
    final showThinkingRow = thinking != null && thinking.isNotEmpty;
    final emptyContent =
        m.content.isEmpty && (thinking == null || thinking.isEmpty);

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showThinkingRow) _ThinkingPanel(
            text: thinking,
            expanded: _thinkingExpanded,
            streaming: widget.isStreaming && m.content.isEmpty,
            p: p,
            onToggle: () =>
                setState(() => _thinkingExpanded = !_thinkingExpanded),
          )
          else if (widget.isStreaming && emptyContent)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: p.brand),
                  ),
                  const SizedBox(width: 8),
                  Text('思考中…',
                      style: TextStyle(fontSize: 13, color: p.textTertiary)),
                ],
              ),
            ),
          if (m.content.isNotEmpty)
            DefaultTextStyle.merge(
              style: TextStyle(fontSize: 15, height: 1.5, color: p.textPrimary),
              child: GptMarkdown(m.content),
            ),
        ],
      ),
    );
  }
}

/// 思考面板:凹陷底色 + 左侧品牌蓝竖条,标题"已深度思考"。
class _ThinkingPanel extends StatelessWidget {
  const _ThinkingPanel({
    required this.text,
    required this.expanded,
    required this.streaming,
    required this.p,
    required this.onToggle,
  });

  final String text;
  final bool expanded;
  final bool streaming;
  final OxyPalette p;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final title = streaming ? '正在深度思考…' : '已深度思考';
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
                    title,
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

/// 输入条:模式胶囊 + 文本框 + 三态发送键。
class _Composer extends ConsumerStatefulWidget {
  const _Composer();

  @override
  ConsumerState<_Composer> createState() => _ComposerState();
}

class _ComposerState extends ConsumerState<_Composer> {
  final TextEditingController _textCtrl = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  @override
  void dispose() {
    _textCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = OxyPalette.of(context);
    final chat = ref.watch(chatControllerProvider);
    final streaming = chat.status == ChatStatus.streaming;
    final deepThink = ref.watch(deepThinkProvider);
    final hasText = _textCtrl.text.trim().isNotEmpty;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 模式胶囊行
          Row(
            children: [
              _ModeCapsule(
                icon: Icons.psychology_outlined,
                label: '深度思考',
                active: deepThink,
                p: p,
                onTap: () => ref.read(deepThinkProvider.notifier).toggle(),
              ),
              const SizedBox(width: 8),
              _ModeCapsule(
                icon: Icons.travel_explore,
                label: '联网搜索',
                active: false,
                enabled: false,
                p: p,
                onTap: () => _notYet(context, '联网搜索将在 M4 提供'),
              ),
              const SizedBox(width: 8),
              _ModeCapsule(
                icon: Icons.article_outlined,
                label: '计划模式',
                active: false,
                enabled: false,
                p: p,
                onTap: () => _notYet(context, '计划模式将在 M4 提供'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // 输入框 + 发送键
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: _textCtrl,
                  focusNode: _focusNode,
                  minLines: 1,
                  maxLines: 6,
                  textInputAction: TextInputAction.send,
                  onSubmitted: streaming ? null : (_) => _send(),
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    hintText: '给 OxygenCode 发消息…',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _SendButton(
                streaming: streaming,
                enabled: hasText || streaming,
                p: p,
                onTap: streaming ? () => _stop() : _send,
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _send() {
    final text = _textCtrl.text;
    ref.read(chatControllerProvider.notifier).send(text);
    _textCtrl.clear();
    setState(() {});
  }

  void _stop() {
    ref.read(chatControllerProvider.notifier).stop();
  }

  void _notYet(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}

/// 模式胶囊(DeepSeek 式:激活时淡蓝底 + 蓝字)。
class _ModeCapsule extends StatelessWidget {
  const _ModeCapsule({
    required this.icon,
    required this.label,
    required this.active,
    required this.p,
    required this.onTap,
    this.enabled = true,
  });

  final IconData icon;
  final String label;
  final bool active;
  final bool enabled;
  final OxyPalette p;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final activeColor = enabled ? p.brand : p.textTertiary;
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: enabled ? onTap : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: active
              ? (p.canvas == OxyColors.lightCanvas
                  ? OxyColors.brandSoftLight
                  : OxyColors.brandSoftDark)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: active ? p.brand : p.divider,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: active ? activeColor : p.textTertiary),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: active ? activeColor : p.textTertiary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 三态发送键:发送(有文本)/ 停止(流式中)/ 占位。
class _SendButton extends StatelessWidget {
  const _SendButton({
    required this.streaming,
    required this.enabled,
    required this.p,
    required this.onTap,
  });

  final bool streaming;
  final bool enabled;
  final OxyPalette p;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = streaming
        ? OxyColors.brandPressed
        : (enabled ? OxyColors.brand : p.surface2);
    final fg = streaming || enabled
        ? Colors.white
        : p.textTertiary;
    return InkWell(
      borderRadius: BorderRadius.circular(22),
      onTap: onTap,
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
        alignment: Alignment.center,
        child: Icon(
          streaming ? Icons.stop : Icons.arrow_upward,
          size: 22,
          color: fg,
        ),
      ),
    );
  }
}
