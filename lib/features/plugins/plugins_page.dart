import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/tokens.dart';
import '../../plugins/plugin_manager.dart';

/// 插件市场页:GitHub oxy-* 仓库搜索 / 安装 / 已安装管理。
class PluginsPage extends ConsumerStatefulWidget {
  const PluginsPage({super.key});

  @override
  ConsumerState<PluginsPage> createState() => _PluginsPageState();
}

class _PluginsPageState extends ConsumerState<PluginsPage> {
  final TextEditingController _queryCtrl = TextEditingController();
  List<RepoHit>? _results;
  bool _searching = false;
  final Map<String, bool> _installing = {};

  @override
  void initState() {
    super.initState();
    PluginManager.instance.loadInstalled().then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _queryCtrl.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() => _searching = true);
    try {
      final hits = await PluginManager.instance.search(_queryCtrl.text.trim());
      setState(() => _results = hits);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('搜索失败(GitHub 可能网络受限):$e')),
      );
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _install(RepoHit repo) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _installing[repo.fullName] = true);
    try {
      await PluginManager.instance.install(repo);
      messenger.showSnackBar(SnackBar(
        content: Text('已安装 ${repo.fullName}'),
        backgroundColor: OxyColors.success,
      ));
      if (mounted) setState(() {});
    } catch (e) {
      messenger.showSnackBar(SnackBar(
        content: Text('安装失败:$e'),
        backgroundColor: OxyColors.danger,
      ));
    } finally {
      if (mounted) {
        setState(() => _installing[repo.fullName] = false);
      }
    }
  }

  Future<void> _uninstall(InstalledPlugin plugin) async {
    await PluginManager.instance.uninstall(plugin.manifest.id);
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已卸载 ${plugin.manifest.name}')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = OxyPalette.of(context);
    final installed = PluginManager.instance.installed;

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('插件 (oxy-*)'),
          bottom: const TabBar(
            tabs: [Tab(text: '市场'), Tab(text: '已安装')],
          ),
        ),
        body: TabBarView(
          children: [
            _marketTab(p),
            _installedTab(p, installed),
          ],
        ),
      ),
    );
  }

  Widget _marketTab(OxyPalette p) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _queryCtrl,
                  decoration: const InputDecoration(
                    hintText: '搜索 oxy- 插件仓库…',
                  ),
                  onSubmitted: (_) => _search(),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                onPressed: _searching ? null : _search,
                icon: _searching
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.search),
              ),
            ],
          ),
        ),
        Expanded(
          child: _results == null
              ? Center(
                  child: Text(
                    '搜索 GitHub 上 oxy- 前缀的插件仓库\n插件可换肤、加工具、加命令',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: p.textTertiary),
                  ),
                )
              : _results!.isEmpty
                  ? Center(
                      child: Text('没有匹配的仓库',
                          style: TextStyle(
                              fontSize: 13, color: p.textTertiary)),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                      itemCount: _results!.length,
                      itemBuilder: (context, i) {
                        final repo = _results![i];
                        return _RepoCard(
                          repo: repo,
                          installing: _installing[repo.fullName] == true,
                          p: p,
                          onInstall: () => _install(repo),
                        );
                      },
                    ),
        ),
      ],
    );
  }

  Widget _installedTab(OxyPalette p, List<InstalledPlugin> installed) {
    if (installed.isEmpty) {
      return Center(
        child: Text('尚未安装任何插件',
            style: TextStyle(fontSize: 13, color: p.textTertiary)),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: installed.length,
      itemBuilder: (context, i) {
        final plugin = installed[i];
        final m = plugin.manifest;
        final extCount = m.commands.length +
            m.tools.length +
            m.providers.length +
            (m.brandColor != null ? 1 : 0);
        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: p.surface1,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: p.divider),
          ),
          child: Row(
            children: [
              Icon(Icons.extension, color: OxyColors.brand, size: 26),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${m.name} · v${m.version}',
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: p.textPrimary),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${m.description} · $extCount 个扩展点',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style:
                          TextStyle(fontSize: 11, color: p.textSecondary),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: () => _uninstall(plugin),
                child:
                    Text('卸载', style: TextStyle(color: OxyColors.danger)),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 搜索结果卡片。
class _RepoCard extends StatelessWidget {
  const _RepoCard({
    required this.repo,
    required this.installing,
    required this.p,
    required this.onInstall,
  });

  final RepoHit repo;
  final bool installing;
  final OxyPalette p;
  final VoidCallback onInstall;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.surface1,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.divider),
      ),
      child: Row(
        children: [
          Icon(Icons.extension, color: p.brand, size: 24),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  repo.fullName,
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: p.textPrimary),
                ),
                if (repo.description.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    repo.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: p.textSecondary),
                  ),
                ],
                const SizedBox(height: 4),
                Text('★ ${repo.stars}',
                    style: TextStyle(fontSize: 11, color: p.textTertiary)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          installing
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : FilledButton(
                  style: FilledButton.styleFrom(
                      backgroundColor: OxyColors.brand),
                  onPressed: onInstall,
                  child: const Text('安装'),
                ),
        ],
      ),
    );
  }
}
