/// LLM 网关统一抽象:消息模型、请求与流式事件。
///
/// 三种上游协议(Anthropic / OpenAI 兼容 / Gemini)的差异被封装在各自
/// 客户端内;上层(Agent 内核与 UI)只面向本文件定义的统一类型。
library;

/// 消息角色。
enum ChatRole { user, assistant, system }

/// 一条会话消息。
class ChatMessage {
  ChatMessage({required this.role, this.content = '', this.thinking});

  /// 消息角色。
  final ChatRole role;

  /// 可见文本内容(流式增量追加)。
  String content;

  /// 模型思考轨迹(流式增量追加,可空)。
  String? thinking;

  ChatMessage copyWith({String? content, String? thinking}) => ChatMessage(
        role: role,
        content: content ?? this.content,
        thinking: thinking ?? this.thinking,
      );
}

/// 一次补全请求。
class LlmRequest {
  const LlmRequest({
    required this.messages,
    required this.model,
    this.system,
    this.maxTokens = 4096,
    this.temperature = 0.7,
    this.thinkingBudget,
  });

  /// 对话历史(含最新的用户消息)。
  final List<ChatMessage> messages;

  /// 模型标识,如 `deepseek-chat`、`claude-sonnet-4-6`。
  final String model;

  /// 系统提示词(协议差异由客户端适配)。
  final String? system;

  /// 最大输出 token 数。
  final int maxTokens;

  /// 采样温度。
  final double temperature;

  /// 思考预算 token 数(仅部分协议/模型支持;null 表示不显式开启)。
  final int? thinkingBudget;
}

/// 统一流事件(所有协议均映射到该集合)。
sealed class LlmEvent {
  const LlmEvent();
}

/// 正文文本增量。
class TextDelta extends LlmEvent {
  const TextDelta(this.text);
  final String text;
}

/// 思考轨迹增量。
class ThinkingDelta extends LlmEvent {
  const ThinkingDelta(this.text);
  final String text;
}

/// 工具调用开始(M2 启用,协议层已统一映射)。
class ToolCallStart extends LlmEvent {
  const ToolCallStart({
    required this.index,
    required this.id,
    required this.name,
  });
  final int index;
  final String id;
  final String name;
}

/// 工具调用参数 JSON 增量(M2 启用)。
class ToolCallArgsDelta extends LlmEvent {
  const ToolCallArgsDelta({required this.index, required this.argsDelta});
  final int index;
  final String argsDelta;
}

/// 流正常结束。
class LlmDone extends LlmEvent {
  const LlmDone({this.stopReason});
  final String? stopReason;
}

/// 流错误(已转译为面向用户的信息)。
class LlmError extends LlmEvent {
  const LlmError(this.message);
  final String message;
}
