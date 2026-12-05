/// 沙盒设置:管理工作区(新建 / 切换 / 删除),隔离 AI 可访问的文件范围。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../agent/workspace.dart';
import '../../design/tokens.dart';

/// 沙盒页面。
class SandboxPage extends ConsumerStatefulWidget {
  const SandboxPage({super.key});

  @override
  ConsumerState<SandboxPage> createState() => _SandboxPageState();
}

class _SandboxPageState extends ConsumerState<SandboxPage> {
  late Future<List<WorkspaceInfo>> _future;
  String _currentId = 'default';
  final TextEditingController _nameCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    setState(() {
      _future = Workspace.list().then((list) async {
        final cur = await Workspace.currentId();
        _currentId = cur;
        // 确保默认工作区始终存在并可选。
        if (!list.any((w) => w.id == 'default')) {
          await Workspace.create('default');
          return Workspace.list();
        }
        return list;
      });
    });
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = OxyPalette.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('沙盒 / 工作区')),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: OxyColors.brand,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.create_new_folder),
        label: const Text('新建工作区'),
        onPressed: _create,
      ),
      body: FutureBuilder<List<WorkspaceInfo>>(
        future: _future,
        builder: (context, snap) {
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final list = snap.data!;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
            children: [
              Text(
                '工作区是 AI 可访问的唯一目录。不同工作区之间文件互不可见,'
                '可把不同项目放进不同沙盒。工具路径越界会被拒绝。',
                style: TextStyle(fontSize: 12, height: 1.6, color: p.textTertiary),
              ),
              const SizedBox(height: 12),
              for (final w in list)
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: p.surface1,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: w.id == _currentId ? p.brand : p.divider,
                      width: w.id == _currentId ? 1.5 : 1,
                    ),
                  ),
                  child: ListTile(
                    leading: Icon(
                      w.id == _currentId
                          ? Icons.folder_special
                          : Icons.folder_outlined,
                      color: w.id == _currentId ? p.brand : p.textTertiary,
                    ),
                    title: Text(w.name,
                        style: TextStyle(
                            fontSize: 14, color: p.textPrimary)),
                    subtitle: Text(
                      w.path,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10, color: p.textTertiary),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (w.id == _currentId)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: p.surface2,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text('当前',
                                style: TextStyle(
                                    fontSize: 10, color: p.brand)),
                          )
                        else
                          TextButton(
                            onPressed: () async {
                              await Workspace.switchTo(w.id);
                              _reload();
                            },
                            child: const Text('切换'),
                          ),
                        if (w.id != 'default' && w.id != _currentId)
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: Icon(Icons.delete_outline,
                                size: 16, color: p.danger),
                            onPressed: () async {
                              await Workspace.delete(w.id);
                              _reload();
                            },
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  void _create() {
    final p = OxyPalette.of(context);
    final scaffoldMessenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.canvas,
        title: const Text('新建工作区'),
        content: TextField(
          controller: _nameCtrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '工作区名称(英文/数字/中文)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: OxyColors.brand),
            onPressed: () async {
              final name = _nameCtrl.text.trim();
              if (name.isEmpty) return;
              await Workspace.create(name);
              _nameCtrl.clear();
              if (!mounted) return;
              navigator.pop();
              scaffoldMessenger.showSnackBar(
                const SnackBar(content: Text('工作区已创建并切换')),
              );
              _reload();
            },
            child: const Text('创建并切换'),
          ),
        ],
      ),
    );
  }
}
