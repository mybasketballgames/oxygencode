import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:oxygencode/app.dart';

void main() {
  testWidgets('首页冒烟测试:标题、问候语与输入条可见', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: OxygencodeApp()));

    expect(find.text('oxygencode'), findsOneWidget);
    expect(find.textContaining('OxygenCode'), findsWidgets);
    expect(find.text('回答由 AI 生成,仅供参考'), findsOneWidget);
  });
}
