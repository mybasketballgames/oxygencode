/// 任务清单工具:TaskCreate / TaskUpdate / TaskList / TaskGet。
library;

import 'dart:convert';
import 'dart:io';

import 'tool.dart';
import '../../../llm/protocol.dart' as proto;

/// 基于工作区 JSON 文件的任务存储。
class FileTodoStore implements TodoStore {
  FileTodoStore(this._root);

  final String _root;
  List<TodoItem> _items = [];
  bool _loaded = false;

  String get _file => '$_root/.oxygencode/todos.json';

  void _ensureLoaded() {
    if (_loaded) return;
    _loaded = true;
    try {
      final f = File(_file);
      if (f.existsSync()) {
        final list = jsonDecode(f.readAsStringSync()) as List<dynamic>;
        _items = list
            .whereType<Map>()
            .map((m) => TodoItem(
                  id: m['id'] as String,
                  subject: m['subject'] as String,
                  status: m['status'] as String? ?? 'pending',
                ))
            .toList();
      }
    } catch (_) {
      _items = [];
    }
  }

  void _persist() {
    try {
      File(_file).parent.createSync(recursive: true);
      File(_file).writeAsStringSync(jsonEncode(_items.map((e) => e.toJson()).toList()));
    } catch (_) {}
  }

  @override
  List<TodoItem> get items {
    _ensureLoaded();
    return List.unmodifiable(_items);
  }

  @override
  TodoItem add(String subject) {
    _ensureLoaded();
    final item = TodoItem(
      id: 't${DateTime.now().millisecondsSinceEpoch}',
      subject: subject,
    );
    _items.add(item);
    _persist();
    return item;
  }

  @override
  TodoItem? update(String id, {String? subject, String? status}) {
    _ensureLoaded();
    for (final item in _items) {
      if (item.id == id) {
        if (subject != null) item.subject = subject;
        if (status != null &&
            ['pending', 'in_progress', 'completed'].contains(status)) {
          item.status = status;
        }
        _persist();
        return item;
      }
    }
    return null;
  }

  @override
  TodoItem? get(String id) {
    _ensureLoaded();
    for (final item in _items) {
      if (item.id == id) return item;
    }
    return null;
  }
}

/// 创建任务。
class TaskCreateTool extends Tool {
  @override
  String get name => 'TaskCreate';

  @override
  String get description => '创建一条任务(用于向用户展示执行计划进度)。';

  @override
  Map<String, dynamic> get parameters => Schemas.object(
        properties: {
          'subject': Schemas.string('任务标题(祈使句,如"修复登录页空指针")'),
        },
        requiredList: ['subject'],
      );

  @override
  bool get readOnly => true;

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> args,
    AgentServices services,
  ) async {
    final subject = (args['subject'] as String? ?? '').trim();
    if (subject.isEmpty) return ToolResult.error('subject 不能为空。');
    final item = services.todos.add(subject);
    return ToolResult('任务已创建:${item.id} · ${item.subject}');
  }
}

/// 更新任务状态。
class TaskUpdateTool extends Tool {
  @override
  String get name => 'TaskUpdate';

  @override
  String get description => '更新任务:改标题或改状态(pending / in_progress / completed)。';

  @override
  Map<String, dynamic> get parameters => Schemas.object(
        properties: {
          'taskId': Schemas.string('任务 ID'),
          'subject': Schemas.string('新标题(可选)'),
          'status': Schemas.string('新状态(可选):pending / in_progress / completed'),
        },
        requiredList: ['taskId'],
      );

  @override
  bool get readOnly => true;

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> args,
    AgentServices services,
  ) async {
    final id = args['taskId'] as String? ?? '';
    final updated = services.todos.update(
      id,
      subject: args['subject'] as String?,
      status: args['status'] as String?,
    );
    if (updated == null) return ToolResult.error('任务不存在:$id');
    return ToolResult('任务已更新:${updated.id} · ${updated.subject} · ${updated.status}');
  }
}

/// 列出任务。
class TaskListTool extends Tool {
  @override
  String get name => 'TaskList';

  @override
  String get description => '列出当前全部任务及状态。';

  @override
  Map<String, dynamic> get parameters => Schemas.object(properties: {});

  @override
  bool get readOnly => true;

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> args,
    AgentServices services,
  ) async {
    final items = services.todos.items;
    if (items.isEmpty) return ToolResult('当前没有任务。');
    final buf = StringBuffer();
    for (final item in items) {
      final mark = switch (item.status) {
        'completed' => '[x]',
        'in_progress' => '[~]',
        _ => '[ ]',
      };
      buf.writeln('$mark ${item.id} ${item.subject}');
    }
    return ToolResult(buf.toString());
  }
}

/// 查询单个任务。
class TaskGetTool extends Tool {
  @override
  String get name => 'TaskGet';

  @override
  String get description => '按 ID 查询任务详情。';

  @override
  Map<String, dynamic> get parameters => Schemas.object(
        properties: {'taskId': Schemas.string('任务 ID')},
        requiredList: ['taskId'],
      );

  @override
  bool get readOnly => true;

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> args,
    AgentServices services,
  ) async {
    final item = services.todos.get(args['taskId'] as String? ?? '');
    if (item == null) return ToolResult.error('任务不存在。');
    return ToolResult('${item.id}:${item.subject}(${item.status})');
  }
}

/// 供 UI 读取任务进度的便捷封装。
TodoStoreProgress todoProgress(TodoStore store) {
  final items = store.items;
  final done = items.where((e) => e.status == 'completed').length;
  final active = items.where((e) => e.status == 'in_progress').toList();
  return TodoStoreProgress(
    total: items.length,
    done: done,
    activeSubject: active.isEmpty ? null : active.first.subject,
  );
}

/// 任务进度快照。
class TodoStoreProgress {
  const TodoStoreProgress({
    required this.total,
    required this.done,
    this.activeSubject,
  });
  final int total;
  final int done;
  final String? activeSubject;
}

/// 兼容导入占位(避免协议包未使用告警)。
// ignore: unused_element
final proto.ChatRole _unusedRoleRef = proto.ChatRole.user;
