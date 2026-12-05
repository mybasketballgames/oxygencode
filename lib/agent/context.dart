/// 上下文管理:token 估算 + 阈值压缩(分块断点)。
///
/// 设计共识(对齐主流智能体的公开行为、自研实现):
/// - 允许循环内堆叠,触及窗口阈值(默认 90%)才生成"交接摘要"断点;
/// - 用户消息享有最高保留优先级,原文不动;
/// - 最近若干次工具调用原样保留,减少模型回头重读已压缩内容;
/// - 旧历史由摘要替换(原文保留在会话导出中,可审计)。
library;

import '../llm/protocol.dart';

/// 上下文管理器。
class ContextManager {
  ContextManager({
    this.maxContextTokens = 32000,
    this.keepRecentMessages = 8,
    this.keepRecentToolCalls = 5,
    this.compactThreshold = 0.9,
  });

  /// 估算的上下文上限。
  final int maxContextTokens;

  /// compact 时保留的最近消息数。
  final int keepRecentMessages;

  /// 原样保留的最近工具调用(消息)条数。
  final int keepRecentToolCalls;

  /// 触发压缩的窗口占比(0~1)。
  final double compactThreshold;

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

  /// 是否需要 compact(达到窗口阈值)。
  bool needsCompact(List<ChatMessage> messages) =>
      estimateTokens(messages) >= maxContextTokens * compactThreshold;

  /// 受保护消息下标:所有用户消息 + 最近 N 条工具消息 + 最近消息。
  Set<int> _protectedIndices(List<ChatMessage> messages) {
    final keep = <int>{};
    for (var i = 0; i < messages.length; i++) {
      if (messages[i].role == ChatRole.user) keep.add(i);
      if (messages[i].role == ChatRole.system) keep.add(i);
    }
    final start = messages.length > keepRecentMessages
        ? messages.length - keepRecentMessages
        : 0;
    for (var i = start; i < messages.length; i++) {
      keep.add(i);
    }
    // 最近 N 条工具调用结果原样保留。
    var toolSeen = 0;
    for (var i = messages.length - 1; i >= 0 && toolSeen < keepRecentToolCalls; i--) {
      if (messages[i].role == ChatRole.tool) {
        keep.add(i);
        toolSeen++;
      }
    }
    return keep;
  }

  /// 摘要请求(只压缩不受保护的历史)。
  LlmRequest compactRequest(List<ChatMessage> messages, String model) {
    final protected = _protectedIndices(messages);
    final transcript = StringBuffer();
    for (var i = 0; i < messages.length; i++) {
      if (protected.contains(i)) continue;
      final m = messages[i];
      final role = switch (m.role) {
        ChatRole.user => '用户',
        ChatRole.assistant => '助手',
        ChatRole.tool => '工具结果',
        ChatRole.system => '系统',
      };
      transcript.writeln('$role: ${_clip(m.content, 1200)}');
      for (final r in m.toolResults ?? const <ToolResultPayload>[]) {
        transcript.writeln('工具(${r.toolName}): ${_clip(r.content, 400)}');
      }
    }
    return LlmRequest(
      messages: [
        ChatMessage(
          role: ChatRole.user,
          content: '请把以下对话历史压缩为一份交接摘要,保留:任务目标、用户原始要求、'
              '已完成的改动(文件与要点)、关键决定、当前进行中的步骤、未尽事项。'
              '直接输出摘要正文,不要寒暄。\n\n---\n$transcript',
        ),
      ],
      model: model,
      maxTokens: 2048,
      temperature: 0.3,
    );
  }

  /// 应用 compact:旧历史 → 摘要 + 受保护消息(用户原文/最近工具/最近消息)。
  List<ChatMessage> applyCompact(List<ChatMessage> messages, String summary) {
    final protected = _protectedIndices(messages);
    final result = <ChatMessage>[
      ChatMessage(
        role: ChatRole.system,
        content: '[上下文压缩断点]\n$summary\n\n(旧历史已摘要,用户消息与最近工具调用原样保留)',
      ),
    ];
    for (var i = 0; i < messages.length; i++) {
      if (protected.contains(i)) result.add(messages[i]);
    }
    return result;
  }

  static String _clip(String s, int n) =>
      s.length <= n ? s : '${s.substring(0, n)}…';
}
