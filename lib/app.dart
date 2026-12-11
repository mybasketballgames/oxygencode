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
    return MaterialApp(
      title: 'oxygencode',
      debugShowCheckedModeBanner: false,
      themeMode: mode,
      theme: buildOxyTheme(Brightness.light),
      darkTheme: buildOxyTheme(Brightness.dark),
      // 状态栏样式必须放在 builder 内:跟随系统时要读平台真实亮度,
      // 外层拿不到 MediaQuery,深色系统下图标亮度会算反,造成"黑边"。
      // builder 随平台亮度变化自动重建,状态栏图标始终可见。
      builder: (context, child) {
        final isDark = switch (mode) {
          ThemeMode.dark => true,
          ThemeMode.light => false,
          ThemeMode.system =>
            MediaQuery.platformBrightnessOf(context) == Brightness.dark,
        };
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness:
                isDark ? Brightness.light : Brightness.dark,
            statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
            systemNavigationBarColor:
                isDark ? const Color(0xFF0F1117) : Colors.white,
            systemNavigationBarIconBrightness:
                isDark ? Brightness.light : Brightness.dark,
          ),
          child: child!,
        );
      },
      home: const SplashPage(),
    );
  }
}
