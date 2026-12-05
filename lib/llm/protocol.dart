/// LLM 网关统一抽象:消息模型、工具协议、请求与流式事件。
///
/// 三种上游协议(Anthropic / OpenAI 兼容 / Gemini)的差异被封装在各自
/// 客户端内;上层(Agent 内核与 UI)只面向本文件定义的统一类型。
library;

import 'dart:convert';

/// 消息角色。tool 角色承载工具执行结果(toolResults)。
enum ChatRole { user, assistant, system, tool }

/// 工具规格(JSON Schema 描述),随请求下发给模型。
class ToolSpec {
  const ToolSpec({
    required this.name,
    required this.description,
    required this.parameters,
  });

  final String name;
  final String description;

  /// JSON Schema 格式的参数描述。
  final Map<String, dynamic> parameters;
}

/// 模型发起的一次工具调用请求。
class ToolCallRequest {
  const ToolCallRequest({
    required this.id,
    required this.name,
    required this.argumentsJson,
  });

  final String id;
  final String name;

  /// 参数 JSON 字符串(流式拼装)。
  final String argumentsJson;

  /// 解析参数;解析失败返回空 Map。
  Map<String, dynamic> parsedArgs() {
    try {
      if (argumentsJson.trim().isEmpty) return <String, dynamic>{};
      final v = jsonDecode(argumentsJson);
      return v is Map<String, dynamic> ? v : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }
}

/// 工具执行结果,随消息回传上游。
class ToolResultPayload {
  const ToolResultPayload({
    required this.toolCallId,
    required this.toolName,
    required this.content,
    this.isError = false,
  });

  final String toolCallId;
  final String toolName;
  final String content;
  final bool isError;
}

/// 一条会话消息。
class ChatMessage {
  ChatMessage({
    required this.role,
    this.content = '',
    this.thinking,
    this.toolCalls,
    this.toolResults,
    this.createdAt,
  });

  /// 消息角色。
  final ChatRole role;

  /// 可见文本内容(流式增量追加)。
  String content;

  /// 模型思考轨迹(流式增量追加,可空)。
  String? thinking;

  /// 助手消息携带的工具调用请求。
  List<ToolCallRequest>? toolCalls;

  /// tool 角色消息携带的执行结果。
  List<ToolResultPayload>? toolResults;

  final DateTime? createdAt;

  ChatMessage copyWith({
    String? content,
    String? thinking,
    List<ToolCallRequest>? toolCalls,
    List<ToolResultPayload>? toolResults,
  }) =>
      ChatMessage(
        role: role,
        content: content ?? this.content,
        thinking: thinking ?? this.thinking,
        toolCalls: toolCalls ?? this.toolCalls,
        toolResults: toolResults ?? this.toolResults,
        createdAt: createdAt,
      );

  // ---------- 持久化 ----------

  Map<String, dynamic> toJson() => {
        'role': role.name,
        'content': content,
        if (thinking != null && thinking!.isNotEmpty) 'thinking': thinking,
        if (toolCalls != null)
          'toolCalls': toolCalls!
              .map((t) => {
                    'id': t.id,
                    'name': t.name,
                    'args': t.argumentsJson,
                  })
              .toList(),
        if (toolResults != null)
          'toolResults': toolResults!
              .map((r) => {
                    'callId': r.toolCallId,
                    'name': r.toolName,
                    'content': r.content,
                    'isError': r.isError,
                  })
              .toList(),
        if (createdAt != null) 'createdAt': createdAt!.toIso8601String(),
      };

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
        role: ChatRole.values.byName(json['role'] as String? ?? 'user'),
        content: json['content'] as String? ?? '',
        thinking: json['thinking'] as String?,
        toolCalls: (json['toolCalls'] as List<dynamic>?)
            ?.whereType<Map>()
            .map((m) => ToolCallRequest(
                  id: m['id'] as String? ?? '',
                  name: m['name'] as String? ?? '',
                  argumentsJson: m['args'] as String? ?? '',
                ))
            .toList(),
        toolResults: (json['toolResults'] as List<dynamic>?)
            ?.whereType<Map>()
            .map((m) => ToolResultPayload(
                  toolCallId: m['callId'] as String? ?? '',
                  toolName: m['name'] as String? ?? '',
                  content: m['content'] as String? ?? '',
                  isError: m['isError'] as bool? ?? false,
                ))
            .toList(),
        createdAt: json['createdAt'] != null
            ? DateTime.tryParse(json['createdAt'] as String)
            : null,
      );
}

/// 一次补全请求。
class LlmRequest {
  const LlmRequest({
    required this.messages,
    required this.model,
    this.system,
    this.maxTokens = 8192,
    this.temperature = 0.7,
    this.thinkingBudget,
    this.tools = const [],
  });

  /// 对话历史(含最新的用户消息与工具结果)。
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

  /// 可用工具规格(空表示纯对话)。
  final List<ToolSpec> tools;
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

/// 工具调用开始。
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

/// 工具调用参数 JSON 增量。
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
