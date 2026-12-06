/// 工作区管理:所有文件工具的活动范围(安全沙箱)。
///
/// 应用文档目录下的 `workspace/` 是 Agent 可见的世界;
/// 绝对路径与越界路径都会被拦截或折叠回工作区内。
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'tools/tool.dart' show WorkspaceRef;

/// 工作区描述(沙盒)。
class WorkspaceInfo {
  const WorkspaceInfo({required this.id, required this.name, required this.path});
  final String id;
  final String name;
  final String path;
}

/// 工作区。
class Workspace implements WorkspaceRef {
  Workspace._(this.rootPath);

  /// 工作区根目录绝对路径。
  @override
  final String rootPath;

  static Workspace? _instance;

  /// 获取(并按需创建)当前沙盒工作区。
  static Future<Workspace> instance() async {
    final cached = _instance;
    if (cached != null && Directory(cached.rootPath).existsSync()) {
      return cached;
    }
    final id = await currentId();
    final external = await externalPath();
    final rootPath = (id == 'external' && external != null)
        ? external
        : p.join(await _baseDir(), 'workspaces', id);
    final root = Directory(rootPath);
    await root.create(recursive: true);
    // 迁移旧版单工作区内容(避免升级后文件"消失")。
    if (id == 'default') {
      final legacy = Directory(p.join(await _baseDir(), 'workspace'));
      if (legacy.existsSync() && root.listSync().isEmpty) {
        for (final e in legacy.listSync()) {
          final dest = p.join(root.path, p.basename(e.path));
          if (e is File) {
            await e.copy(dest);
          } else if (e is Directory) {
            await _copyDir(e, Directory(dest));
          }
        }
      }
    }
    _instance = Workspace._(root.path);
    return _instance!;
  }

  static Future<void> _copyDir(Directory from, Directory to) async {
    await to.create(recursive: true);
    await for (final e in from.list()) {
      final dest = p.join(to.path, p.basename(e.path));
      if (e is File) {
        await e.copy(dest);
      } else if (e is Directory) {
        await _copyDir(e, Directory(dest));
      }
    }
  }

  /// 工作区列表(沙盒管理)。
  static Future<List<WorkspaceInfo>> list() async {
    final base = await _baseDir();
    final root = Directory('$base/workspaces');
    if (!root.existsSync()) return const [];
    final items = <WorkspaceInfo>[];
    for (final e in root.listSync().whereType<Directory>()) {
      items.add(WorkspaceInfo(
          id: p.basename(e.path), name: p.basename(e.path), path: e.path));
    }
    items.sort((a, b) => a.name.compareTo(b.name));
    return items;
  }

  /// 新建工作区(沙盒):同名则直接切换过去。
  static Future<WorkspaceInfo> create(String name) async {
    final clean = name.trim().replaceAll(RegExp(r'[^\w\u4e00-\u9fa5\-]'), '_');
    if (clean.isEmpty) throw ArgumentError('工作区名称不能为空');
    final base = await _baseDir();
    final dir = Directory('$base/workspaces/$clean');
    await dir.create(recursive: true);
    final info =
        WorkspaceInfo(id: clean, name: clean, path: dir.path);
    await switchTo(info.id);
    return info;
  }

  /// 在用户选择的位置创建/绑定工作区(外部目录作为沙盒)。
  static Future<WorkspaceInfo> createAt(String name, String externalPath) async {
    final clean = name.trim().replaceAll(RegExp(r'[^\w\u4e00-\u9fa5\-]'), '_');
    if (clean.isEmpty) throw ArgumentError('工作区名称不能为空');
    final dir = Directory(externalPath);
    await dir.create(recursive: true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('oxy.workspace.external', dir.path);
    await prefs.setString('oxy.workspace', 'external');
    _instance = Workspace._(dir.path);
    return WorkspaceInfo(id: 'external', name: clean, path: dir.path);
  }

  /// 外部工作区路径(若绑定)。
  static Future<String?> externalPath() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString('oxy.workspace.external');
    } catch (_) {
      return null;
    }
  }

  /// 切换当前工作区,后续所有文件工具作用于新目录。
  static Future<void> switchTo(String id) async {
    final base = await _baseDir();
    final dir = Directory('$base/workspaces/$id');
    await dir.create(recursive: true);
    _instance = Workspace._(dir.path);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('oxy.workspace', id);
  }

  /// 删除工作区(当前工作区不允许删除,自动回退默认)。
  static Future<bool> delete(String id) async {
    final base = await _baseDir();
    final dir = Directory('$base/workspaces/$id');
    if (!dir.existsSync()) return false;
    await dir.delete(recursive: true);
    if (_instance?.rootPath == dir.path) {
      await switchTo('default');
    }
    return true;
  }

  /// 当前工作区 id。
  static Future<String> currentId() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString('oxy.workspace') ?? 'default';
    } catch (_) {
      return 'default';
    }
  }

  /// 测试注入。
  static void setInstanceForTest(String path) {
    _instance = Workspace._(path);
  }

  /// 应用文档目录;平台通道不可用时回退到临时目录(测试环境)。
  static Future<String> _baseDir() async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      return docs.path;
    } catch (_) {
      return Directory.systemTemp.path;
    }
  }

  /// 解析工具参数中的路径:
  /// - 相对路径 → 工作区内拼接;
  /// - 绝对路径若位于工作区内 → 保留;
  /// - 越界绝对路径 → 返回 null(拒绝)。
  @override
  String? resolve(String input) {
    if (input.trim().isEmpty) return rootPath;
    final normalized = p.normalize(input.trim());
    final isAbsolute = p.isAbsolute(normalized);
    final full = isAbsolute ? normalized : p.join(rootPath, normalized);
    final canonical = p.normalize(p.absolute(full));
    final rootCanonical = p.normalize(p.absolute(rootPath));
    if (canonical == rootCanonical || canonical.startsWith(rootCanonical)) {
      return canonical;
    }
    return null;
  }

  /// 工作区内的相对显示路径。
  @override
  String display(String absolutePath) {
    final rel = p.relative(absolutePath, from: rootPath);
    return rel.startsWith('..') ? absolutePath : rel;
  }
}
