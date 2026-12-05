/// 聊天状态管理:流式对话、思考开关、中断。
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../llm/llm_gateway.dart';
import '../../llm/provider_catalog.dart';
import '../../llm/protocol.dart';
import '../settings/settings_controller.dart';

/// 会话运行状态。
enum ChatStatus { idle, streaming }

/// 聊天页整体状态。
class ChatState {
  const ChatState({
    this.messages = const [],
    this.status = ChatStatus.idle,
    this.error,
  });

  final List<ChatMessage> messages;
  final ChatStatus status;
  final String? error;

  ChatState copyWith({
    List<ChatMessage>? messages,
    ChatStatus? status,
    String? error,
    bool clearError = false,
  }) =>
      ChatState(
        messages: messages ?? this.messages,
        status: status ?? this.status,
        error: clearError ? null : (error ?? this.error),
      );
}

/// "深度思考"模式胶囊开关。
class DeepThinkToggle extends Notifier<bool> {
  @override
  bool build() => false;

  void toggle() => state = !state;
}

final deepThinkProvider =
    NotifierProvider<DeepThinkToggle, bool>(DeepThinkToggle.new);

/// OxygenCode 基础系统提示词(原创实现,后续里程碑按 Agent 内核扩展)。
const String kBaseSystemPrompt = '你是 OxygenCode,一个运行在安卓设备上的 AI '
    '编程助手。请用与用户相同的语言回答;回答保持专业、简洁、结构清晰;'
    '涉及代码时使用 Markdown 代码块并标注语言。';

/// 聊天控制器。
class ChatController extends Notifier<ChatState> {
  StreamSubscription<LlmEvent>? _sub;

  @override
  ChatState build() {
    ref.onDispose(() => _sub?.cancel());
    return const ChatState();
  }

  /// 发送一条用户消息并开始流式回复。
  void send(String text) {
    final content = text.trim();
    if (content.isEmpty || state.status == ChatStatus.streaming) return;

    final config = ref.read(activeConfigProvider);
    if (config == null) {
      state = state.copyWith(error: '请先在设置中添加并选择一个模型供应商');
      return;
    }

    final user = ChatMessage(role: ChatRole.user, content: content);
    final history = [...state.messages, user];
    state = state.copyWith(
      messages: [...history, ChatMessage(role: ChatRole.assistant)],
      status: ChatStatus.streaming,
      clearError: true,
    );

    final deepThink = ref.read(deepThinkProvider);
    final request = LlmRequest(
      messages: history,
      model: config.model,
      system: kBaseSystemPrompt,
      // 开启思考模式时,若为 Anthropic 协议则显式启用扩展思考。
      thinkingBudget:
          deepThink && config.protocol == ProviderProtocol.anthropic ? 4096 : null,
    );

    _sub?.cancel();
    _sub = LlmGateway(config: config).stream(request).listen(_onEvent,
        onError: (Object e) {
      if (state.status == ChatStatus.streaming) {
        state = state.copyWith(
            status: ChatStatus.idle, error: '连接中断:$e');
      }
    });
  }

  /// 中断当前流式回复。
  void stop() {
    _sub?.cancel();
    if (state.status == ChatStatus.streaming) {
      state = state.copyWith(status: ChatStatus.idle);
    }
  }

  /// 清空会话。
  void clear() {
    _sub?.cancel();
    state = const ChatState();
  }

  void _onEvent(LlmEvent event) {
    switch (event) {
      case TextDelta():
        _appendToLastAssistant(content: event.text);
      case ThinkingDelta():
        _appendToLastAssistant(thinking: event.text);
      case LlmError():
        state = state.copyWith(status: ChatStatus.idle, error: event.message);
        _sub?.cancel();
      case LlmDone():
        state = state.copyWith(status: ChatStatus.idle);
      case ToolCallStart():
      case ToolCallArgsDelta():
        // 工具执行在 M2(Agent 内核)启用。
        break;
    }
  }

  void _appendToLastAssistant({String? content, String? thinking}) {
    if (state.messages.isEmpty) return;
    final msgs = [...state.messages];
    final last = msgs.last;
    if (last.role != ChatRole.assistant) return;
    msgs[msgs.length - 1] = ChatMessage(
      role: ChatRole.assistant,
      content: content == null ? last.content : last.content + content,
      thinking: thinking == null
          ? last.thinking
          : (last.thinking ?? '') + thinking,
    );
    state = state.copyWith(messages: msgs);
  }
}

final chatControllerProvider =
    NotifierProvider<ChatController, ChatState>(ChatController.new);
