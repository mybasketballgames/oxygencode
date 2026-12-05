import 'package:flutter_test/flutter_test.dart';
import 'package:oxygencode/llm/openai_client.dart';
import 'package:oxygencode/llm/protocol.dart';

void main() {
  group('OpenAI 工具调用流解析(丢参回归)', () {
    test('标准流:index 0 开始 + 后续 args 增量', () {
      final p = OpenAiStreamParser();
      final ev = [
        ...p.parse({
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'index': 0,
                    'id': 'call_1',
                    'function': {'name': 'Glob', 'arguments': ''},
                  },
                ],
              },
            },
          ],
        }),
        ...p.parse({
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'index': 0,
                    'function': {'arguments': '{"pat'},
                  },
                ],
              },
            },
          ],
        }),
        ...p.parse({
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'index': 0,
                    'function': {'arguments': 'tern":"x"}'},
                  },
                ],
              },
            },
          ],
        }),
      ];
      final starts = ev.whereType<ToolCallStart>().toList();
      final args = ev.whereType<ToolCallArgsDelta>().map((e) => e.argsDelta).join();
      expect(starts, hasLength(1));
      expect(args, '{"pattern":"x"}');
    });

    test('非标流:index 缺失 + 单帧含 id/name/完整 arguments', () {
      final p = OpenAiStreamParser();
      final ev = p.parse({
        'choices': [
          {
            'delta': {
              'tool_calls': [
                {
                  'id': 'call_a',
                  'function': {
                    'name': 'Read',
                    'arguments': '{"file_path":"a.dart"}',
                  },
                },
              ],
            },
          },
        ],
      });
      final starts = ev.whereType<ToolCallStart>().toList();
      final args = ev.whereType<ToolCallArgsDelta>().map((e) => e.argsDelta).join();
      expect(starts, hasLength(1));
      expect(starts.first.name, 'Read');
      expect(args, '{"file_path":"a.dart"}');
    });

    test('并行调用:index 缺失时不得互相覆盖', () {
      final p = OpenAiStreamParser();
      final ev = <LlmEvent>[];
      // 三个调用依次完整下发,均无 index(问题网关形态)。
      for (var i = 0; i < 3; i++) {
        ev.addAll(p.parse({
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'id': 'call_$i',
                    'function': {
                      'name': 'Glob',
                      'arguments': '{"pattern":"p$i"}',
                    },
                  },
                ],
              },
            },
          ],
        }));
      }
      final starts = ev.whereType<ToolCallStart>().toList();
      final argsByIndex = <int, String>{};
      for (final e in ev.whereType<ToolCallArgsDelta>()) {
        argsByIndex[e.index] = (argsByIndex[e.index] ?? '') + e.argsDelta;
      }
      expect(starts, hasLength(3));
      // 三个调用各自拥有独立 index 与完整参数。
      expect(argsByIndex.length, 3);
      final argValues = argsByIndex.values.toSet();
      expect(argValues.contains('{"pattern":"p0"}'), isTrue);
      expect(argValues.contains('{"pattern":"p1"}'), isTrue);
      expect(argValues.contains('{"pattern":"p2"}'), isTrue);
    });

    test('每帧重发 id 的网关:参数按 id 归属不串线', () {
      final p = OpenAiStreamParser();
      final ev = <LlmEvent>[];
      ev.addAll(p.parse({
        'choices': [
          {
            'delta': {
              'tool_calls': [
                {
                  'index': 0,
                  'id': 'call_x',
                  'function': {'name': 'Read', 'arguments': '{"file_'},
                },
              ],
            },
          },
        ],
      }));
      // 同 index 但携带不同 id 的新调用 → 分配新 index。
      ev.addAll(p.parse({
        'choices': [
          {
            'delta': {
              'tool_calls': [
                {
                  'index': 0,
                  'id': 'call_y',
                  'function': {'name': 'Read', 'arguments': '{"file_'},
                },
              ],
            },
          },
        ],
      }));
      // call_x 的续传帧。
      ev.addAll(p.parse({
        'choices': [
          {
            'delta': {
              'tool_calls': [
                {
                  'index': 0,
                  'id': 'call_x',
                  'function': {'arguments': 'path":"a"}'},
                },
              ],
            },
          },
        ],
      }));
      final starts = ev.whereType<ToolCallStart>().toList();
      expect(starts, hasLength(2));
      final argsByIndex = <int, String>{};
      for (final e in ev.whereType<ToolCallArgsDelta>()) {
        argsByIndex[e.index] = (argsByIndex[e.index] ?? '') + e.argsDelta;
      }
      expect(argsByIndex[0], '{"file_path":"a"}');
      expect(argsByIndex.containsKey(1), isTrue);
      expect(argsByIndex[1], '{"file_');
    });
  });
}
