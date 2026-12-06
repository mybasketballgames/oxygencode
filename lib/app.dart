import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'design/theme.dart';
import 'ui/splash/splash_page.dart';

/// 主题模式(跟随系统 / 浅色 / 深色),持久化到本地。
class ThemeModeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() {
    Future.microtask(() => _load());
    return ThemeMode.system;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final v = prefs.getString('oxy.themeMode');
      if (v == 'light') {
        state = ThemeMode.light;
      } else if (v == 'dark') {
        state = ThemeMode.dark;
      }
    } catch (_) {}
  }

  void set(ThemeMode mode) {
    state = mode;
    SharedPreferences.getInstance()
        .then((p) => p.setString('oxy.themeMode', mode.name));
  }
}

final themeModeProvider =
    NotifierProvider<ThemeModeNotifier, ThemeMode>(ThemeModeNotifier.new);

/// OxygenCode 应用根组件。
class OxygencodeApp extends ConsumerWidget {
  const OxygencodeApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(themeModeProvider);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      // 让系统状态栏显示出来并与主题同色,不再是一整条黑边。
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness:
            mode == ThemeMode.dark ? Brightness.light : Brightness.dark,
        statusBarBrightness:
            mode == ThemeMode.dark ? Brightness.dark : Brightness.light,
        systemNavigationBarColor:
            mode == ThemeMode.dark ? const Color(0xFF0F1117) : Colors.white,
        systemNavigationBarIconBrightness:
            mode == ThemeMode.dark ? Brightness.light : Brightness.dark,
      ),
      child: MaterialApp(
      title: 'oxygencode',
      debugShowCheckedModeBanner: false,
      themeMode: mode,
      theme: buildOxyTheme(Brightness.light),
      darkTheme: buildOxyTheme(Brightness.dark),
      home: const SplashPage(),
      ),
    );
  }
}
