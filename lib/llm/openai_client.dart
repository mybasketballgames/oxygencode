/// OpenAI 兼容协议客户端(Chat Completions,SSE 流式)。
///
/// 依据 OpenAI 公开 API 规范自行实现,覆盖 OpenAI、DeepSeek、通义千问、
/// 智谱、Kimi、豆包、OpenRouter、Groq、Ollama 等几乎所有 OpenAI 兼容端点。
library;

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import 'protocol.dart';
import 'sse.dart';

/// OpenAI 兼容流式客户端。
class OpenAiCompatibleClient {
  OpenAiCompatibleClient({
    required this.baseUrl,
    required this.apiKey,
    Dio? dio,
  })  : _dio = dio ?? Dio(),
        endpoint = '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/chat/completions';

  final String baseUrl;
  final String apiKey;
  final String endpoint;
  final Dio _dio;

  /// 发起流式请求,产出统一事件流。
  Stream<LlmEvent> stream(LlmRequest req) async* {
    final body = <String, dynamic>{
      'model': req.model,
      'stream': true,
      'messages': _toApiMessages(req),
      'max_tokens': req.maxTokens,
      'temperature': req.temperature,
      if (req.tools.isNotEmpty)
        'tools': [
          for (final t in req.tools)
            {
              'type': 'function',
              'function': {
                'name': t.name,
                'description': t.description,
                'parameters': t.parameters,
              },
            },
        ],
    };

    Response<ResponseBody> resp;
    try {
      resp = await _dio.post<ResponseBody>(
        endpoint,
        options: Options(
          responseType: ResponseType.stream,
          sendTimeout: const Duration(seconds: 30),
          headers: {
            'Authorization': 'Bearer $apiKey',
            'Content-Type': 'application/json',
            'Accept': 'text/event-stream',
          },
        ),
        data: body,
      );
    } on DioException catch (e) {
      yield LlmError(friendlyDioError(e));
      return;
    }

    final parser = OpenAiStreamParser();
    try {
      await for (final line
          in resp.data!.stream.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter())) {
        final payload = sseDataPayload(line);
        if (payload == null) continue;
        if (payload == kOpenAiDoneSentinel) break;
        final json = jsonDecode(payload);
        if (json is Map<String, dynamic>) {
          for (final event in parser.parse(json)) {
            yield event;
          }
        }
      }
      yield const LlmDone();
    } catch (e) {
      yield LlmError('流式响应中断:${e.toString()}');
    }
  }

  /// 统一消息 → OpenAI 兼容消息(含工具调用与结果)。
  List<Map<String, dynamic>> _toApiMessages(LlmRequest req) {
    final msgs = <Map<String, dynamic>>[];
    if (req.system != null && req.system!.isNotEmpty) {
      msgs.add({'role': 'system', 'content': req.system});
    }
    for (final m in req.messages) {
      if (m.role == ChatRole.system) {
        msgs.add({'role': 'system', 'content': m.content});
        continue;
      }
      if (m.role == ChatRole.tool) {
        for (final r in m.toolResults ?? const <ToolResultPayload>[]) {
          msgs.add({
            'role': 'tool',
            'tool_call_id': r.toolCallId,
            'content': r.content,
          });
        }
        continue;
      }
      if (m.role == ChatRole.assistant &&
          (m.toolCalls?.isNotEmpty ?? false)) {
        msgs.add({
          'role': 'assistant',
          if (m.content.isNotEmpty) 'content': m.content,
          'tool_calls': [
            for (final tc in m.toolCalls!)
              {
                'id': tc.id,
                'type': 'function',
                'function': {
                  'name': tc.name,
                  'arguments': tc.argumentsJson,
                },
              },
          ],
        });
        continue;
      }
      msgs.add({'role': m.role.name, 'content': m.content});
    }
    return msgs;
  }
}

/// OpenAI 兼容流数据解析器(纯逻辑,可单测)。
class OpenAiStreamParser {
  final Map<int, bool> _toolStarted = {};

  /// 把一条 `data:` JSON 帧映射为零或多个统一事件。
  List<LlmEvent> parse(Map<String, dynamic> json) {
    if (json['error'] != null) {
      return [LlmError('上游错误:${jsonEncode(json['error'])}')];
    }
    final choices = json['choices'];
    if (choices is! List || choices.isEmpty) return const [];
    final delta = (choices.first as Map)['delta'];
    if (delta == null) return const [];
    final d = Map<String, dynamic>.from(delta);

    final events = <LlmEvent>[];
    // 思考内容:DeepSeek 为 reasoning_content,OpenRouter 为 reasoning。
    final reasoning = (d['reasoning_content'] ?? d['reasoning']) as String?;
    if (reasoning != null && reasoning.isNotEmpty) {
      events.add(ThinkingDelta(reasoning));
    }
    final content = d['content'] as String?;
    if (content != null && content.isNotEmpty) {
      events.add(TextDelta(content));
    }
    final toolCalls = d['tool_calls'];
    if (toolCalls is List) {
      for (final raw in toolCalls.whereType<Map>()) {
        final tc = Map<String, dynamic>.from(raw);
        final index = (tc['index'] as int?) ?? 0;
        final fn = Map<String, dynamic>.from(tc['function'] ?? const {});
        final id = tc['id'] as String?;
        final name = fn['name'] as String?;
        if ((id != null && id.isNotEmpty) || (name != null && name.isNotEmpty)) {
          _toolStarted[index] = true;
          events.add(ToolCallStart(
            index: index,
            id: id ?? '',
            name: name ?? '',
          ));
        } else if (_toolStarted[index] ?? false) {
          final args = fn['arguments'] as String?;
          if (args != null && args.isNotEmpty) {
            events.add(ToolCallArgsDelta(index: index, argsDelta: args));
          }
        }
      }
    }
    return events;
  }
}
