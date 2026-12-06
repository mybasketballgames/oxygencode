/// 文件类工具:Read / Write / Edit(路径被沙箱在工作区内)。
library;

import 'dart:io';

import 'tool.dart';

/// 读取文件(带行号、分页、截断)。
class ReadTool extends Tool {
  @override
  String get name => 'Read';

  @override
  String get description =>
      '读取文件内容,带行号。支持 offset/limit 分页;单行超长会被截断。只能读取工作区内的文件。';

  @override
  Map<String, dynamic> get parameters => Schemas.object(
    properties: {
      'file_path': Schemas.string('文件路径(相对工作区或工作区内绝对路径)'),
      'offset': Schemas.integer('起始行号(从 1 开始,可选)'),
      'limit': Schemas.integer('读取行数(默认 2000)'),
    },
    requiredList: ['file_path'],
  );

  @override
  bool get readOnly => true;

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> args,
    AgentServices services,
  ) async {
    final filePathArg = args['file_path'] as String?;
    if (filePathArg == null || filePathArg.trim().isEmpty) {
      return ToolResult.error(
        '缺少必填参数 "file_path"(字符串)。本次收到的参数键:${args.isEmpty ? "(空)" : args.keys.join(", ")}。参数名必须精确为 file_path。',
      );
    }
    final path = services.workspace.resolve(filePathArg);
    if (path == null) {
      return ToolResult.error('路径越界:只能访问工作区内的文件。');
    }
    final file = File(path);
    if (!file.existsSync()) {
      return ToolResult.error('文件不存在:${services.workspace.display(path)}');
    }
    // 二进制/图片保护:避免把图片当文本读出乱码刷屏。
    const binaryExt = {
      'png',
      'jpg',
      'jpeg',
      'gif',
      'webp',
      'bmp',
      'ico',
      'icns',
      'pdf',
      'zip',
      'gz',
      'tar',
      'apk',
      'aab',
      'so',
      'jar',
      'bin',
      'mp4',
      'mp3',
      'wav',
      'ogg',
      'ttf',
      'otf',
      'woff',
      'woff2',
    };
    final ext = path.contains('.') ? path.split('.').last.toLowerCase() : '';
    if (binaryExt.contains(ext)) {
      return ToolResult.error(
        '${services.workspace.display(path)} 是二进制/媒体文件,无法按文本读取。'
        '图片请使用 ViewImage 工具;其他媒体可用 Bash 工具(需安装 Linux 环境),或让用户直接查看。',
      );
    }
    try {
      final lines = file.readAsLinesSync();
      final total = lines.length;
      final offset = ((args['offset'] as int?) ?? 1).clamp(
        1,
        total < 1 ? 1 : total,
      );
      final limit = ((args['limit'] as int?) ?? 2000).clamp(1, 5000);
      final end = (offset - 1 + limit).clamp(0, total);
      final buf = StringBuffer();
      for (var i = offset - 1; i < end; i++) {
        var line = lines[i];
        if (line.length > 2000) line = '${line.substring(0, 2000)}…[截断]';
        buf.writeln('${i + 1}\t$line');
      }
      final out =
          '文件:${services.workspace.display(path)}(共 $total 行,显示 $offset-$end 行)\n$buf';
      return ToolResult(out.length > 100000 ? out.substring(0, 100000) : out);
    } catch (e) {
      return ToolResult.error('读取失败:$e');
    }
  }
}

/// 写文件(整文件覆盖;覆盖前自动备份到 .oxygencode/backups/)。
class WriteTool extends Tool {
  @override
  String get name => 'Write';

  @override
  String get description =>
      '写入(创建或整体覆盖)文件。覆盖已有文件前会自动备份。适合新建文件;修改已有文件请优先使用 Edit。';

  @override
  Map<String, dynamic> get parameters => Schemas.object(
    properties: {
      'file_path': Schemas.string('目标文件路径'),
      'content': Schemas.string('完整文件内容'),
    },
    requiredList: ['file_path', 'content'],
  );

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> args,
    AgentServices services,
  ) async {
    final filePathArg = args['file_path'] as String?;
    if (filePathArg == null || filePathArg.trim().isEmpty) {
      return ToolResult.error(
        '缺少必填参数 "file_path"。本次收到的参数键:${args.isEmpty ? "(空)" : args.keys.join(", ")}。',
      );
    }
    final path = services.workspace.resolve(filePathArg);
    if (path == null) {
      return ToolResult.error('路径越界:只能写入工作区内的文件。');
    }
    final content = args['content'] as String?;
    try {
      final file = File(path);
      final existed = file.existsSync();
      if (existed) {
        final backupDir = Directory(
          '${services.workspace.rootPath}/.oxygencode/backups',
        );
        backupDir.createSync(recursive: true);
        final stamp = DateTime.now().millisecondsSinceEpoch;
        final name = path.split('/').last.split('\\').last;
        await file.copy('${backupDir.path}/$name.$stamp.bak');
      }
      file.parent.createSync(recursive: true);
      await file.writeAsString(content ?? '');
      return ToolResult(
        '${existed ? "已覆盖(原内容已备份)" : "已创建"}:${services.workspace.display(path)}(${(content ?? '').length} 字符)',
      );
    } catch (e) {
      return ToolResult.error('写入失败:$e');
    }
  }
}

/// 精确字符串替换编辑(old_string 唯一匹配;支持 replace_all)。
class EditTool extends Tool {
  @override
  String get name => 'Edit';

  @override
  String get description =>
      '对文件做精确替换编辑:old_string 必须与文件内容唯一匹配(否则报错);new_string 为替换文本。replace_all 为 true 时替换所有匹配。';

  @override
  Map<String, dynamic> get parameters => Schemas.object(
    properties: {
      'file_path': Schemas.string('目标文件路径'),
      'old_string': Schemas.string('要替换的原文(必须唯一)'),
      'new_string': Schemas.string('替换为的内容'),
      'replace_all': Schemas.boolean('是否替换所有匹配(默认 false)'),
    },
    requiredList: ['file_path', 'old_string', 'new_string'],
  );

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> args,
    AgentServices services,
  ) async {
    final filePathArg = args['file_path'] as String?;
    if (filePathArg == null || filePathArg.trim().isEmpty) {
      return ToolResult.error(
        '缺少必填参数 "file_path"。本次收到的参数键:${args.isEmpty ? "(空)" : args.keys.join(", ")}。',
      );
    }
    final path = services.workspace.resolve(filePathArg);
    if (path == null) {
      return ToolResult.error('路径越界:只能编辑工作区内的文件。');
    }
    final oldStr = args['old_string'] as String? ?? '';
    final newStr = args['new_string'] as String? ?? '';
    final replaceAll = args['replace_all'] as bool? ?? false;
    if (oldStr.isEmpty) {
      return ToolResult.error('缺少必填参数 "old_string"(要与文件中原文唯一匹配的字符串)。');
    }
    final file = File(path);
    if (!file.existsSync()) {
      return ToolResult.error('文件不存在:${services.workspace.display(path)}');
    }
    if (oldStr.isEmpty) {
      return ToolResult.error('old_string 不能为空。');
    }
    final content = file.readAsStringSync();
    final count = oldStr.allMatches(content).length;
    if (count == 0) {
      return ToolResult.error('old_string 在文件中未找到,请先用 Read 确认原文。');
    }
    if (count > 1 && !replaceAll) {
      return ToolResult.error(
        'old_string 匹配到 $count 处,存在歧义;请扩大上下文使其唯一,或设置 replace_all=true。',
      );
    }
    final updated = replaceAll
        ? content.replaceAll(oldStr, newStr)
        : content.replaceFirst(oldStr, newStr);
    await file.writeAsString(updated);
    return ToolResult(
      '已编辑:${services.workspace.display(path)}(替换 ${replaceAll ? count : 1} 处)',
    );
  }
}

/// 删除工作区内的文件或目录(需权限确认;目录需显式 recursive=true)。
class DeleteTool extends Tool {
  @override
  String get name => 'Delete';

  @override
  String get description => '删除工作区内的文件或目录。目录必须设置 recursive=true,且不能删除工作区根目录。';
  @override
  Map<String, dynamic> get parameters => Schemas.object(
    properties: {
      'file_path': Schemas.string('要删除的文件或目录路径(相对工作区)'),
      'recursive': Schemas.boolean('删除目录时是否递归(默认 false)'),
    },
    requiredList: ['file_path'],
  );

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> args,
    AgentServices services,
  ) async {
    final arg = args['file_path'] as String? ?? '';
    if (arg.trim().isEmpty) {
      return ToolResult.error('缺少必填参数 file_path。');
    }
    final path = services.workspace.resolve(arg);
    if (path == null) {
      return ToolResult.error('路径越界:只能删除工作区内的文件或目录。');
    }
    final display = services.workspace.display(path);
    final root = services.workspace.rootPath.replaceAll('\\', '/');
    if (path.replaceAll('\\', '/') == root) {
      return ToolResult.error('拒绝删除:不能删除工作区根目录本身。');
    }
    final recursive = args['recursive'] as bool? ?? false;
    try {
      final type = FileSystemEntity.typeSync(path, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        return ToolResult.error('目标不存在:$display');
      }
      if (type == FileSystemEntityType.directory) {
        if (!recursive) {
          return ToolResult.error('$display 是目录,请设置 recursive=true 后重试。');
        }
        await Directory(path).delete(recursive: true);
        return ToolResult('已删除目录:$display');
      }
      if (type == FileSystemEntityType.link) {
        await Link(path).delete();
      } else {
        await File(path).delete();
      }
      return ToolResult('已删除:$display');
    } catch (e) {
      return ToolResult.error('删除失败:$e');
    }
  }
}
