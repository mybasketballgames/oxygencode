/// Google Gemini 协议客户端(streamGenerateContent,SSE 流式)。
///
/// 依据 Google 公开 API 文档自行实现;思考内容通过 part.thought 标记。
library;

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import 'protocol.dart';
import 'sse.dart';

/// Gemini 流式客户端。
class GeminiClient {
  GeminiClient({
    required this.baseUrl,
    required this.apiKey,
    Dio? dio,
  })  : _dio = dio ?? Dio(),
        apiBase = baseUrl.replaceAll(RegExp(r'/+$'), '');

  final String baseUrl;
  final String apiKey;
  final String apiBase;
  final Dio _dio;

  String endpointFor(String model) =>
      '$apiBase/v1beta/models/$model:streamGenerateContent?alt=sse';

  /// 发起流式请求,产出统一事件流。
  Stream<LlmEvent> stream(LlmRequest req) async* {
    final body = <String, dynamic>{
      'contents': [
        for (final m in req.messages)
          if (m.role != ChatRole.system)
            {
              'role': m.role == ChatRole.user ? 'user' : 'model',
              'parts': [
                {'text': m.content},
              ],
            },
      ],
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
          in resp.data!.stream.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter())) {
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
