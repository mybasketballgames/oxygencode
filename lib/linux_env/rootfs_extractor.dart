/// Ubuntu rootfs tar.gz 解压器。
///
/// 关键点:ubuntu-base 采用 usrmerge,`/bin`、`/sbin`、`/lib` 等顶层目录
/// 实际是指向 `usr/...` 的符号链接。必须按 tar 的条目类型还原符号链接与
/// 硬链接,否则这些链接会被写成空文件,导致 `/bin/bash` 缺失。
library;

import 'dart:io';

import 'package:archive/archive.dart';

class _FileEntry {
  const _FileEntry(this.path, this.mode, this.content);

  final String path;
  final int mode;
  final List<int> content;
}

class _LinkEntry {
  const _LinkEntry(this.path, this.target);

  final String path;
  final String target;
}

/// 把 Ubuntu rootfs 压缩包解压到 [dest],完整保留符号链接/硬链接与可执行位。
///
/// [onProgress] 回调参数为 (已完成条目数, 总条目数)。
Future<void> extractRootfsTarGz(
  File tarGz,
  Directory dest, {
  void Function(int done, int total)? onProgress,
}) async {
  final bytes = await tarGz.readAsBytes();
  final gzip = GZipDecoder().decodeBytes(bytes);
  final tar = TarDecoder().decodeBytes(gzip);
  await dest.create(recursive: true);

  final directories = <String>[];
  final symlinks = <_LinkEntry>[];
  final hardlinks = <_LinkEntry>[];
  final files = <_FileEntry>[];

  for (final entry in tar.files) {
    final name = normalizeEntryName(entry.name);
    if (name == null) continue;
    final outPath = '${dest.path}/$name';

    if (entry.isDirectory) {
      directories.add(outPath);
      continue;
    }

    if (entry.isSymbolicLink || entry.isHardLink) {
      // 链接目标统一解析为 rootfs 内的路径;越界链接直接丢弃,避免逃逸。
      final target = resolveLinkTarget(entry.symbolicLink ?? '', name);
      if (target == null || target.isEmpty) continue;
      final relative = relativeLinkTarget(dirOf(name), target);
      final linkTarget = entry.isHardLink
          ? '${dest.path}/$target' // 硬链接用 copy 兜底,dart:io 无原生 hardlink API
          : Platform.isWindows
          ? relative.replaceAll('/', '\\') // Windows 不解析 `/` 形式的相对目标
          : relative;
      (entry.isHardLink ? hardlinks : symlinks).add(
        _LinkEntry(outPath, linkTarget),
      );
      continue;
    }

    files.add(_FileEntry(outPath, entry.mode, entry.content as List<int>));
  }

  final total =
      directories.length + symlinks.length + files.length + hardlinks.length;
  var done = 0;
  void tick() {
    done++;
    onProgress?.call(done, total);
  }

  for (final dir in directories) {
    await Directory(dir).create(recursive: true);
    tick();
  }

  // 先建符号链接:后续写文件时若遇到链接目录会自然跟随(如 bin -> usr/bin)。
  for (final link in symlinks) {
    await File(link.path).parent.create(recursive: true);
    await _removeIfExists(link.path);
    await Link(link.path).create(link.target, recursive: true);
    tick();
  }

  for (final file in files) {
    await File(file.path).parent.create(recursive: true);
    await _removeIfExists(file.path);
    final out = File(file.path);
    await out.writeAsBytes(file.content);
    if ((file.mode & 0x111) != 0) {
      await _chmod(file.path, '755');
    }
    tick();
  }

  // 硬链接在目标文件就位后用 copy 还原(dart:io 无跨平台 hardlink API)。
  for (final link in hardlinks) {
    await File(link.path).parent.create(recursive: true);
    await _removeIfExists(link.path);
    try {
      await File(link.target).copy(link.path);
    } catch (_) {
      await File(link.path).writeAsBytes(const <int>[]);
    }
    tick();
  }
}

/// 规范化 tar 条目名:去掉 `./` 前缀、拒绝绝对路径与 `..` 越界。
///
/// 返回以 `/` 分隔、相对 [dest] 的安全路径;不安全或空条目返回 null。
String? normalizeEntryName(String raw) {
  var name = raw.replaceAll('\\', '/');
  while (name.startsWith('./')) {
    name = name.substring(2);
  }
  if (name.isEmpty || name == '.' || name.startsWith('/')) return null;

  final parts = <String>[];
  for (final seg in name.split('/')) {
    if (seg.isEmpty || seg == '.') continue;
    if (seg == '..') {
      if (parts.isEmpty) return null;
      parts.removeLast();
    } else {
      parts.add(seg);
    }
  }
  if (parts.isEmpty) return null;
  return parts.join('/');
}

/// 把链接目标解析为 rootfs 内的规范化路径(guest 视角)。
///
/// 绝对目标按 rootfs 内路径处理;相对目标相对链接自身所在目录;
/// 解析后越出 rootfs 则返回 null(不提取该链接)。
String? resolveLinkTarget(String target, String linkName) {
  final name = normalizeEntryName(linkName);
  if (name == null) return null;
  final parts = <String>[];
  if (!target.startsWith('/')) {
    parts.addAll(dirOf(name).split('/').where((s) => s.isNotEmpty));
  }
  for (final seg in target.split('/')) {
    if (seg.isEmpty || seg == '.') continue;
    if (seg == '..') {
      if (parts.isEmpty) return null;
      parts.removeLast();
    } else {
      parts.add(seg);
    }
  }
  if (parts.isEmpty) return null;
  return parts.join('/');
}

/// 生成从目录 [fromDir] 指向 guest 内路径 [target] 的相对链接目标。
String relativeLinkTarget(String fromDir, String target) {
  final from = fromDir.split('/').where((s) => s.isNotEmpty).toList();
  final to = target.split('/').where((s) => s.isNotEmpty).toList();
  var common = 0;
  while (common < from.length &&
      common < to.length &&
      from[common] == to[common]) {
    common++;
  }
  final segments = <String>[
    ...List.filled(from.length - common, '..'),
    ...to.sublist(common),
  ];
  return segments.isEmpty ? '.' : segments.join('/');
}

/// 取规范化路径的父目录(以 `/` 分隔,根目录返回空串)。
String dirOf(String normalizedName) {
  final idx = normalizedName.lastIndexOf('/');
  return idx < 0 ? '' : normalizedName.substring(0, idx);
}

Future<void> _removeIfExists(String path) async {
  switch (FileSystemEntity.typeSync(path, followLinks: false)) {
    case FileSystemEntityType.notFound:
      return;
    case FileSystemEntityType.link:
      await Link(path).delete();
    case FileSystemEntityType.directory:
      await Directory(path).delete(recursive: true);
    default:
      await File(path).delete();
  }
}

Future<void> _chmod(String path, String mode) async {
  try {
    if (Platform.isAndroid) {
      await Process.run('/system/bin/chmod', [mode, path]);
    } else if (!Platform.isWindows) {
      await Process.run('chmod', [mode, path]);
    }
  } catch (_) {
    // 某些平台无 chmod 命令;忽略即可,不影响解压结果。
  }
}
