/// 记忆系统:OXYGEN.md(工作区记忆)读写。
///
/// 对齐 CLAUDE.md 模式:每次会话启动注入工作区约定;Agent 可通过 Write
/// 工具维护它。
library;

import 'dart:io';

import 'package:path/path.dart' as p;

/// 记忆文件默认模板(原创内容)。
const String kOxygenTemplate = '''# OXYGEN.md — OxygenCode 工作区记忆

_本文件由 Agent 与你共同维护:写入项目约定、命令与偏好,每次会话自动注入。_

## 项目说明

- (在此描述你的项目:语言、框架、结构)

## 常用命令

- 构建命令:
- 测试命令:

## 编码约定

- (语言风格、提交规范等)

## 禁止事项

- (不要做的事,如"不要直接修改 generated/ 目录")
''';

/// 记忆管理器。
class MemoryManager {
  MemoryManager(this.rootPath);

  final String rootPath;

  String get filePath => p.join(rootPath, 'OXYGEN.md');

  /// 读取记忆内容;不存在返回 null。
  String? load() {
    final f = File(filePath);
    if (!f.existsSync()) return null;
    try {
      final content = f.readAsStringSync();
      return content.isEmpty ? null : content;
    } catch (_) {
      return null;
    }
  }

  /// 初始化模板文件(已存在则不覆盖)。返回是否新建。
  bool ensureTemplate() {
    final f = File(filePath);
    if (f.existsSync()) return false;
    try {
      f.writeAsStringSync(kOxygenTemplate);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 保存记忆内容。
  void save(String content) {
    File(filePath).writeAsStringSync(content);
  }
}
