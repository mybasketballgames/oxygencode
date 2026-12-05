import 'package:flutter_test/flutter_test.dart';
import 'package:oxygencode/llm/sse.dart';

void main() {
  group('SSE 行解析', () {
    test('data 行提取载荷', () {
      expect(sseDataPayload('data: {"a":1}'), '{"a":1}');
      expect(sseDataPayload('data:hello'), 'hello');
      expect(sseDataPayload('  data:  spaced  '), 'spaced');
    });

    test('非 data 行返回 null', () {
      expect(sseDataPayload('event: message'), isNull);
      expect(sseDataPayload(': heartbeat'), isNull);
      expect(sseDataPayload(''), isNull);
      expect(sseDataPayload('data:'), isNull);
      expect(sseDataPayload('data:   '), isNull);
    });

    test('OpenAI 结束哨兵常量', () {
      expect(sseDataPayload('data: [DONE]'), '[DONE]');
      expect(kOpenAiDoneSentinel, '[DONE]');
    });
  });
}
