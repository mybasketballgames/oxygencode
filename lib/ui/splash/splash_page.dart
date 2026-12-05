/// 启动页:Logo + 环境校验 + 引导分流(首次→欢迎配置,否则→会话主页)。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../design/tokens.dart';
import '../../design/logo.dart';
import '../../linux_env/linux_env_manager.dart';
import '../../plugins/plugin_manager.dart';
import '../onboarding/onboarding_page.dart';
import '../home/home_page.dart';

/// 启动页。
class SplashPage extends ConsumerStatefulWidget {
  const SplashPage({super.key});

  @override
  ConsumerState<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends ConsumerState<SplashPage> {
  String _status = '正在初始化…';
  bool _envReady = false;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    // 校验/恢复 Linux 环境(带超时,任何异常都不阻塞进入应用)。
    setState(() => _status = '正在校验 Ubuntu 环境…');
    try {
      await LinuxEnvManager.instance.restore()
          .timeout(const Duration(milliseconds: 800));
      _envReady = LinuxEnvManager.instance.current.ready;
    } catch (_) {}

    setState(() => _status =
        _envReady ? 'Ubuntu 环境就绪' : 'Linux 环境未安装(可稍后在设置中安装)');

    // 加载插件扩展点(不等待完成,避免平台通道在无 UI 环境阻塞)。
    try {
      PluginManager.instance.loadInstalled().catchError((_) {});
    } catch (_) {}

    setState(() => _done = true);

    // 读取引导标记(带超时防挂;失败视为首次使用)。
    bool onboarded = false;
    try {
      final prefs = await SharedPreferences.getInstance()
          .timeout(const Duration(milliseconds: 800));
      onboarded = prefs.getBool('oxy.onboarded') ?? false;
    } catch (_) {
      onboarded = false;
    }

    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (!mounted) return;

    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) =>
            onboarded ? const HomePage() : const OnboardingPage(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = OxyPalette.of(context);
    return Scaffold(
      backgroundColor: p.canvas,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const OxyLogo(size: 96),
            const SizedBox(height: 20),
            Text(
              'OxygenCode',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: p.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '手机端 AI 编程智能体',
              style: TextStyle(fontSize: 12, color: p.textTertiary),
            ),
            const SizedBox(height: 36),
            if (!_done)
              SizedBox(
                width: 22,
                height: 22,
                child:
                    CircularProgressIndicator(strokeWidth: 2, color: p.brand),
              ),
            const SizedBox(height: 10),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _envReady ? Icons.check_circle : Icons.cloud_download_outlined,
                  size: 14,
                  color: _envReady ? OxyColors.success : p.textTertiary,
                ),
                const SizedBox(width: 6),
                Text(
                  _status,
                  style: TextStyle(fontSize: 12, color: p.textSecondary),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
