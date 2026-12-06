/// Anthropic Messages 协议客户端(SSE 流式)。
///
/// 依据 Anthropic 公开 API 文档自行实现,支持 text / thinking /
/// tool_use 三类内容块的增量映射。
library;

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import 'multimodal.dart';
import 'protocol.dart';
import 'sse.dart';

/// Anthropic 流式客户端。
class AnthropicClient {
  AnthropicClient({
    required this.baseUrl,
    required this.apiKey,
    this.version = '2023-06-01',
    Dio? dio,
  }) : _dio = dio ?? Dio(),
       endpoint = '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/v1/messages';

  final String baseUrl;
  final String apiKey;
  final String version;
  final String endpoint;
  final Dio _dio;

  /// 统一消息 → Anthropic content blocks(含 tool_use / tool_result)。
  List<Map<String, dynamic>> _toApiMessages(LlmRequest req) {
    final msgs = <Map<String, dynamic>>[];
    for (final m in req.messages) {
      if (m.role == ChatRole.system) continue;
      if (m.role == ChatRole.tool) {
        msgs.add({
          'role': 'user',
          'content': [
            for (final r in m.toolResults ?? const <ToolResultPayload>[])
              {
                'type': 'tool_result',
                'tool_use_id': r.toolCallId,
                'content': r.content,
                if (r.isError) 'is_error': true,
              },
          ],
        });
        continue;
      }
      if (m.role == ChatRole.assistant && (m.toolCalls?.isNotEmpty ?? false)) {
        msgs.add({
          'role': 'assistant',
          'content': [
            if (m.content.isNotEmpty) {'type': 'text', 'text': m.content},
            for (final tc in m.toolCalls!)
              {
                'type': 'tool_use',
                'id': tc.id,
                'name': tc.name,
                'input': _tryParseJson(tc.argumentsJson),
              },
          ],
        });
        continue;
      }
      final blocks = <Map<String, dynamic>>[
        if (m.content.isNotEmpty) {'type': 'text', 'text': m.content},
      ];
      if (m.role == ChatRole.user) {
        for (final a in encodeAttachments(
          m.attachments,
          allowImages: req.enableImageInput,
        )) {
          blocks.add(
            a.mime.startsWith('image/')
                ? {
                    'type': 'image',
                    'source': {
                      'type': 'base64',
                      'media_type': a.mime,
                      'data': a.data,
                    },
                  }
                : {
                    'type': 'document',
                    'source': {
                      'type': 'base64',
                      'media_type': a.mime,
                      'data': a.data,
                    },
                  },
          );
        }
      }
      msgs.add({
        'role': m.role == ChatRole.user ? 'user' : 'assistant',
        'content': blocks,
      });
    }
    return msgs;
  }

  static dynamic _tryParseJson(String source) {
    try {
      if (source.trim().isEmpty) return <String, dynamic>{};
      final v = jsonDecode(source);
      return v is Map<String, dynamic> ? v : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  /// 发起流式请求,产出统一事件流。
  Stream<LlmEvent> stream(LlmRequest req) async* {
    // 开启扩展思考时,思考 token 计入 max_tokens,且 temperature 必须省略。
    final thinking = req.thinkingBudget;
    final body = <String, dynamic>{
      'model': req.model,
      'max_tokens': thinking != null ? req.maxTokens + thinking : req.maxTokens,
      'stream': true,
      'messages': _toApiMessages(req),
      if (req.system != null && req.system!.isNotEmpty) 'system': req.system,
      if (thinking != null)
        'thinking': {'type': 'enabled', 'budget_tokens': thinking},
      if (thinking == null) 'temperature': req.temperature,
      if (req.tools.isNotEmpty)
        'tools': [
          for (final t in req.tools)
            {
              'name': t.name,
              'description': t.description,
              'input_schema': t.parameters,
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
            'x-api-key': apiKey,
            'anthropic-version': version,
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

    final parser = AnthropicStreamParser();
    try {
      await for (final line
          in resp.data!.stream
              .cast<List<int>>()
              .transform(utf8.decoder)
              .transform(const LineSplitter())) {
        final payload = sseDataPayload(line);
        if (payload == null) continue;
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
}

/// Anthropic 流数据解析器(纯逻辑,可单测)。
class AnthropicStreamParser {
  String? _stopReason;
  final Set<int> _toolBlocks = {};

  /// 把一条 `data:` JSON 帧映射为零或多个统一事件。
  List<LlmEvent> parse(Map<String, dynamic> json) {
    switch (json['type']) {
      case 'error':
        final err = json['error'];
        final msg = err is Map ? err['message'] : err.toString();
        return [LlmError('上游错误:$msg')];
      case 'content_block_start':
        final block = Map<String, dynamic>.from(json['content_block'] as Map);
        final index = (json['index'] as int?) ?? 0;
        if (block['type'] == 'tool_use') {
          _toolBlocks.add(index);
          return [
            ToolCallStart(
              index: index,
              id: block['id'] as String? ?? '',
              name: block['name'] as String? ?? '',
            ),
          ];
        }
        return const [];
      case 'content_block_delta':
        final delta = Map<String, dynamic>.from(json['delta'] as Map);
        final index = (json['index'] as int?) ?? 0;
        switch (delta['type']) {
          case 'text_delta':
            final text = delta['text'] as String? ?? '';
            return text.isEmpty ? const [] : [TextDelta(text)];
          case 'thinking_delta':
            final text = delta['thinking'] as String? ?? '';
            return text.isEmpty ? const [] : [ThinkingDelta(text)];
          case 'input_json_delta':
            final args = delta['partial_json'] as String? ?? '';
            if (args.isEmpty || !_toolBlocks.contains(index)) {
              return const [];
            }
            return [ToolCallArgsDelta(index: index, argsDelta: args)];
          default:
            return const [];
        }
      case 'message_delta':
        final delta = json['delta'];
        if (delta is Map && delta['stop_reason'] != null) {
          _stopReason = delta['stop_reason'] as String;
        }
        return const [];
      case 'message_stop':
        return [LlmDone(stopReason: _stopReason)];
      default:
        // message_start / content_block_stop / ping 等。
        return const [];
    }
  }
}
