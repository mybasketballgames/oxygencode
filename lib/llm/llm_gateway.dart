/// LLM 网关门面:按配置的协议把请求路由到对应客户端。
library;

import 'dart:async';

import 'provider_catalog.dart';
import 'protocol.dart';
import 'provider_config.dart';
import 'anthropic_client.dart';
import 'gemini_client.dart';
import 'openai_client.dart';

/// 网关层异常(携带给用户看的消息)。
class LlmException implements Exception {
  LlmException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// 统一入口:上层(Agent 内核 / UI)只与本类交互。
class LlmGateway {
  LlmGateway({required this.config});

  /// 当前生效的供应商配置。
  final ProviderConfig config;

  /// 发起流式补全,返回统一事件流。流必以 [LlmDone] 或 [LlmError] 收尾。
  Stream<LlmEvent> stream(LlmRequest request) {
    switch (config.protocol) {
      case ProviderProtocol.anthropic:
        return AnthropicClient(baseUrl: config.baseUrl, apiKey: config.apiKey)
            .stream(request);
      case ProviderProtocol.openaiCompatible:
        return OpenAiCompatibleClient(
                baseUrl: config.baseUrl, apiKey: config.apiKey)
            .stream(request);
      case ProviderProtocol.gemini:
        return GeminiClient(baseUrl: config.baseUrl, apiKey: config.apiKey)
            .stream(request);
    }
  }

  /// 连通性测试:发送极小请求,成功返回耗时;失败抛 [LlmException]。
  Future<Duration> ping() async {
    final sw = Stopwatch()..start();
    final completer = Completer<void>();
    final request = LlmRequest(
      messages: [
        ChatMessage(role: ChatRole.user, content: '回复:ok'),
      ],
      model: config.model,
      maxTokens: 16,
      temperature: 0,
    );
    late final StreamSubscription<LlmEvent> sub;
    sub = stream(request).listen(
      (event) {
        if (event is LlmError && !completer.isCompleted) {
          completer.completeError(LlmException(event.message));
        }
        if (event is LlmDone && !completer.isCompleted) {
          completer.complete();
        }
      },
      onError: (Object err) {
        if (!completer.isCompleted) {
          completer.completeError(LlmException('连接失败:$err'));
        }
      },
      onDone: () {
        if (!completer.isCompleted) completer.complete();
      },
    );
    try {
      await completer.future;
    } finally {
      await sub.cancel();
    }
    return sw.elapsed;
  }
}
