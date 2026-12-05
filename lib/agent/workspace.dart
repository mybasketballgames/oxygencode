/// 工作区管理:所有文件工具的活动范围(安全沙箱)。
///
/// 应用文档目录下的 `workspace/` 是 Agent 可见的世界;
/// 绝对路径与越界路径都会被拦截或折叠回工作区内。
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'tools/tool.dart' show WorkspaceRef;

/// 工作区。
class Workspace implements WorkspaceRef {
  Workspace._(this.rootPath);

  /// 工作区根目录绝对路径。
  @override
  final String rootPath;

  static Workspace? _instance;

  /// 获取(并按需创建)全局工作区。
  static Future<Workspace> instance() async {
    final cached = _instance;
    if (cached != null && Directory(cached.rootPath).existsSync()) {
      return cached;
    }
    final root = Directory(p.join(await _baseDir(), 'workspace'));
    await root.create(recursive: true);
    _instance = Workspace._(root.path);
    return _instance!;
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
