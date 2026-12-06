/// 沙盒设置:管理工作区(新建 / 切换 / 删除),隔离 AI 可访问的文件范围。
library;

import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:file_picker/file_picker.dart';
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
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          FloatingActionButton.extended(
            heroTag: 'export_ws',
            backgroundColor: p.surface2,
            icon: const Icon(Icons.ios_share),
            label: const Text('导出工作区'),
            onPressed: _exportWorkspace,
          ),
          const SizedBox(height: 8),
          FloatingActionButton.extended(
            heroTag: 'create_ws',
            backgroundColor: OxyColors.brand,
            foregroundColor: Colors.white,
            icon: const Icon(Icons.create_new_folder),
            label: const Text('新建工作区'),
            onPressed: _create,
          ),
        ],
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
                style: TextStyle(
                  fontSize: 12,
                  height: 1.6,
                  color: p.textTertiary,
                ),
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
                    title: Text(
                      w.name,
                      style: TextStyle(fontSize: 14, color: p.textPrimary),
                    ),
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
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: p.surface2,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '当前',
                              style: TextStyle(fontSize: 10, color: p.brand),
                            ),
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
                            icon: Icon(
                              Icons.delete_outline,
                              size: 16,
                              color: p.danger,
                            ),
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

  String? _pickedLocation;

  Future<void> _exportWorkspace() async {
    final messenger = ScaffoldMessenger.of(context);
    ZipFileEncoder? encoder;
    File? tempZip;
    try {
      final ws = await Workspace.instance();
      final source = Directory(ws.rootPath);
      if (!source.existsSync()) {
        messenger.showSnackBar(const SnackBar(content: Text('工作区目录不存在')));
        return;
      }

      // Android 的 pickDirectory() 返回 content:// Uri,dart:io 无法直接写入。
      // 先在应用临时目录打包,再用 saveFile() 通过 SAF 写入用户选定位置。
      final name =
          'oxygencode-workspace-${DateTime.now().millisecondsSinceEpoch}.zip';
      tempZip = File('${Directory.systemTemp.path}/$name');
      encoder = ZipFileEncoder();
      encoder.create(tempZip.path);
      try {
        await encoder.addDirectory(source, includeDirName: false);
      } finally {
        await encoder.close();
      }

      final bytes = await tempZip.readAsBytes();
      if (bytes.isEmpty) {
        messenger.showSnackBar(const SnackBar(content: Text('导出失败:生成的压缩包为空')));
        return;
      }
      if (bytes.length > 100 * 1024 * 1024) {
        messenger.showSnackBar(
          const SnackBar(content: Text('工作区超过 100MB,请先清理大文件后重试')),
        );
        return;
      }

      final saved = await FilePicker.saveFile(
        fileName: name,
        bytes: bytes,
        mimeType: 'application/zip',
        dialogTitle: '保存工作区压缩包',
      );
      if (saved == null) return; // 用户取消
      final where = saved.scheme == 'file'
          ? saved.toFilePath()
          : saved.toString();
      messenger.showSnackBar(SnackBar(content: Text('工作区已导出:$where')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('导出失败:$e')));
    } finally {
      try {
        await tempZip?.delete();
      } catch (_) {}
    }
  }

  void _create() {
    final p = OxyPalette.of(context);
    final scaffoldMessenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    _pickedLocation = null;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.canvas,
        title: const Text('新建工作区'),
        content: StatefulBuilder(
          builder: (ctx, setDialogState) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: '工作区名称(英文/数字/中文)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                icon: const Icon(Icons.folder_open, size: 16),
                label: Text(
                  _pickedLocation == null
                      ? '选择位置(默认在应用内)'
                      : '位置:${_pickedLocation!}',
                ),
                onPressed: () async {
                  final uri = await FilePicker.pickDirectory();
                  if (uri == null) return;
                  if (uri.scheme != 'file') {
                    scaffoldMessenger.showSnackBar(
                      const SnackBar(content: Text('该目录不可直接写入,请使用应用内默认位置')),
                    );
                    return;
                  }
                  setDialogState(() => _pickedLocation = uri.toFilePath());
                },
              ),
              if (_pickedLocation != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    '将在该目录下创建工作区文件夹',
                    style: TextStyle(fontSize: 11, color: p.textTertiary),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: OxyColors.brand),
            onPressed: () async {
              final name = _nameCtrl.text.trim();
              if (name.isEmpty) return;
              if (_pickedLocation != null) {
                final path =
                    '${_pickedLocation!}/${name.replaceAll(RegExp(r'[^\w\u4e00-\u9fa5\-]'), '_')}';
                await Workspace.createAt(name, path);
              } else {
                await Workspace.create(name);
              }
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
