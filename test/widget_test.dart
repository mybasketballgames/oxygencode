import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:oxygencode/app.dart';

void main() {
  testWidgets('启动分流:无引导标记 → 进入分步引导(第1步欢迎)', (tester) async {
    SharedPreferences.setMockInitialValues(const {});
    await tester.pumpWidget(const ProviderScope(child: OxygencodeApp()));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(find.textContaining('欢迎使用'), findsWidgets);
    expect(find.byType(PageView), findsOneWidget);
    expect(find.text('下一步'), findsOneWidget);
    expect(find.text('跳过'), findsOneWidget);
  });

  testWidgets('启动分流:有引导标记 → 进入会话主页', (tester) async {
    SharedPreferences.setMockInitialValues(const {'oxy.onboarded': true});
    await tester.pumpWidget(const ProviderScope(child: OxygencodeApp()));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    // 顶栏应用名与空态问候。
    expect(find.text('oxygencode'), findsOneWidget);
    expect(find.textContaining('OxygenCode'), findsWidgets);
    expect(find.text('前往设置'), findsOneWidget);
  });
}
