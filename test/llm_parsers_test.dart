import 'package:flutter_test/flutter_test.dart';
import 'package:oxygencode/llm/anthropic_client.dart';
import 'package:oxygencode/llm/gemini_client.dart';
import 'package:oxygencode/llm/openai_client.dart';
import 'package:oxygencode/llm/protocol.dart';

void main() {
  group('OpenAI 兼容流解析', () {
    final parser = OpenAiStreamParser();

    test('正文增量', () {
      final events = parser.parse({
        'choices': [
          {'delta': {'content': '你好'}},
        ],
      });
      expect(events, hasLength(1));
      expect(events.first, isA<TextDelta>());
      expect((events.first as TextDelta).text, '你好');
    });

    test('思考增量(DeepSeek reasoning_content)', () {
      final events = parser.parse({
        'choices': [
          {'delta': {'reasoning_content': '推理中'}},
        ],
      });
      expect(events.first, isA<ThinkingDelta>());
    });

    test('思考增量(OpenRouter reasoning)', () {
      final events = parser.parse({
        'choices': [
          {'delta': {'reasoning': '推理中'}},
        ],
      });
      expect(events.first, isA<ThinkingDelta>());
    });

    test('工具调用:开始 + 参数增量', () {
      final start = parser.parse({
        'choices': [
          {
            'delta': {
              'tool_calls': [
                {
                  'index': 0,
                  'id': 'call_1',
                  'function': {'name': 'read_file'},
                },
              ],
            },
          },
        ],
      });
      expect(start, hasLength(1));
      final s = start.first as ToolCallStart;
      expect(s.id, 'call_1');
      expect(s.name, 'read_file');

      final args = parser.parse({
        'choices': [
          {
            'delta': {
              'tool_calls': [
                {
                  'index': 0,
                  'function': {'arguments': '{"path'},
                },
              ],
            },
          },
        ],
      });
      final a = args.first as ToolCallArgsDelta;
      expect(a.argsDelta, '{"path');
    });

    test('上游错误帧', () {
      final events = parser.parse({'error': {'message': 'quota exceeded'}});
      expect(events.first, isA<LlmError>());
    });
  });

  group('Anthropic 流解析', () {
    final parser = AnthropicStreamParser();

    test('text_delta 增量', () {
      final events = parser.parse({
        'type': 'content_block_delta',
        'index': 0,
        'delta': {'type': 'text_delta', 'text': 'Hello'},
      });
      expect((events.first as TextDelta).text, 'Hello');
    });

    test('thinking_delta 增量', () {
      final events = parser.parse({
        'type': 'content_block_delta',
        'index': 0,
        'delta': {'type': 'thinking_delta', 'thinking': 'let me think'},
      });
      expect((events.first as ThinkingDelta).text, 'let me think');
    });

    test('tool_use:开始 + input_json_delta + 停止', () {
      final start = parser.parse({
        'type': 'content_block_start',
        'index': 1,
        'content_block': {'type': 'tool_use', 'id': 'tu_1', 'name': 'grep'},
      });
      final s = start.first as ToolCallStart;
      expect(s.name, 'grep');

      final args = parser.parse({
        'type': 'content_block_delta',
        'index': 1,
        'delta': {'type': 'input_json_delta', 'partial_json': '{"pattern":'},
      });
      expect((args.first as ToolCallArgsDelta).argsDelta, '{"pattern":');

      final done = parser.parse({'type': 'message_stop'});
      expect(done.first, isA<LlmDone>());
    });

    test('message_start / ping 静默', () {
      expect(parser.parse({'type': 'message_start'}), isEmpty);
      expect(parser.parse({'type': 'ping'}), isEmpty);
    });

    test('错误帧', () {
      final events = parser.parse({
        'type': 'error',
        'error': {'message': 'overloaded'},
      });
      expect(events.first, isA<LlmError>());
    });
  });

  group('Gemini 流解析', () {
    final parser = GeminiStreamParser();

    test('正文 part', () {
      final events = parser.parse({
        'candidates': [
          {
            'content': {
              'parts': [
                {'text': 'Hi there'},
              ],
            },
          },
        ],
      });
      expect((events.first as TextDelta).text, 'Hi there');
    });

    test('思考 part(thought 标记)', () {
      final events = parser.parse({
        'candidates': [
          {
            'content': {
              'parts': [
                {'text': 'thinking...', 'thought': true},
              ],
            },
          },
        ],
      });
      expect(events.first, isA<ThinkingDelta>());
    });

    test('finishReason → LlmDone', () {
      final events = parser.parse({
        'candidates': [
          {
            'content': {'parts': []},
            'finishReason': 'STOP',
          },
        ],
      });
      final done = events.whereType<LlmDone>().first;
      expect(done.stopReason, 'STOP');
    });
  });
}
