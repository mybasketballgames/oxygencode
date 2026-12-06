/// 提示词包:运行时从外部目录/文件/压缩包导入 .md 提示词。
///
/// 注入采用「能力库 + 动态加载」模型(对齐 Claude Code 提示词注入方式):
/// - 固定(fixed):核心行为准则类,全文注入每轮系统提示(受总量上限约束);
/// - 按需(on-demand):仅注入「文件名 + 一句话描述」索引,模型需要详细规则时
///   通过 PromptPack 工具按名加载全文,避免提示词本身撑爆上下文。
///
/// 文件内容不进入源码;导入即复制到应用私有目录。
library;

import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 推荐固定注入的提示词文件(通用行为准则类)。
const List<String> kRecommendedPromptFiles = [
  'system-prompt-action-safety-and-truthful-reporting.md',
  'agent-prompt-app-task-list-end-of-turn-check.md',
  'agent-prompt-app-task-list-progress-tracker.md',
  'agent-prompt-app-task-list-end-of-turn-check-with-tie-breaker.md',
  'system-prompt-act-when-ready.md',
  'agent-prompt-quick-git-commit.md',
  'agent-prompt-plan-mode-enhanced.md',
  'agent-prompt-determine-which-memory-files-to-attach.md',
];

/// 提示词包中的一个文件。
class PromptPackFile {
  PromptPackFile({required this.name, required this.path, required this.size});

  final String name;
  final String path;
  final int size;

  double get sizeKb => size / 1024;
}

/// 一个提示词段落。
class PromptSection {
  PromptSection({required this.name, required this.content});
  final String name;
  final String content;
}

/// 按注入方式分组的加载结果。
class PackLoad {
  PackLoad({required this.fixed, required this.onDemand});

  /// 全文固定注入的段落。
  final List<PromptSection> fixed;

  /// 仅索引(描述)的段落,全文经 PromptPack 工具按需加载。
  final List<PromptSection> onDemand;

  bool get isEmpty => fixed.isEmpty && onDemand.isEmpty;
}

/// 提示词包服务。
class PromptPackService {
  PromptPackService._();
  static final PromptPackService instance = PromptPackService._();

  static const _selKey = 'oxy.promptPack.selected';
  static const _modeKey = 'oxy.promptPack.modes';
  static const _capKey = 'oxy.promptPack.fixedCap';

  /// 固定注入总上限(字符)。0 = 不限制。按需部分只进索引,不受此限。
  Future<int> fixedCap() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getInt(_capKey) ?? 24000;
    } catch (_) {
      return 24000;
    }
  }

  Future<void> setFixedCap(int chars) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_capKey, chars);
  }

  /// 存储目录(应用私有 documents/prompt_pack)。
  Future<Directory> _dir() async {
    final docs = await getApplicationDocumentsDirectory();
    final d = Directory(p.join(docs.path, 'prompt_pack'));
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  // ---------- 导入 ----------

  /// 从目录导入全部一级 .md 文件,返回导入数量。
  Future<int> importFromDirectory(String dirPath) async {
    var path = dirPath;
    // Windows 下 Uri.toFilePath() 可能返回 /C:/xxx。
    if (path.startsWith('/') && path.length > 3 && path[2] == ':') {
      path = path.substring(1);
    }
    final src = Directory(path);
    if (!src.existsSync()) {
      throw Exception('目录不存在或无法读取:$path(Android SAF 限制时可改用 zip 导入)');
    }
    final files = src
        .listSync()
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.md'))
        .toList();
    final dest = await _dir();
    var n = 0;
    for (final f in files) {
      final target = File(p.join(dest.path, p.basename(f.path)));
      await f.copy(target.path);
      n++;
    }
    return n;
  }

  /// 从 zip 压缩包导入全部 .md(含子目录,平铺),返回导入数量。
  Future<int> importFromZip(String zipPath) async {
    final f = File(zipPath);
    if (!f.existsSync()) throw Exception('压缩包不存在:$zipPath');
    final bytes = f.readAsBytesSync();
    final archive = ZipDecoder().decodeBytes(bytes);
    final dest = await _dir();
    var n = 0;
    for (final item in archive) {
      if (item.isFile && item.name.toLowerCase().endsWith('.md')) {
        final target = File(p.join(dest.path, p.basename(item.name)));
        target.writeAsBytesSync(item.content as List<int>);
        n++;
      }
    }
    return n;
  }

  /// 导入指定文件列表(.md / .zip),返回导入数量。
  Future<int> importFromFiles(List<String> paths) async {
    var n = 0;
    for (final path in paths) {
      final lower = path.toLowerCase();
      if (lower.endsWith('.zip')) {
        n += await importFromZip(path);
      } else if (lower.endsWith('.md')) {
        final f = File(path);
        if (!f.existsSync()) continue;
        final dest = await _dir();
        await f.copy(p.join(dest.path, p.basename(path)));
        n++;
      }
    }
    return n;
  }

  // ---------- 列表 / 删除 ----------

  /// 列出已导入的文件(按名称排序)。
  Future<List<PromptPackFile>> list() async {
    try {
      final d = await _dir();
      final files = d
          .listSync()
          .whereType<File>()
          .where((f) => f.path.toLowerCase().endsWith('.md'))
          .map((f) => PromptPackFile(
              name: p.basename(f.path),
              path: f.path,
              size: f.lengthSync()))
          .toList()
        ..sort((a, b) => a.name.compareTo(b.name));
      return files;
    } catch (_) {
      return const [];
    }
  }

  /// 删除单个已导入文件。
  Future<void> remove(String name) async {
    final d = await _dir();
    final f = File(p.join(d.path, p.basename(name)));
    if (f.existsSync()) f.deleteSync();
    final modes = await _modes();
    if (modes.remove(name) != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
          _modeKey, modes.entries.map((e) => '${e.key}=${e.value}').toList());
    }
  }

  /// 删除全部以 [prefix] 开头的文件(插件卸载时清理)。
  Future<void> removeByPrefix(String prefix) async {
    final d = await _dir();
    if (!d.existsSync()) return;
    final victims = d
        .listSync()
        .whereType<File>()
        .where((f) => p.basename(f.path).startsWith(prefix))
        .toList();
    if (victims.isEmpty) return;
    final names = victims.map((f) => p.basename(f.path)).toSet();
    for (final f in victims) {
      f.deleteSync();
    }
    final sel = await selectedNames();
    final newSel = sel.where((n) => !names.contains(n)).toList();
    if (newSel.length != sel.length) await setSelected(newSel);
    final modes = await _modes();
    if (names.any(modes.containsKey)) {
      modes.removeWhere((k, _) => names.contains(k));
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_modeKey,
          modes.entries.map((e) => '${e.key}=${e.value}').toList());
    }
  }

  /// 直接写入一个提示词文件(插件提示词同步用),返回是否新文件。
  Future<bool> writeContent(String name, String content) async {
    final d = await _dir();
    final f = File(p.join(d.path, name));
    final existed = f.existsSync();
    await f.writeAsString(content);
    return !existed;
  }

  // ---------- 勾选 / 模式 ----------

  /// 读取已选文件名列表。
  Future<List<String>> selectedNames() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getStringList(_selKey) ?? const [];
    } catch (_) {
      return const [];
    }
  }

  /// 保存已选文件名列表。
  Future<void> setSelected(List<String> names) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_selKey, names);
  }

  /// 读取注入模式映射(name → fixed/ondemand)。
  Future<Map<String, String>> _modes() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList(_modeKey) ?? const [];
      return {
        for (final e in raw)
          if (e.contains('=')) e.split('=').first: e.split('=').last,
      };
    } catch (_) {
      return {};
    }
  }

  /// 设置单个文件的注入模式。
  Future<void> setMode(String name, String mode) async {
    final modes = await _modes();
    modes[name] = mode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
        _modeKey, modes.entries.map((e) => '${e.key}=${e.value}').toList());
  }

  /// 单个文件当前注入模式(未设置时:推荐文件固定,其余按需)。
  Future<String> modeOf(String name) async {
    final modes = await _modes();
    return modes[name] ??
        (kRecommendedPromptFiles.contains(name) ? 'fixed' : 'ondemand');
  }

  // ---------- 加载 ----------

  /// 从 HTML 注释/首段提取一句话描述(用于按需索引)。
  String _describe(String content) {
    var body = content.trim();
    final cStart = body.indexOf('<!--');
    if (cStart >= 0) {
      final cEnd = body.indexOf('-->', cStart);
      if (cEnd >= 0) {
        final head = body.substring(cStart + 4, cEnd);
        final m =
            RegExp(r'description:\s*"([^"]+)"').firstMatch(head);
        body = body.substring(cEnd + 3).trim();
        if (m != null) return _clip(m.group(1)!, 120);
      }
    }
    final line = body
        .split('\n')
        .map((l) => l.trim())
        .firstWhere((l) => l.isNotEmpty && !l.startsWith('#'),
            orElse: () => body);
    return _clip(line, 120);
  }

  /// 读取单个文件全文(供 PromptPack 工具按需加载;仅限已导入文件)。
  Future<String?> readFile(String name) async {
    final d = await _dir();
    final f = File(p.join(d.path, p.basename(name)));
    if (!f.existsSync()) return null;
    var content = f.readAsStringSync();
    final cStart = content.indexOf('<!--');
    if (cStart >= 0) {
      final cEnd = content.indexOf('-->', cStart);
      if (cEnd >= 0) content = content.substring(cEnd + 3).trim();
    }
    return content;
  }

  /// 加载已选提示词:按固定/按需分组。
  Future<PackLoad> loadSelected() async {
    final cap = await fixedCap();
    final perFileCap =
        cap <= 0 ? 1 << 31 : (cap ~/ 4 < 6000 ? 6000 : cap ~/ 4);
    final load = PackLoad(fixed: [], onDemand: []);
    try {
      final names = await selectedNames();
      if (names.isEmpty) return load;
      final modes = await _modes();
      var total = 0;
      for (final name in names) {
        final content = await readFile(name);
        if (content == null || content.trim().isEmpty) continue;
        final mode =
            modes[name] ??
                (kRecommendedPromptFiles.contains(name)
                    ? 'fixed'
                    : 'ondemand');
        if (mode == 'ondemand') {
          load.onDemand
              .add(PromptSection(name: name, content: _describe(content)));
          continue;
        }
        var body = content;
        if (body.length > perFileCap) {
          body = '${body.substring(0, perFileCap)}…(已截断)';
        }
        if (cap > 0 && total + body.length > cap) {
          final remain = cap - total;
          if (remain <= 200) continue;
          body = '${body.substring(0, remain)}…(总量截断)';
          load.fixed.add(PromptSection(name: name, content: body));
          total += remain;
          continue;
        }
        load.fixed.add(PromptSection(name: name, content: body));
        total += body.length;
      }
    } catch (_) {}
    return load;
  }
}

String _clip(String s, int max) =>
    s.length <= max ? s : '${s.substring(0, max)}…';
