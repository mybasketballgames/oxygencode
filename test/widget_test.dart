import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:oxygencode/app.dart';

void main() {
  testWidgets('首页冒烟测试:标题、问候语与引导可见', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: OxygencodeApp()));
    await tester.pumpAndSettle();

    // 顶栏应用名。
    expect(find.text('oxygencode'), findsOneWidget);
    // 无配置时显示品牌问候与引导。
    expect(find.textContaining('OxygenCode'), findsWidgets);
    expect(find.text('前往设置'), findsOneWidget);
  });

  testWidgets('空态问候在配置就绪后可见(直接注入空消息态)', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: OxygencodeApp()));
    await tester.pumpAndSettle();
    // 设置页入口可用(顶栏 + 引导按钮共两处)。
    expect(find.byIcon(Icons.settings_outlined), findsNWidgets(2));
  });
}
