/// 会话持久化:JSON 转录 + 索引(应用文档目录)。
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../llm/protocol.dart';

/// 会话元信息。
class SessionMeta {
  SessionMeta({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    this.messageCount = 0,
  });

  final String id;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int messageCount;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'messageCount': messageCount,
      };

  factory SessionMeta.fromJson(Map<String, dynamic> json) => SessionMeta(
        id: json['id'] as String,
        title: json['title'] as String? ?? '新会话',
        createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
            DateTime.now(),
        updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
            DateTime.now(),
        messageCount: json['messageCount'] as int? ?? 0,
      );
}

/// 会话存储(文档目录 oxygencode/sessions/)。
class SessionStore {
  SessionStore(this.baseDir);

  final String baseDir;

  String get _dir => p.join(baseDir, 'oxygencode', 'sessions');
  String get _indexPath => p.join(_dir, 'index.json');
  String sessionPath(String id) => p.join(_dir, '$id.json');

  Future<List<SessionMeta>> listSessions() async {
    try {
      final f = File(_indexPath);
      if (!f.existsSync()) return [];
      final list = jsonDecode(f.readAsStringSync()) as List<dynamic>;
      final metas = list
          .whereType<Map>()
          .map((m) => SessionMeta.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      metas.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return metas;
    } catch (_) {
      return [];
    }
  }

  Future<List<ChatMessage>> loadSession(String id) async {
    try {
      final f = File(sessionPath(id));
      if (!f.existsSync()) return [];
      final list = jsonDecode(f.readAsStringSync()) as List<dynamic>;
      return list
          .whereType<Map>()
          .map((m) => ChatMessage.fromJson(Map<String, dynamic>.from(m)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveSession(String id, List<ChatMessage> messages,
      {String? title}) async {
    try {
      Directory(_dir).createSync(recursive: true);
      await File(sessionPath(id))
          .writeAsString(jsonEncode(messages.map((m) => m.toJson()).toList()));
      final index = await listSessions();
      final now = DateTime.now();
      final existing = index.where((s) => s.id == id).toList();
      final finalTitle = title ?? (existing.isEmpty ? '新会话' : existing.first.title);
      final meta = SessionMeta(
        id: id,
        title: finalTitle,
        createdAt: existing.isEmpty ? now : existing.first.createdAt,
        updatedAt: now,
        messageCount: messages.length,
      );
      final others = index.where((s) => s.id != id).toList();
      final newIndex = [meta, ...others];
      await File(_indexPath)
          .writeAsString(jsonEncode(newIndex.map((m) => m.toJson()).toList()));
    } catch (_) {
      // 存储失败不阻断会话。
    }
  }

  Future<void> deleteSession(String id) async {
    try {
      final f = File(sessionPath(id));
      if (f.existsSync()) f.deleteSync();
      final index = await listSessions();
      final newIndex = index.where((s) => s.id != id).toList();
      await File(_indexPath)
          .writeAsString(jsonEncode(newIndex.map((m) => m.toJson()).toList()));
    } catch (_) {}
  }

  /// 导出为 Markdown(返回文件路径)。
  Future<String?> exportMarkdown(String id, List<ChatMessage> messages) async {
    try {
      final exportDir = Directory(p.join(baseDir, 'oxygencode', 'exports'));
      exportDir.createSync(recursive: true);
      final buf = StringBuffer('# OxygenCode 会话导出 · $id\n\n');
      for (final m in messages) {
        final who = switch (m.role) {
          ChatRole.user => '## 👤 用户',
          ChatRole.assistant => '## 🤖 助手',
          ChatRole.tool => '### 🔧 工具结果',
          ChatRole.system => '## ⚙️ 系统',
        };
        buf.writeln(who);
        if (m.thinking != null && m.thinking!.isNotEmpty) {
          buf.writeln('> 思考:${m.thinking}');
        }
        buf.writeln(m.content);
        buf.writeln();
      }
      final path = p.join(exportDir.path, '$id.md');
      await File(path).writeAsString(buf.toString());
      return path;
    } catch (_) {
      return null;
    }
  }
}
