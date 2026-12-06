/// Google Gemini 协议客户端(streamGenerateContent,SSE 流式)。
///
/// 依据 Google 公开 API 文档自行实现;思考内容通过 part.thought 标记。
library;

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import 'multimodal.dart';
import 'protocol.dart';
import 'sse.dart';

/// Gemini 流式客户端。
class GeminiClient {
  GeminiClient({required this.baseUrl, required this.apiKey, Dio? dio})
    : _dio = dio ?? Dio(),
      apiBase = baseUrl.replaceAll(RegExp(r'/+$'), '');

  final String baseUrl;
  final String apiKey;
  final String apiBase;
  final Dio _dio;

  String endpointFor(String model) =>
      '$apiBase/v1beta/models/$model:streamGenerateContent?alt=sse';

  /// 统一消息 → Gemini contents(含 functionCall / functionResponse)。
  List<Map<String, dynamic>> _toApiContents(LlmRequest req) {
    final contents = <Map<String, dynamic>>[];
    for (final m in req.messages) {
      if (m.role == ChatRole.system) continue;
      if (m.role == ChatRole.tool) {
        contents.add({
          'role': 'function',
          'parts': [
            for (final r in m.toolResults ?? const <ToolResultPayload>[])
              {
                'functionResponse': {
                  'name': r.toolName,
                  'response': {'result': r.content, 'isError': r.isError},
                },
              },
          ],
        });
        continue;
      }
      if (m.role == ChatRole.assistant && (m.toolCalls?.isNotEmpty ?? false)) {
        contents.add({
          'role': 'model',
          'parts': [
            if (m.content.isNotEmpty) {'text': m.content},
            for (final tc in m.toolCalls!)
              {
                'functionCall': {
                  'name': tc.name,
                  'args': _tryParseArgs(tc.argumentsJson),
                },
              },
          ],
        });
        continue;
      }
      final parts = <Map<String, dynamic>>[
        if (m.content.isNotEmpty) {'text': m.content},
      ];
      if (m.role == ChatRole.user) {
        for (final a in encodeAttachments(
          m.attachments,
          allowImages: req.enableImageInput,
        )) {
          parts.add({
            'inline_data': {'mime_type': a.mime, 'data': a.data},
          });
        }
      }
      contents.add({
        'role': m.role == ChatRole.user ? 'user' : 'model',
        'parts': parts,
      });
    }
    return contents;
  }

  static Map<String, dynamic> _tryParseArgs(String source) {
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
    final body = <String, dynamic>{
      'contents': _toApiContents(req),
      if (req.system != null && req.system!.isNotEmpty)
        'systemInstruction': {
          'parts': [
            {'text': req.system},
          ],
        },
      'generationConfig': {
        'maxOutputTokens': req.maxTokens,
        'temperature': req.temperature,
      },
      if (req.tools.isNotEmpty)
        'tools': [
          {
            'functionDeclarations': [
              for (final t in req.tools)
                {
                  'name': t.name,
                  'description': t.description,
                  'parameters': t.parameters,
                },
            ],
          },
        ],
    };

    Response<ResponseBody> resp;
    try {
      resp = await _dio.post<ResponseBody>(
        endpointFor(req.model),
        options: Options(
          responseType: ResponseType.stream,
          sendTimeout: const Duration(seconds: 30),
          headers: {
            'x-goog-api-key': apiKey,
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

    final parser = GeminiStreamParser();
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

/// Gemini 流数据解析器(纯逻辑,可单测)。
class GeminiStreamParser {
  int _callSeq = 0;

  /// 把一条 `data:` JSON 帧映射为零或多个统一事件。
  List<LlmEvent> parse(Map<String, dynamic> json) {
    final events = <LlmEvent>[];
    if (json['error'] != null) {
      return [LlmError('上游错误:${jsonEncode(json['error'])}')];
    }
    final candidates = json['candidates'];
    if (candidates is List && candidates.isNotEmpty) {
      final candidate = Map<String, dynamic>.from(candidates.first as Map);
      final content = candidate['content'];
      if (content is Map) {
        final parts = content['parts'];
        if (parts is List) {
          for (final raw in parts.whereType<Map>()) {
            final part = Map<String, dynamic>.from(raw);
            final call = part['functionCall'];
            if (call is Map) {
              // Gemini 不返回调用 id,以序号生成。
              final id = 'gc_${_callSeq++}';
              final name = call['name'] as String? ?? '';
              final args = call['args'];
              final argsJson = args is Map ? jsonEncode(args) : '{}';
              events.add(ToolCallStart(index: _callSeq, id: id, name: name));
              if (argsJson != '{}') {
                events.add(
                  ToolCallArgsDelta(index: _callSeq, argsDelta: argsJson),
                );
              }
              continue;
            }
            final text = part['text'] as String? ?? '';
            if (text.isEmpty) continue;
            if (part['thought'] == true) {
              events.add(ThinkingDelta(text));
            } else {
              events.add(TextDelta(text));
            }
          }
        }
      }
      final finish = candidate['finishReason'];
      if (finish != null) {
        events.add(LlmDone(stopReason: finish.toString()));
      }
    }
    return events;
  }
}
