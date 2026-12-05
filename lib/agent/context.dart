/// 上下文管理:token 估算与自动/手动 compact。
library;

import '../llm/protocol.dart';

/// 上下文管理器。
class ContextManager {
  ContextManager({this.maxContextTokens = 32000, this.keepRecentMessages = 8});

  /// 估算的上下文上限(保守值,避免超出小窗口模型)。
  final int maxContextTokens;

  /// compact 时保留的最近消息数。
  final int keepRecentMessages;

  /// 估算消息列表的总 token(中文≈1 token/字,英文≈4 字符/token)。
  static int estimateTokens(Iterable<ChatMessage> messages) {
    var chars = 0;
    var cjk = 0;
    for (final m in messages) {
      final text = m.content + (m.thinking ?? '');
      for (final t in m.toolCalls ?? const <ToolCallRequest>[]) {
        chars += t.argumentsJson.length;
      }
      for (final r in m.toolResults ?? const <ToolResultPayload>[]) {
        chars += r.content.length;
      }
      for (final code in text.runes) {
        if (code >= 0x2E80) {
          cjk++;
        } else {
          chars++;
        }
      }
    }
    return (cjk * 1.15 + chars / 3.5).round();
  }

  /// 是否需要 compact。
  bool needsCompact(List<ChatMessage> messages) =>
      estimateTokens(messages) > maxContextTokens;

  /// 摘要请求(把旧消息压缩成一段摘要)。
  LlmRequest compactRequest(List<ChatMessage> messages, String model) {
    final keep = messages.length > keepRecentMessages
        ? messages.sublist(messages.length - keepRecentMessages)
        : messages;
    final older = messages.sublist(0, messages.length - keep.length);
    final transcript = StringBuffer();
    for (final m in older) {
      final role = switch (m.role) {
        ChatRole.user => '用户',
        ChatRole.assistant => '助手',
        ChatRole.tool => '工具结果',
        ChatRole.system => '系统',
      };
      transcript.writeln('$role: ${m.content}');
      for (final r in m.toolResults ?? const <ToolResultPayload>[]) {
        transcript.writeln('工具(${r.toolName}): ${_clip(r.content, 400)}');
      }
    }
    return LlmRequest(
      messages: [
        ChatMessage(
          role: ChatRole.user,
          content: '请把以下对话历史压缩为一份简洁摘要,保留:任务目标、已完成的改动(文件与要点)、'
              '关键决定、当前进行中的步骤、未尽事项。直接输出摘要正文,不要寒暄。\n\n---\n$transcript',
        ),
      ],
      model: model,
      maxTokens: 2048,
      temperature: 0.3,
    );
  }

  /// 应用 compact:旧消息 → 一条摘要消息 + 最近消息。
  List<ChatMessage> applyCompact(List<ChatMessage> messages, String summary) {
    final keep = messages.length > keepRecentMessages
        ? messages.sublist(messages.length - keepRecentMessages)
        : messages;
    return [
      ChatMessage(
        role: ChatRole.user,
        content: '[此前对话的摘要]\n$summary\n\n(请基于以上摘要与后续消息继续任务)',
      ),
      ...keep,
    ];
  }

  static String _clip(String s, int n) =>
      s.length <= n ? s : '${s.substring(0, n)}…';
}
