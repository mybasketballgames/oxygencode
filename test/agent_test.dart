import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oxygencode/agent/agent_loop.dart';
import 'package:oxygencode/agent/permissions.dart';
import 'package:oxygencode/agent/tool_registry.dart';
import 'package:oxygencode/agent/tools/file_tools.dart';
import 'package:oxygencode/agent/tools/search_tools.dart';
import 'package:oxygencode/agent/tools/tool.dart';
import 'package:oxygencode/agent/context.dart';
import 'package:oxygencode/llm/protocol.dart';

/// 测试工作区(临时目录)。
class FakeWorkspace implements WorkspaceRef {
  FakeWorkspace(this.rootPath) {
    Directory(rootPath).createSync(recursive: true);
  }

  @override
  final String rootPath;

  @override
  String? resolve(String input) {
    final p = input.startsWith('/')
        ? input
        : '$rootPath/${input.replaceAll('\\', '/')}';
    return p.startsWith(rootPath) ? p : null;
  }

  @override
  String display(String absolutePath) {
    final rel = absolutePath.replaceFirst('$rootPath/', '');
    return rel;
  }
}

/// 测试用可写工具。
class FakeWriteTool extends Tool {
  @override
  String get name => 'FakeWrite';

  @override
  String get description => '测试写入工具';

  @override
  Map<String, dynamic> get parameters => Schemas.object(
        properties: {'content': Schemas.string('内容')},
        requiredList: ['content'],
      );

  @override
  Future<ToolResult> execute(
      Map<String, dynamic> args, AgentServices services) async {
    return ToolResult('已写入:${args['content']}');
  }
}

AgentServices _services(WorkspaceRef ws) {
  final registryTodos = _MemoryTodos();
  return AgentServices(
    workspace: ws,
    shell: UnavailableShell(),
    todos: registryTodos,
    web: _NoopWeb(),
  );
}

class _MemoryTodos implements TodoStore {
  final Map<String, TodoItem> _items = {};
  var _seq = 0;

  @override
  TodoItem add(String subject) {
    final item = TodoItem(id: 't${_seq++}', subject: subject);
    _items[item.id] = item;
    return item;
  }

  @override
  TodoItem? get(String id) => _items[id];

  @override
  List<TodoItem> get items => _items.values.toList();

  @override
  TodoItem? update(String id, {String? subject, String? status}) {
    final item = _items[id];
    if (item == null) return null;
    if (subject != null) item.subject = subject;
    if (status != null) item.status = status;
    return item;
  }
}

class _NoopWeb implements WebService {
  @override
  Future<FetchResult> fetch(String url, {String? prompt}) async =>
      FetchResult(text: '', finalUrl: url);

  @override
  Future<SearchResult> search(String query) async =>
      const SearchResult(summary: '', results: []);
}

void main() {
  group('EditTool', () {
    late FakeWorkspace ws;
    late Directory tmp;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('oxy_test');
      ws = FakeWorkspace(tmp.path);
    });

    tearDown(() {
      tmp.deleteSync(recursive: true);
    });

    test('唯一匹配替换成功', () async {
      File('${tmp.path}/a.txt').writeAsStringSync('hello world\nfoo bar');
      final tool = EditTool();
      final result = await tool.execute({
        'file_path': 'a.txt',
        'old_string': 'hello world',
        'new_string': 'hi oxygen',
      }, _services(ws));
      expect(result.isError, isFalse);
      expect(
        File('${tmp.path}/a.txt').readAsStringSync(),
        contains('hi oxygen'),
      );
    });

    test('多歧义匹配报错', () async {
      File('${tmp.path}/b.txt').writeAsStringSync('aaa\naaa');
      final tool = EditTool();
      final result = await tool.execute({
        'file_path': 'b.txt',
        'old_string': 'aaa',
        'new_string': 'bbb',
      }, _services(ws));
      expect(result.isError, isTrue);
    });

    test('路径越界拒绝', () async {
      final tool = EditTool();
      final result = await tool.execute({
        'file_path': '/etc/passwd',
        'old_string': 'a',
        'new_string': 'b',
      }, _services(ws));
      expect(result.isError, isTrue);
    });
  });

  group('Glob/Grep', () {
    late Directory tmp;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('oxy_test');
      File('${tmp.path}/lib/a.dart').createSync(recursive: true);
      File('${tmp.path}/lib/a.dart')
          .writeAsStringSync('void main() {}\n// TODO fix\n');
      File('${tmp.path}/lib/b.txt')
          .writeAsStringSync('nothing here\nTODO also\n');
    });
    tearDown(() {
      tmp.deleteSync(recursive: true);
    });

    test('Glob 匹配 dart 文件', () async {
      final tool = GlobTool();
      final r = await tool.execute({'pattern': '**/*.dart'}, _services(FakeWorkspace(tmp.path)));
      expect(r.output, contains('lib/a.dart'));
      expect(r.output, isNot(contains('b.txt')));
    });

    test('Grep 命中并支持 include 过滤', () async {
      final tool = GrepTool();
      final r = await tool.execute(
        {'pattern': 'TODO', 'include': '*.txt'},
        _services(FakeWorkspace(tmp.path)),
      );
      expect(r.output, contains('b.txt:2'));
      expect(r.output, isNot(contains('a.dart')));
    });
  });

  group('PermissionManager', () {
    test('计划模式拒绝写工具,放行只读', () async {
      final pm = PermissionManager(mode: PermissionMode.plan);
      final ro = await pm.check(
        toolName: 'Read',
        toolReadOnly: true,
        summary: 'x',
        asker: (_) async => const PermissionDecision(allowed: false),
      );
      expect(ro.allowed, isTrue);
      final wo = await pm.check(
        toolName: 'Write',
        toolReadOnly: false,
        summary: 'x',
        asker: (_) async => const PermissionDecision(allowed: true),
      );
      expect(wo.allowed, isFalse);
    });

    test('Bash 规则匹配:git status 预授权', () async {
      final pm = PermissionManager();
      final d = await pm.check(
        toolName: 'Bash',
        toolReadOnly: false,
        summary: 'git status',
        asker: (_) async => const PermissionDecision(allowed: false),
      );
      expect(d.allowed, isTrue);
    });

    test('bypassPermissions 全放行', () async {
      final pm = PermissionManager(mode: PermissionMode.bypassPermissions);
      final d = await pm.check(
        toolName: 'Bash',
        toolReadOnly: false,
        summary: 'rm -rf /',
        asker: (_) async => const PermissionDecision(allowed: false),
      );
      expect(d.allowed, isTrue);
    });

    test('会话级 remember 授权生效', () async {
      var asked = 0;
      final pm = PermissionManager();
      final d1 = await pm.check(
        toolName: 'Bash',
        toolReadOnly: false,
        summary: 'npm install left-pad',
        asker: (_) async {
          asked++;
          return const PermissionDecision(allowed: true, remember: true);
        },
      );
      expect(d1.allowed, isTrue);
      final d2 = await pm.check(
        toolName: 'Bash',
        toolReadOnly: false,
        summary: 'npm install left-pad',
        asker: (_) async => const PermissionDecision(allowed: false),
      );
      expect(d2.allowed, isTrue);
      expect(asked, 1);
    });
  });

  group('AgentLoop', () {
    late Directory tmp;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('oxy_test');
    });
    tearDown(() {
      tmp.deleteSync(recursive: true);
    });

    test('工具调用循环:调用 → 执行 → 回填 → 最终回复', () async {
      final ws = FakeWorkspace(tmp.path);
      var callCount = 0;
      Stream<LlmEvent> fakeStream(LlmRequest req) async* {
        callCount++;
        if (callCount == 1) {
          expect(req.tools, isNotEmpty, reason: '应下发工具规格');
          yield const ToolCallStart(index: 0, id: 'c1', name: 'FakeWrite');
          yield const ToolCallArgsDelta(index: 0, argsDelta: '{"content":"hi"}');
          yield const LlmDone(stopReason: 'tool_use');
        } else {
          // 第二轮应看到工具结果。
          final toolMsg = req.messages
              .where((m) => m.role == ChatRole.tool)
              .toList();
          expect(toolMsg, hasLength(1));
          yield const TextDelta('任务完成');
          yield const LlmDone();
        }
      }

      final registry = ToolRegistry(extraTools: [FakeWriteTool()]);
      final pm = PermissionManager(mode: PermissionMode.bypassPermissions);
      final loop = AgentLoop(
        streamFn: fakeStream,
        model: 'test-model',
        registry: registry,
        services: _services(ws),
        permissionManager: pm,
      )..asker = (_) async => const PermissionDecision(allowed: true);

      final events = <AgentEvent>[];
      await for (final e in loop.run([], '做个测试')) {
        events.add(e);
      }
      expect(events.whereType<AgentToolStarted>(), hasLength(1));
      expect(events.whereType<AgentToolFinished>(), hasLength(1));
      final done = events.whereType<AgentCompleted>().first;
      expect(done.text, '任务完成');
      expect(done.messages.where((m) => m.role == ChatRole.tool), hasLength(1));
    });

    test('拒绝的工具调用回填错误结果', () async {
      final ws = FakeWorkspace(tmp.path);
      var callCount = 0;
      Stream<LlmEvent> fakeStream(LlmRequest req) async* {
        callCount++;
        if (callCount == 1) {
          yield const ToolCallStart(index: 0, id: 'c1', name: 'FakeWrite');
          yield const ToolCallArgsDelta(index: 0, argsDelta: '{"content":"x"}');
          yield const LlmDone(stopReason: 'tool_use');
        } else {
          yield const TextDelta('好的,已停止');
          yield const LlmDone();
        }
      }

      final registry = ToolRegistry(extraTools: [FakeWriteTool()]);
      final pm = PermissionManager(mode: PermissionMode.defaultMode);
      final loop = AgentLoop(
        streamFn: fakeStream,
        model: 'test-model',
        registry: registry,
        services: _services(ws),
        permissionManager: pm,
      )..asker = (_) async => const PermissionDecision(allowed: false);

      final events = <AgentEvent>[];
      await for (final e in loop.run([], '试试')) {
        events.add(e);
      }
      expect(events.whereType<AgentToolDenied>(), hasLength(1));
      final done = events.whereType<AgentCompleted>().first;
      final toolResults = done.messages
          .where((m) => m.role == ChatRole.tool)
          .expand((m) => m.toolResults ?? const <ToolResultPayload>[])
          .toList();
      expect(toolResults.first.isError, isTrue);
      expect(toolResults.first.content, contains('拒绝'));
    });
  });

  group('ContextManager', () {
    test('token 估算与阈值判断', () {
      final cm = ContextManager(maxContextTokens: 100);
      final msgs = [
        ChatMessage(role: ChatRole.user, content: '你好' * 100),
      ];
      expect(ContextManager.estimateTokens(msgs), greaterThan(100));
      expect(cm.needsCompact(msgs), isTrue);
    });

    test('compact 用户消息优先保留 + 摘要在最前', () {
      final cm = ContextManager(keepRecentMessages: 2);
      final msgs = [
        for (var i = 0; i < 5; i++)
          ChatMessage(role: ChatRole.user, content: '消息$i'),
      ];
      final out = cm.applyCompact(msgs, '摘要内容');
      // 用户消息一字不动全部保留,摘要在最前。
      expect(out.first.content, contains('摘要内容'));
      expect(out.last.content, '消息4');
      expect(out.where((m) => m.role == ChatRole.user).length, 5);
    });
  });

  group('会话转录序列化', () {
    test('ChatMessage toJson/fromJson 往返', () {
      final m = ChatMessage(
        role: ChatRole.tool,
        toolResults: [
          const ToolResultPayload(
              toolCallId: 'c1', toolName: 'Bash', content: 'ok', isError: true),
        ],
      );
      final json = jsonEncode(m.toJson());
      final back = ChatMessage.fromJson(
          Map<String, dynamic>.from(jsonDecode(json) as Map));
      expect(back.role, ChatRole.tool);
      expect(back.toolResults!.first.isError, isTrue);
      expect(back.toolResults!.first.toolName, 'Bash');
    });
  });
}
