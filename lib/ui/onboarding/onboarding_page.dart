/// 首次启动引导:欢迎 → 工具链 → 主题 → 供应商 → 权限,分页显示。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../agent/permissions.dart';
import '../../app.dart' show themeModeProvider;
import '../../design/logo.dart';
import '../../design/tokens.dart';
import '../../features/chat/chat_controller.dart' show permissionModeProvider;
import '../../features/settings/env_page.dart';
import '../../features/settings/settings_controller.dart'
    show providerConfigListProvider;
import '../../features/settings/settings_page.dart';
import '../home/home_page.dart';

/// 引导页。
class OnboardingPage extends ConsumerStatefulWidget {
  const OnboardingPage({super.key});

  @override
  ConsumerState<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends ConsumerState<OnboardingPage> {
  final PageController _controller = PageController();
  int _page = 0;

  static const _titles = ['欢迎使用', '工具链', '界面主题', '模型供应商', '权限设置'];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _next() {
    if (_page < 4) {
      _controller.nextPage(
          duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
    } else {
      _finish();
    }
  }

  Future<void> _finish() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('oxy.onboarded', true);
    } catch (_) {}
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(builder: (_) => const HomePage()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = OxyPalette.of(context);
    return Scaffold(
      backgroundColor: p.canvas,
      appBar: AppBar(
        title: Text('${_titles[_page]} (${_page + 1}/5)'),
        actions: [
          if (_page < 4)
            TextButton(
              onPressed: _finish,
              child: Text('跳过',
                  style: TextStyle(fontSize: 13, color: p.textTertiary)),
            ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: PageView(
              controller: _controller,
              physics: const NeverScrollableScrollPhysics(),
              onPageChanged: (i) => setState(() => _page = i),
              children: const [
                _WelcomeStep(),
                _ToolchainStep(),
                _ThemeStep(),
                _ProviderStep(),
                _PermissionStep(),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Row(
              children: [
                if (_page > 0)
                  TextButton(
                    onPressed: () => _controller.previousPage(
                        duration: const Duration(milliseconds: 260),
                        curve: Curves.easeOutCubic),
                    child: const Text('上一步'),
                  ),
                const Spacer(),
                FilledButton(
                  style:
                      FilledButton.styleFrom(backgroundColor: OxyColors.brand),
                  onPressed: _next,
                  child: Text(_page == 4 ? '开始使用' : '下一步'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 第 1 步:欢迎。
class _WelcomeStep extends StatelessWidget {
  const _WelcomeStep();

  @override
  Widget build(BuildContext context) {
    final p = OxyPalette.of(context);
    return Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const OxyLogo(size: 110),
          const SizedBox(height: 26),
          Text('你好,我是 OxygenCode',
              style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: p.textPrimary)),
          const SizedBox(height: 12),
          Text(
            '一部手机就是一台开发机:内置 Ubuntu 环境的 AI 编程智能体,\n'
            '可读写文件、执行命令、运行构建,还能通过插件无限扩展。',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, height: 1.7, color: p.textSecondary),
          ),
        ],
      ),
    );
  }
}

/// 第 2 步:工具链(Linux 环境)。
class _ToolchainStep extends StatelessWidget {
  const _ToolchainStep();

  @override
  Widget build(BuildContext context) {
    final p = OxyPalette.of(context);
    return Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(Icons.cloud_download_outlined, color: OxyColors.brand, size: 26),
            const SizedBox(width: 10),
            Text('Linux 工具链',
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary)),
          ]),
          const SizedBox(height: 14),
          Text(
            'Bash 执行与终端依赖一个免 root 的 Ubuntu 环境(约 80MB,国内镜像自动选择)。\n\n'
            '• 现在安装:稍后自动进入安装页\n'
            '• 跳过:之后在 设置 → Linux 环境 随时安装\n\n'
            '不安装也能正常对话、读写工作区文件与联网检索。',
            style: TextStyle(fontSize: 13, height: 1.7, color: p.textSecondary),
          ),
          const SizedBox(height: 22),
          Center(
            child: OutlinedButton.icon(
              icon: const Icon(Icons.terminal, size: 18),
              label: const Text('前往安装 / 稍后跳过'),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const LinuxEnvPage()),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 第 3 步:主题。
class _ThemeStep extends ConsumerWidget {
  const _ThemeStep();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = OxyPalette.of(context);
    final mode = ref.watch(themeModeProvider);
    Widget chip(ThemeMode v, String label, IconData icon) {
      final selected = mode == v;
      return ChoiceChip(
        avatar: Icon(icon, size: 15, color: selected ? Colors.white : p.textSecondary),
        label: Text(label),
        selected: selected,
        showCheckmark: false,
        selectedColor: OxyColors.brand,
        backgroundColor: p.surface1,
        labelStyle: TextStyle(
            fontSize: 13, color: selected ? Colors.white : p.textSecondary),
        onSelected: (_) =>
            ref.read(themeModeProvider.notifier).set(v),
      );
    }

    return Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(children: [
            Icon(Icons.palette_outlined, color: OxyColors.brand, size: 26),
            const SizedBox(width: 10),
            Text('界面主题',
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary)),
          ]),
          const SizedBox(height: 14),
          Text(
            '深色主题下应用图标与 Logo 会自动切换为深色版本。',
            style: TextStyle(fontSize: 13, color: p.textTertiary),
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 10,
            children: [
              chip(ThemeMode.system, '跟随系统', Icons.contrast),
              chip(ThemeMode.light, '浅色', Icons.light_mode_outlined),
              chip(ThemeMode.dark, '深色', Icons.dark_mode_outlined),
            ],
          ),
        ],
      ),
    );
  }
}

/// 第 4 步:供应商。
class _ProviderStep extends ConsumerStatefulWidget {
  const _ProviderStep();

  @override
  ConsumerState<_ProviderStep> createState() => _ProviderStepState();
}

class _ProviderStepState extends ConsumerState<_ProviderStep> {
  @override
  Widget build(BuildContext context) {
    final p = OxyPalette.of(context);
    final configs = ref.watch(providerConfigListProvider);
    return Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(Icons.key_outlined, color: OxyColors.brand, size: 26),
            const SizedBox(width: 10),
            Text('模型供应商',
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary)),
          ]),
          const SizedBox(height: 14),
          Text(
            '内置 28+ 国内外模板(Anthropic / OpenAI 兼容 / Gemini)。\n'
            'API Key 仅保存在本机并加密存储。\n\n'
            '当前已配置:${configs.length} 个供应商。',
            style: TextStyle(fontSize: 13, height: 1.7, color: p.textSecondary),
          ),
          const SizedBox(height: 22),
          Center(
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: OxyColors.brand),
              icon: const Icon(Icons.add, size: 18),
              label: Text(configs.isEmpty ? '添加供应商' : '继续配置 / 查看'),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SettingsPage()),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 第 5 步:权限。
class _PermissionStep extends ConsumerWidget {
  const _PermissionStep();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = OxyPalette.of(context);
    final mode = ref.watch(permissionModeProvider);
    return Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(Icons.shield_outlined, color: OxyColors.brand, size: 26),
            const SizedBox(width: 10),
            Text('权限设置',
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary)),
          ]),
          const SizedBox(height: 14),
          Text(
            '只读工具始终免确认;写文件与命令按以下默认策略执行,\n'
            '确认弹窗里还可以选择「本次会话允许」。',
            style: TextStyle(fontSize: 13, height: 1.7, color: p.textSecondary),
          ),
          const SizedBox(height: 10),
          RadioGroup<PermissionMode>(
            groupValue: mode,
            onChanged: (v) {
              if (v != null) {
                ref.read(permissionModeProvider.notifier).set(v);
              }
            },
            child: Column(
              children: [
                for (final m in const [
                  PermissionMode.defaultMode,
                  PermissionMode.acceptEdits,
                  PermissionMode.bypassPermissions,
                ])
                  RadioListTile<PermissionMode>(
                    value: m,
                    title: Text(m.label,
                        style: TextStyle(
                            fontSize: 14,
                            color: m == PermissionMode.bypassPermissions
                                ? p.danger
                                : p.textPrimary)),
                    subtitle: Text(
                        m == PermissionMode.defaultMode
                            ? '推荐:逐次确认,最安全'
                            : (m == PermissionMode.acceptEdits
                                ? '自动接受编辑,命令仍需确认'
                                : '跳过全部确认(高风险)'),
                        style: TextStyle(
                            fontSize: 11, color: p.textTertiary)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
