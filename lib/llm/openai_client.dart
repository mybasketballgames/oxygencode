/// OpenAI 兼容协议客户端(Chat Completions,SSE 流式)。
///
/// 依据 OpenAI 公开 API 规范自行实现,覆盖 OpenAI、DeepSeek、通义千问、
/// 智谱、Kimi、豆包、OpenRouter、Groq、Ollama 等几乎所有 OpenAI 兼容端点。
library;

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import 'multimodal.dart';
import 'protocol.dart';
import 'sse.dart';

/// OpenAI 兼容流式客户端。
class OpenAiCompatibleClient {
  OpenAiCompatibleClient({
    required this.baseUrl,
    required this.apiKey,
    Dio? dio,
  }) : _dio = dio ?? Dio(),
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
    var promptTokens = 0;
    var completionTokens = 0;
    try {
      await for (final line
          in resp.data!.stream
              .cast<List<int>>()
              .transform(utf8.decoder)
              .transform(const LineSplitter())) {
        final payload = sseDataPayload(line);
        if (payload == null) continue;
        if (payload == kOpenAiDoneSentinel) break;
        final json = jsonDecode(payload);
        if (json is Map<String, dynamic>) {
          // 捕获 usage(通常在最后一个 chunk)。
          final usage = json['usage'];
          if (usage is Map<String, dynamic>) {
            promptTokens = int.tryParse(usage['prompt_tokens']?.toString() ?? '') ?? 0;
            completionTokens = int.tryParse(usage['completion_tokens']?.toString() ?? '') ?? 0;
          }
          for (final event in parser.parse(json)) {
            yield event;
          }
        }
      }
      yield LlmDone(
        promptTokens: promptTokens,
        completionTokens: completionTokens,
      );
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
      if (m.role == ChatRole.assistant && (m.toolCalls?.isNotEmpty ?? false)) {
        msgs.add({
          'role': 'assistant',
          if (m.content.isNotEmpty) 'content': m.content,
          'tool_calls': [
            for (final tc in m.toolCalls!)
              {
                'id': tc.id,
                'type': 'function',
                'function': {'name': tc.name, 'arguments': tc.argumentsJson},
              },
          ],
        });
        continue;
      }
      if (m.role == ChatRole.user && (m.attachments?.isNotEmpty ?? false)) {
        final parts = <Map<String, dynamic>>[
          if (m.content.isNotEmpty) {'type': 'text', 'text': m.content},
          for (final a in encodeAttachments(
            m.attachments,
            allowImages: req.enableImageInput,
          ))
            if (a.mime.startsWith('image/'))
              {
                'type': 'image_url',
                'image_url': {'url': 'data:${a.mime};base64,${a.data}'},
              },
        ];
        if (parts.isNotEmpty) {
          msgs.add({'role': 'user', 'content': parts});
          continue;
        }
      }
      msgs.add({'role': m.role.name, 'content': m.content});
    }
    return msgs;
  }
}

/// OpenAI 兼容流数据解析器(纯逻辑,可单测)。
///
/// 工具调用累积特别处理了各家网关的非标实现:
/// - `index` 缺失(部分兼容网关)→ 按顺序自动分配;
/// - 同一帧携带 id+name+完整 arguments → 同时产出 Start 与 ArgsDelta;
/// - 续传帧重发 id/name → 不重复 Start;
/// - 同 index 但不同 id → 视为新调用重新分配,避免参数互相覆盖。
class OpenAiStreamParser {
  /// 已开始的工具调用:有效 index → 调用 id。
  final Map<int, String> _started = {};

  /// 最近一次开始的有效 index(无 index 的续传帧追加到此)。
  int _lastStartedIndex = -1;

  int _autoSeq = 0;

  int _autoIndex() => _autoSeq++;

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
        final fn = Map<String, dynamic>.from(tc['function'] ?? const {});
        final id = tc['id'] as String?;
        final name = fn['name'] as String?;
        final args = fn['arguments'] as String?;
        final hasIdentity =
            (id != null && id.isNotEmpty) || (name != null && name.isNotEmpty);

        // 解析显式 index(兼容数字与字符串两种下发形式)。
        int? idx;
        final rawIdx = tc['index'];
        if (rawIdx is int) {
          idx = rawIdx;
        } else if (rawIdx is num) {
          idx = rawIdx.toInt();
        } else if (rawIdx is String) {
          idx = int.tryParse(rawIdx);
        }

        if (idx != null && _started.containsKey(idx)) {
          final storedId = _started[idx]!;
          final incomingId = (id != null && id.isNotEmpty) ? id : null;
          final isDifferentCall = incomingId != null && incomingId != storedId;
          if (!isDifferentCall) {
            // 续传帧(即使重发 id/name 也不重复 Start)。
            _lastStartedIndex = idx;
            if (args != null && args.isNotEmpty) {
              events.add(ToolCallArgsDelta(index: idx, argsDelta: args));
            }
            continue;
          }
          // 不同 id 视为新调用,走下方新开始逻辑(idx 置空重新分配)。
          idx = null;
        }

        if (hasIdentity) {
          int effective = idx ?? _autoIndex();
          while (_started.containsKey(effective)) {
            effective = _autoIndex();
          }
          final callId = (id != null && id.isNotEmpty) ? id : 'tc${_autoSeq++}';
          _started[effective] = callId;
          _lastStartedIndex = effective;
          events.add(
            ToolCallStart(index: effective, id: callId, name: name ?? ''),
          );
          if (args != null && args.isNotEmpty) {
            // 同帧携带完整参数:Start 与 Args 一并产出(此前会丢参)。
            events.add(ToolCallArgsDelta(index: effective, argsDelta: args));
          }
          continue;
        }

        // 无身份:追加到最近开始的调用;若从未开始则新建。
        int? target = _lastStartedIndex >= 0 ? _lastStartedIndex : null;
        if (target == null || (idx != null && target != idx)) {
          // 指定的 idx 已跟踪则复用,否则新开一个调用。
          if (idx != null && _started.containsKey(idx)) {
            target = idx;
          } else {
            int n = _autoIndex();
            while (_started.containsKey(n)) {
              n = _autoIndex();
            }
            final callId = 'tc${_autoSeq++}';
            _started[n] = callId;
            _lastStartedIndex = n;
            events.add(ToolCallStart(index: n, id: callId, name: ''));
            target = n;
          }
        }
        final finalTarget = target;
        if (args != null && args.isNotEmpty) {
          events.add(ToolCallArgsDelta(index: finalTarget, argsDelta: args));
        }
      }
    }
    return events;
  }
}
