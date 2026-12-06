/// 工作区文件浏览器:逐层列出当前工作区的全部文件夹与文件。
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_filex/open_filex.dart';

import '../../agent/workspace.dart';
import '../../design/tokens.dart';
import 'sandbox_page.dart';

class WorkspaceFilesPage extends ConsumerStatefulWidget {
  const WorkspaceFilesPage({super.key});

  @override
  ConsumerState<WorkspaceFilesPage> createState() => _WorkspaceFilesPageState();
}

class _WorkspaceFilesPageState extends ConsumerState<WorkspaceFilesPage> {
  String? _root;
  Directory? _current;
  List<FileSystemEntity> _entries = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      final ws = await Workspace.instance();
      if (!mounted) return;
      setState(() {
        _root = ws.rootPath;
        _current = Directory(ws.rootPath);
      });
      await _load();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '打开工作区失败:$e';
      });
    }
  }

  Future<void> _load() async {
    final dir = _current;
    if (dir == null) return;
    setState(() => _loading = true);
    try {
      final entries = await dir.list().toList();
      entries.sort((a, b) {
        final ad = FileSystemEntity.isDirectorySync(a.path);
        final bd = FileSystemEntity.isDirectorySync(b.path);
        if (ad != bd) return ad ? -1 : 1;
        return a.path
            .split(Platform.pathSeparator)
            .last
            .toLowerCase()
            .compareTo(b.path.split(Platform.pathSeparator).last.toLowerCase());
      });
      if (!mounted) return;
      setState(() {
        _entries = entries;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '读取目录失败:$e';
      });
    }
  }

  Future<void> _open(FileSystemEntity entity) async {
    if (FileSystemEntity.isDirectorySync(entity.path)) {
      setState(() => _current = Directory(entity.path));
      await _load();
      return;
    }
    try {
      final result = await OpenFilex.open(entity.path);
      if (result.type != ResultType.done && mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('无法打开文件:${result.message}')));
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('无法打开文件:$e')));
    }
  }

  void _goUp() {
    final current = _current;
    final root = _root;
    if (current == null || root == null) return;
    final parent = current.parent.path.replaceAll('\\', '/');
    if (parent.length < root.replaceAll('\\', '/').length) return;
    setState(() => _current = current.parent);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final p = OxyPalette.of(context);
    final current = _current;
    final relative = current != null && _root != null
        ? current.path
              .replaceAll('\\', '/')
              .replaceFirst(_root!.replaceAll('\\', '/'), '')
              .replaceFirst(RegExp('^/'), '')
        : '';

    return Scaffold(
      appBar: AppBar(
        title: const Text('工作区文件'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: relative.isEmpty ? null : _goUp,
        ),
        actions: [
          IconButton(
            tooltip: '管理工作区',
            icon: const Icon(Icons.folder_open_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SandboxPage()),
            ),
          ),
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh),
            onPressed: _load,
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            color: p.surface1,
            child: Text(
              relative.isEmpty ? '工作区根目录' : '工作区/$relative',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: p.textTertiary),
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                _error!,
                style: TextStyle(color: p.danger, fontSize: 12),
              ),
            ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _entries.isEmpty
                ? Center(
                    child: Text(
                      '此目录为空',
                      style: TextStyle(fontSize: 13, color: p.textTertiary),
                    ),
                  )
                : ListView.separated(
                    itemCount: _entries.length,
                    separatorBuilder: (_, _) =>
                        Divider(height: 1, indent: 56, color: p.divider),
                    itemBuilder: (context, index) {
                      final entity = _entries[index];
                      final isDir = FileSystemEntity.isDirectorySync(
                        entity.path,
                      );
                      final name = entity.path
                          .split(Platform.pathSeparator)
                          .last;
                      int? size;
                      if (!isDir) {
                        try {
                          size = File(entity.path).statSync().size;
                        } catch (_) {}
                      }
                      return ListTile(
                        leading: Icon(
                          isDir ? Icons.folder_outlined : _fileIcon(name),
                          size: 20,
                          color: isDir ? p.brand : p.textSecondary,
                        ),
                        title: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: p.textPrimary),
                        ),
                        subtitle: isDir
                            ? const Text('文件夹')
                            : Text(
                                _sizeText(size),
                                style: TextStyle(
                                  fontSize: 10,
                                  color: p.textTertiary,
                                ),
                              ),
                        onTap: () => _open(entity),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  IconData _fileIcon(String name) {
    final ext = name.split('.').last.toLowerCase();
    if ({'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'}.contains(ext)) {
      return Icons.image_outlined;
    }
    if (ext == 'pdf') return Icons.picture_as_pdf_outlined;
    if ({
      'md',
      'txt',
      'json',
      'yaml',
      'yml',
      'dart',
      'js',
      'py',
    }.contains(ext)) {
      return Icons.description_outlined;
    }
    return Icons.insert_drive_file_outlined;
  }

  String _sizeText(int? size) {
    if (size == null) return '文件';
    if (size < 1024) return '$size B';
    if (size < 1024 * 1024) return '${size ~/ 1024} KB';
    return '${(size / 1048576).toStringAsFixed(1)} MB';
  }
}
