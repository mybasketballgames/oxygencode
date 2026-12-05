/// 搜索类工具:Glob / Grep(M2 为纯 Dart 实现,M5 可换 Rust 后端)。
library;

import 'dart:io';

import 'tool.dart';

/// 简易 glob 匹配(支持 **、*、?,忽略目录 .git/.oxygencode/build)。
class GlobMatcher {
  GlobMatcher(this.pattern);

  final String pattern;

  RegExp get _regex {
    final buf = StringBuffer('^');
    for (var i = 0; i < pattern.length; i++) {
      final ch = pattern[i];
      if (ch == '*') {
        if (i + 1 < pattern.length && pattern[i + 1] == '*') {
          // `**/` 表示零或多层目录(标准 glob 语义),根层文件也应匹配。
          if (i + 2 < pattern.length && pattern[i + 2] == '/') {
            buf.write('(?:[^/]+/)*');
            i += 2;
          } else {
            buf.write('.*');
            i++;
          }
        } else {
          buf.write('[^/]*');
        }
      } else if (ch == '?') {
        buf.write('[^/]');
      } else {
        buf.write(RegExp.escape(ch));
      }
    }
    buf.write(r'$');
    return RegExp(buf.toString());
  }

  bool matches(String path) => _regex.hasMatch(path);
}

/// 工作区遍历(跳过隐藏/构建目录)。
Stream<File> walkFiles(String root, {int maxFiles = 20000}) async* {
  final dir = Directory(root);
  if (!dir.existsSync()) return;
  var count = 0;
  final stack = <Directory>[dir];
  while (stack.isNotEmpty && count < maxFiles) {
    final current = stack.removeLast();
    final List<FileSystemEntity> entities;
    try {
      entities = current.listSync(followLinks: false);
    } catch (_) {
      continue;
    }
    for (final e in entities) {
      final name = e.path.split(Platform.pathSeparator).last;
      if (e is Directory) {
        if (name.startsWith('.') ||
            name == 'build' ||
            name == 'node_modules' ||
            name == '__pycache__') {
          continue;
        }
        stack.add(e);
      } else if (e is File) {
        count++;
        yield e;
      }
    }
  }
}

/// Glob 文件模式匹配工具。
class GlobTool extends Tool {
  @override
  String get name => 'Glob';

  @override
  String get description =>
      '按 glob 模式查找工作区文件,如 "**/*.dart"、"src/**/*.json"。返回相对路径列表(最多 200 条)。';

  @override
  Map<String, dynamic> get parameters => Schemas.object(
        properties: {
          'pattern': Schemas.string('glob 模式'),
        },
        requiredList: ['pattern'],
      );

  @override
  bool get readOnly => true;

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> args,
    AgentServices services,
  ) async {
    final pattern = args['pattern'] as String? ?? '';
    if (pattern.isEmpty) return ToolResult.error('pattern 不能为空。');
    final matcher = GlobMatcher(pattern);
    final hits = <String>[];
    await for (final f
        in walkFiles(services.workspace.rootPath)) {
      final rel = services.workspace.display(f.path).replaceAll('\\', '/');
      if (matcher.matches(rel)) {
        hits.add(rel);
        if (hits.length >= 200) break;
      }
    }
    if (hits.isEmpty) return ToolResult('未找到匹配 "$pattern" 的文件。');
    return ToolResult('匹配 ${hits.length} 个文件:\n${hits.join('\n')}');
  }
}

/// 内容正则搜索工具。
class GrepTool extends Tool {
  @override
  String get name => 'Grep';

  @override
  String get description =>
      '在工作区内用正则搜索文件内容,输出 文件:行号:文本(最多 200 条)。支持 -i 忽略大小写、include 文件名过滤(如 *.dart)。';

  @override
  Map<String, dynamic> get parameters => Schemas.object(
        properties: {
          'pattern': Schemas.string('正则表达式'),
          '-i': Schemas.boolean('忽略大小写'),
          'include': Schemas.string('文件名过滤,如 *.dart'),
        },
        requiredList: ['pattern'],
      );

  @override
  bool get readOnly => true;

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> args,
    AgentServices services,
  ) async {
    final pattern = args['pattern'] as String? ?? '';
    if (pattern.isEmpty) return ToolResult.error('pattern 不能为空。');
    final caseSensitive = !(args['-i'] as bool? ?? false);
    final include = args['include'] as String?;
    RegExp regex;
    try {
      regex = RegExp(pattern, caseSensitive: caseSensitive, multiLine: false);
    } on FormatException catch (e) {
      return ToolResult.error('正则表达式无效:${e.message}');
    }
    GlobMatcher? includeMatcher =
        include == null || include.isEmpty ? null : GlobMatcher(include);

    bool includeMatch(String rel) {
      final m = includeMatcher;
      if (m == null) return true;
      return m.matches(rel) || m.matches(rel.split('/').last);
    }

    final out = <String>[];
    var scanned = 0;
    await for (final f
        in walkFiles(services.workspace.rootPath)) {
      if (scanned >= 10000) break;
      scanned++;
      final rel = services.workspace.display(f.path).replaceAll('\\', '/');
      if (!includeMatch(rel)) continue;
      if (f.lengthSync() > 2 * 1024 * 1024) continue;
      List<String> lines;
      try {
        lines = f.readAsLinesSync();
      } catch (_) {
        continue;
      }
      for (var i = 0; i < lines.length && out.length < 200; i++) {
        var line = lines[i];
        if (line.length > 400) line = line.substring(0, 400);
        if (regex.hasMatch(line)) {
          out.add('$rel:${i + 1}:$line');
        }
      }
      if (out.length >= 200) break;
    }
    if (out.isEmpty) return ToolResult('未找到匹配 "$pattern" 的内容。');
    return ToolResult('找到 ${out.length} 处匹配:\n${out.join('\n')}');
  }
}
