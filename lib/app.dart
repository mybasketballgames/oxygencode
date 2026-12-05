import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'design/theme.dart';
import 'ui/home/home_page.dart';

/// 主题模式(跟随系统 / 浅色 / 深色)。设置页接入后持久化。
class ThemeModeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() => ThemeMode.system;

  void set(ThemeMode mode) => state = mode;
}

final themeModeProvider =
    NotifierProvider<ThemeModeNotifier, ThemeMode>(ThemeModeNotifier.new);

/// OxygenCode 应用根组件。
class OxygencodeApp extends ConsumerWidget {
  const OxygencodeApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(themeModeProvider);
    return MaterialApp(
      title: 'oxygencode',
      debugShowCheckedModeBanner: false,
      themeMode: mode,
      theme: buildOxyTheme(Brightness.light),
      darkTheme: buildOxyTheme(Brightness.dark),
      home: const HomePage(),
    );
  }
}
