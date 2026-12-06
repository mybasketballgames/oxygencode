import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/tokens.dart';
import '../../linux_env/linux_env_manager.dart';
import '../terminal/terminal_page.dart';

/// Linux 环境页:安装 proot + Ubuntu、管理运行时。
class LinuxEnvPage extends ConsumerStatefulWidget {
  const LinuxEnvPage({super.key});

  @override
  ConsumerState<LinuxEnvPage> createState() => _LinuxEnvPageState();
}

class _LinuxEnvPageState extends ConsumerState<LinuxEnvPage> {
  bool _installing = false;
  final _prootCtrl = TextEditingController();
  final _rootfsCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadSources();
  }

  Future<void> _loadSources() async {
    final manager = LinuxEnvManager.instance;
    final proot = await manager.prootUrl();
    final rootfs = await manager.rootfsUrl();
    if (!mounted) return;
    setState(() {
      _prootCtrl.text = proot;
      _rootfsCtrl.text = rootfs;
    });
  }

  @override
  void dispose() {
    _prootCtrl.dispose();
    _rootfsCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveSources() async {
    await LinuxEnvManager.instance.setSources(
      prootUrl: _prootCtrl.text,
      rootfsUrl: _rootfsCtrl.text,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('下载源已保存,下次安装时生效')));
  }

  Future<void> _reinstall() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重新安装 Linux 环境'),
        content: const Text('将删除当前 proot 与 Ubuntu rootfs 后重新下载,工作区文件不受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: OxyColors.brand),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('重新安装'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _installing = true);
    await LinuxEnvManager.instance.reset();
    await LinuxEnvManager.instance.install();
    if (mounted) setState(() => _installing = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = OxyPalette.of(context);
    final env = ref.watch(linuxEnvProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Linux 环境')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _statusCard(env, p),
          const SizedBox(height: 16),
          _sourceCard(p),
          const SizedBox(height: 16),
          if (env.ready && !_installing) _reinstallButton(p),
          if (!env.ready && !_installing) _installButton(),
          if (_installing && (env.progress > 0))
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LinearProgressIndicator(
                  value: env.progress / 100,
                  backgroundColor: p.surface2,
                  color: OxyColors.brand,
                ),
                const SizedBox(height: 8),
                Text(
                  '${env.phase.label} ${env.progress > 0 ? "${env.progress}%" : ""}\n${env.detail}',
                  style: TextStyle(fontSize: 12, color: p.textSecondary),
                ),
              ],
            ),
          if (env.error != null) ...[
            const SizedBox(height: 8),
            Text(env.error!, style: TextStyle(fontSize: 12, color: p.danger)),
          ],
          const SizedBox(height: 24),
          if (env.ready) ...[
            Text(
              '运行时(可选安装)',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: p.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '在 Ubuntu 环境内通过 apt 安装;首次会先执行 apt update,耗时可观数分钟。',
              style: TextStyle(fontSize: 12, color: p.textTertiary),
            ),
            const SizedBox(height: 12),
            _RuntimeTile(
              icon: Icons.code,
              name: 'Node.js + npm',
              cmd: 'apt-get update && apt-get install -y nodejs npm',
              p: p,
            ),
            _RuntimeTile(
              icon: Icons.terminal,
              name: 'Python 3 + pip',
              cmd: 'apt-get update && apt-get install -y python3 python3-pip',
              p: p,
            ),
            _RuntimeTile(
              icon: Icons.build,
              name: '基础构建工具 (git/curl/build-essential)',
              cmd:
                  'apt-get update && apt-get install -y git curl build-essential ca-certificates',
              p: p,
            ),
            _RuntimeTile(
              icon: Icons.all_inclusive,
              name: 'Rust (rustup)',
              cmd:
                  'apt-get update && apt-get install -y curl && curl --proto "=https" --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal',
              p: p,
            ),
            _RuntimeTile(
              icon: Icons.bolt,
              name: 'Go',
              cmd: 'apt-get update && apt-get install -y golang-go',
              p: p,
            ),
            _RuntimeTile(
              icon: Icons.coffee,
              name: 'OpenJDK 17',
              cmd:
                  'apt-get update && apt-get install -y openjdk-17-jdk-headless',
              p: p,
            ),
            const SizedBox(height: 16),
            _openTerminalButton(p),
          ],
          if (!env.ready) _planNote(p),
        ],
      ),
    );
  }

  Widget _statusCard(LinuxEnvState env, OxyPalette p) {
    final ok = env.ready;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: p.surface1,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ok ? OxyColors.success : p.divider),
      ),
      child: Row(
        children: [
          Icon(
            ok ? Icons.verified : Icons.cloud_download_outlined,
            color: ok ? OxyColors.success : OxyColors.brand,
            size: 28,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ok ? 'Ubuntu 24.04 环境就绪' : env.phase.label,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  ok
                      ? 'Bash 工具与终端已接入;工作区映射到 /root/workspace'
                      : '下载约 70~80 MB(静态 proot + Ubuntu rootfs),支持更换镜像源',
                  style: TextStyle(fontSize: 12, color: p.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _installButton() {
    return FilledButton.icon(
      style: FilledButton.styleFrom(backgroundColor: OxyColors.brand),
      icon: const Icon(Icons.download),
      label: const Text('安装 Linux 环境'),
      onPressed: () async {
        setState(() => _installing = true);
        await LinuxEnvManager.instance.install();
        if (mounted) setState(() => _installing = false);
      },
    );
  }

  Widget _reinstallButton(OxyPalette p) {
    return OutlinedButton.icon(
      icon: const Icon(Icons.restart_alt),
      label: const Text('重新安装 Linux 环境'),
      style: OutlinedButton.styleFrom(foregroundColor: p.textPrimary),
      onPressed: _installing ? null : _reinstall,
    );
  }

  /// 自定义下载源:留空表示恢复内置默认候选列表。
  Widget _sourceCard(OxyPalette p) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.surface1,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.link, size: 18, color: OxyColors.brand),
              const SizedBox(width: 8),
              Text(
                '下载源(可选)',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: p.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '填写完整直链;自定义源优先尝试,失败后自动回退到内置镜像。留空即恢复默认。',
            style: TextStyle(fontSize: 11, height: 1.5, color: p.textTertiary),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _prootCtrl,
            decoration: const InputDecoration(
              labelText: 'proot 下载地址',
              hintText: 'https://…/proot-v5.3.0-aarch64-static',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            keyboardType: TextInputType.url,
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _rootfsCtrl,
            decoration: const InputDecoration(
              labelText: 'Ubuntu rootfs 下载地址',
              hintText: 'https://…/ubuntu-base-24.04.3-base-arm64.tar.gz',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            keyboardType: TextInputType.url,
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(backgroundColor: p.surface2),
                icon: const Icon(Icons.save_outlined, size: 16),
                label: const Text('保存下载源'),
                onPressed: _saveSources,
              ),
              const SizedBox(width: 10),
              TextButton(
                onPressed: () async {
                  _prootCtrl.clear();
                  _rootfsCtrl.clear();
                  await _saveSources();
                },
                child: const Text('恢复默认'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _openTerminalButton(OxyPalette p) {
    return OutlinedButton.icon(
      icon: const Icon(Icons.terminal),
      label: const Text('打开终端'),
      onPressed: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const TerminalPage()),
      ),
    );
  }

  Widget _planNote(OxyPalette p) {
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Text(
        '环境说明:\n'
        '• 用户态 proot 映射,免 root;非 KVM 虚拟机\n'
        '• 工具执行(Bash)与终端均运行在 Ubuntu 环境内\n'
        '• 工作区目录映射为 /root/workspace\n'
        '• rootfs 来源:Ubuntu 官方 ubuntu-base(arm64)',
        style: TextStyle(fontSize: 12, height: 1.6, color: p.textTertiary),
      ),
    );
  }
}

/// 单个运行时安装项。
class _RuntimeTile extends ConsumerStatefulWidget {
  const _RuntimeTile({
    required this.icon,
    required this.name,
    required this.cmd,
    required this.p,
  });

  final IconData icon;
  final String name;
  final String cmd;
  final OxyPalette p;

  @override
  ConsumerState<_RuntimeTile> createState() => _RuntimeTileState();
}

class _RuntimeTileState extends ConsumerState<_RuntimeTile> {
  bool _installing = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: p.surface1,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.divider),
      ),
      child: Row(
        children: [
          Icon(widget.icon, size: 20, color: OxyColors.brand),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              widget.name,
              style: TextStyle(fontSize: 14, color: p.textPrimary),
            ),
          ),
          if (_installing)
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            TextButton(
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                setState(() => _installing = true);
                final shell = LinuxShell();
                final result = await shell.run(
                  widget.cmd,
                  timeout: const Duration(minutes: 30),
                );
                if (!mounted) return;
                setState(() => _installing = false);
                messenger.showSnackBar(
                  SnackBar(
                    content: Text(
                      result.exitCode == 0
                          ? '${widget.name} 安装完成'
                          : '安装失败(退出码 ${result.exitCode}),可在终端查看日志后重试',
                    ),
                    backgroundColor: result.exitCode == 0
                        ? OxyColors.success
                        : OxyColors.danger,
                  ),
                );
              },
              child: const Text('安装'),
            ),
        ],
      ),
    );
  }
}
