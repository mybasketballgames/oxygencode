/// 聊天状态管理:Agent Loop 驱动的会话、权限审批桥、斜杠命令、compact。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../agent/agent_loop.dart';
import '../../agent/context.dart';
import '../../agent/hooks.dart';
import '../../agent/memory.dart';
import '../../agent/prompt_pack.dart';
import '../../agent/prompt_presets.dart';
import '../../agent/mcp/mcp_client.dart';
import '../../agent/permissions.dart';
import 'subagent_runs.dart';
import '../../agent/subagent.dart';
import '../../agent/tool_registry.dart';
import '../../agent/tools/task_tools.dart';
import '../../agent/tools/tool.dart';
import '../../agent/tools/web_tools.dart';
import '../../agent/workspace.dart';
import '../../design/tokens.dart';
import '../../linux_env/linux_env_manager.dart';
import '../../llm/llm_gateway.dart';
import '../../llm/provider_catalog.dart';
import '../../llm/provider_config.dart';
import '../../llm/protocol.dart';
import '../../plugins/plugin_manager.dart';
import '../settings/settings_controller.dart';
import '../sessions/session_store.dart';

/// 会话运行状态。
enum ChatStatus { idle, streaming, compacting }

/// UI 侧工具运行视图(流式过程中实时展示)。
class ToolRunView {
  ToolRunView({required this.tool, required this.summary, this.preview = ''});

  final String tool;
  final String summary;
  final String preview;

  /// null=运行中,true=成功,false=失败。
  bool? ok;
}

/// 任务清单刷新通知器(每轮结束后 refresh)。
class TodoRefreshNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void refresh() => state = state + 1;
}

final todoRefreshProvider = NotifierProvider<TodoRefreshNotifier, int>(
  TodoRefreshNotifier.new,
);

/// AI 自动拟标题开关(持久化)。
class AutoTitleNotifier extends Notifier<bool> {
  @override
  bool build() {
    Future.microtask(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        state = prefs.getBool('oxy.autoTitle') ?? true;
      } catch (_) {}
    });
    return true;
  }

  void set(bool value) {
    state = value;
    SharedPreferences.getInstance().then(
      (p) => p.setBool('oxy.autoTitle', value),
    );
  }
}

final autoTitleEnabledProvider = NotifierProvider<AutoTitleNotifier, bool>(
  AutoTitleNotifier.new,
);

/// 提示词风格开关(持久化)。
class PromptStyleNotifier extends Notifier<PromptStyle> {
  @override
  PromptStyle build() {
    Future.microtask(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final name = prefs.getString('oxy.promptStyle');
        state = PromptStyle.values.firstWhere(
          (s) => s.name == name,
          orElse: () => PromptStyle.concise,
        );
      } catch (_) {}
    });
    return PromptStyle.concise;
  }

  void set(PromptStyle style) {
    state = style;
    SharedPreferences.getInstance().then(
      (p) => p.setString('oxy.promptStyle', style.name),
    );
  }
}

final promptStyleProvider = NotifierProvider<PromptStyleNotifier, PromptStyle>(
  PromptStyleNotifier.new,
);

/// 工具详情展示模式:false=默认折叠,true=默认展开。
class ToolDetailExpandNotifier extends Notifier<bool> {
  @override
  bool build() {
    Future.microtask(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        state = prefs.getBool('oxy.toolDetailExpand') ?? false;
      } catch (_) {}
    });
    return false;
  }

  void set(bool value) {
    state = value;
    SharedPreferences.getInstance().then(
      (p) => p.setBool('oxy.toolDetailExpand', value),
    );
  }
}

final toolDetailExpandProvider =
    NotifierProvider<ToolDetailExpandNotifier, bool>(
      ToolDetailExpandNotifier.new,
    );

/// 聊天页整体状态。
class ChatState {
  const ChatState({
    this.messages = const [],
    this.liveTools = const [],
    this.status = ChatStatus.idle,
    this.error,
    this.sessionId,
    this.sessionTitle,
    this.queuedCount = 0,
    this.reconnecting = 0,
  });

  /// 会话转录(含工具结果消息)。
  final List<ChatMessage> messages;

  /// 流式过程中的实时工具行。
  final List<ToolRunView> liveTools;

  final ChatStatus status;
  final String? error;
  final String? sessionId;
  final String? sessionTitle;

  /// 排队待发送的消息数。
  final int queuedCount;

  /// 断线自动重连次数(0=未重连)。
  final int reconnecting;

  ChatState copyWith({
    List<ChatMessage>? messages,
    List<ToolRunView>? liveTools,
    ChatStatus? status,
    String? error,
    bool clearError = false,
    String? sessionId,
    String? sessionTitle,
    int? queuedCount,
    int? reconnecting,
  }) => ChatState(
    messages: messages ?? this.messages,
    liveTools: liveTools ?? this.liveTools,
    status: status ?? this.status,
    error: clearError ? null : (error ?? this.error),
    sessionId: sessionId ?? this.sessionId,
    sessionTitle: sessionTitle ?? this.sessionTitle,
    queuedCount: queuedCount ?? this.queuedCount,
    reconnecting: reconnecting ?? this.reconnecting,
  );
}

/// OxygenCode 基础系统提示词(原创实现)。
const String kBaseSystemPrompt =
    '你是 OxygenCode,运行在安卓设备上的 AI 编程智能体。\n'
    '【工作方式】先理解任务;需要信息时用只读工具(Read/Glob/Grep/WebFetch 等)查看;'
    '修改文件前先阅读相关内容;一次只做必要修改;完成后自我检查。\n'
    '任务复杂或步骤多时,先用 TaskCreate 建立任务清单,随执行用 TaskUpdate 更新状态。\n'
    '回答使用用户的语言;专业、简洁、结构清晰;代码用 Markdown 代码块并标注语言。\n\n'
    '【工具纪律(重要)】\n'
    '- 每次调用工具前先判断:是否真的需要?参数名必须与工具 Schema 完全一致。\n'
    '- 工具返回错误时,绝不原样重试:读错误信息,修正参数或换一种方法;'
    '连续两次失败就停下来,向用户说明卡点并请求指引。\n'
    '- 禁止重复调用同一工具+相同参数;发现没有新信息时立即停止工具调用并给出结论。\n'
    '- 单次任务的工具调用总量控制在 15 次以内;接近上限时停止扩展,总结已有结果。\n'
    '- 能用一次 Glob/Grep 解决的不要拆成十次;能用已有上下文回答的不要重复读取。\n'
    '- 若某工具始终不可用(如 Bash 提示 Ubuntu 环境未安装),改用其他工具或明确告知用户,'
    '不得反复重试。\n\n'
    '【图片能力】\n'
    '- 你具备图片理解能力:用户上传的图片或你调用 ViewImage 工具查看的图片,'
    '会以多模态内容块直接发送给你,可以直接分析其中的视觉内容。\n'
    '- 当用户要求查看/分析图片时,主动使用 ViewImage 工具;不要回复"无法查看图片"或'
    '"当前是文本模型"——图片已随消息发送给你,直接分析即可。\n'
    '- 若图片确实无法加载(损坏/格式不支持),如实说明原因,不要假装看到了。';

/// "深度思考"档位:0=关 1=低 2=中 3=高 4=极致。
/// 对支持思考的模型生效(如 Anthropic 扩展思考预算;其他厂商由模型自行推理)。
class ThinkingLevelNotifier extends Notifier<int> {
  @override
  int build() {
    Future.microtask(() => _load());
    return 0;
  }

  static const List<int> budgets = [0, 2048, 4096, 8192, 16384];
  static const List<String> labels = ['关', '低', '中', '高', '极致'];

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final v = prefs.getInt('oxy.thinkingLevel');
      if (v != null && v >= 0 && v < labels.length) state = v;
    } catch (_) {}
  }

  void set(int level) {
    if (level < 0 || level >= labels.length) return;
    state = level;
    SharedPreferences.getInstance().then(
      (p) => p.setInt('oxy.thinkingLevel', level),
    );
  }
}

final thinkingLevelProvider = NotifierProvider<ThinkingLevelNotifier, int>(
  ThinkingLevelNotifier.new,
);

/// 上下文额度(自动 compact 阈值,token):按主流模型窗口档位设置。
class ContextLimitNotifier extends Notifier<int> {
  @override
  int build() {
    Future.microtask(() => _load());
    return 131072;
  }

  /// 128K / 300K / 600K / 960K / 1M。
  static const List<int> options = [
    131072, // 128K
    307200, // 300K
    614400, // 600K
    983040, // 960K
    1048576, // 1M
  ];

  static String labelOf(int v) => switch (v) {
    131072 => '128K',
    307200 => '300K',
    614400 => '600K',
    983040 => '960K',
    1048576 => '1M',
    _ => '${v ~/ 1000}K',
  };

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final v = prefs.getInt('oxy.contextLimit');
      if (v != null && options.contains(v)) state = v;
    } catch (_) {}
  }

  void set(int value) {
    if (!options.contains(value)) return;
    state = value;
    SharedPreferences.getInstance().then(
      (p) => p.setInt('oxy.contextLimit', value),
    );
  }
}

final contextLimitProvider = NotifierProvider<ContextLimitNotifier, int>(
  ContextLimitNotifier.new,
);

/// 联网搜索胶囊开关(开启后在系统提示词中引导模型主动调用 WebSearch/WebFetch)。
class WebSearchToggleNotifier extends Notifier<bool> {
  @override
  bool build() {
    Future.microtask(() => _load());
    return false;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      state = prefs.getBool('oxy.webSearch') ?? false;
    } catch (_) {}
  }

  void toggle() {
    state = !state;
    SharedPreferences.getInstance().then(
      (p) => p.setBool('oxy.webSearch', state),
    );
  }
}

final webSearchEnabledProvider =
    NotifierProvider<WebSearchToggleNotifier, bool>(
      WebSearchToggleNotifier.new,
    );

/// 权限模式(计划模式胶囊 / 设置页都可切换;默认值持久化)。
class PermissionModeNotifier extends Notifier<PermissionMode> {
  @override
  PermissionMode build() {
    Future.microtask(() => _load());
    return PermissionMode.defaultMode;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final v = prefs.getString('oxy.permissionMode');
      if (v != null) {
        state = PermissionMode.values.firstWhere(
          (m) => m.name == v,
          orElse: () => PermissionMode.defaultMode,
        );
      }
    } catch (_) {}
  }

  void set(PermissionMode mode) {
    state = mode;
    SharedPreferences.getInstance().then(
      (p) => p.setString('oxy.permissionMode', mode.name),
    );
  }

  void togglePlan() => state = state == PermissionMode.plan
      ? PermissionMode.defaultMode
      : PermissionMode.plan;
}

/// 用户自定义的 Bash 放行前缀(权限设置页维护,持久化)。
class AllowedPrefixesNotifier extends Notifier<List<String>> {
  @override
  List<String> build() {
    Future.microtask(() => _load());
    return const [];
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      state = prefs.getStringList('oxy.bashPrefixes') ?? const [];
    } catch (_) {}
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('oxy.bashPrefixes', state);
    } catch (_) {}
  }

  void add(String prefix) {
    final p = prefix.trim();
    if (p.isEmpty || state.contains(p)) return;
    state = [...state, p];
    _persist();
  }

  void remove(String prefix) {
    state = state.where((e) => e != prefix).toList();
    _persist();
  }
}

final allowedPrefixesProvider =
    NotifierProvider<AllowedPrefixesNotifier, List<String>>(
      AllowedPrefixesNotifier.new,
    );

final permissionModeProvider =
    NotifierProvider<PermissionModeNotifier, PermissionMode>(
      PermissionModeNotifier.new,
    );

/// 待审批的权限请求(UI 弹审批卡)。
class PendingApproval {
  PendingApproval({
    required this.tool,
    required this.summary,
    required this.completer,
  });

  final String tool;
  final String summary;
  final Completer<PermissionDecision> completer;
}

class PendingApprovalNotifier extends Notifier<PendingApproval?> {
  @override
  PendingApproval? build() => null;

  void set(PendingApproval? value) => state = value;
}

final pendingApprovalProvider =
    NotifierProvider<PendingApprovalNotifier, PendingApproval?>(
      PendingApprovalNotifier.new,
    );

/// 全局工具注册表(含 Task 子代理派发;插件/动态/MCP 工具向其注册)。
final toolRegistryProvider = Provider<ToolRegistry>((ref) {
  return ToolRegistry(extraTools: [TaskTool()]);
});

/// 计划批准流:计划完成后置非空,UI 弹批准对话框。
class PlanApprovalNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? value) => state = value;
}

final planApprovalProvider = NotifierProvider<PlanApprovalNotifier, String?>(
  PlanApprovalNotifier.new,
);

/// Shell 执行器:Linux 环境就绪时走 proot Ubuntu,否则不可用兜底。
final shellRunnerProvider = Provider<ShellRunner>((ref) {
  final env = ref.watch(linuxEnvProvider);
  if (env.ready) return LinuxShell();
  return UnavailableShell();
});

/// 应用文档目录(平台通道不可用时回退,测试环境安全)。
Future<String> documentsBaseDir() async {
  try {
    final dir = await getApplicationDocumentsDirectory();
    return dir.path;
  } catch (_) {
    return Directory.systemTemp.path;
  }
}

/// 会话存储。
final sessionStoreFutureProvider = FutureProvider<SessionStore>((ref) async {
  return SessionStore(await documentsBaseDir());
});

/// 会话列表(可刷新)。
class SessionsListNotifier extends Notifier<List<SessionMeta>> {
  @override
  List<SessionMeta> build() {
    Future.microtask(() => reload());
    return const [];
  }

  Future<void> reload() async {
    try {
      final store = await ref.read(sessionStoreFutureProvider.future);
      state = await store.listSessions();
    } catch (_) {
      state = const [];
    }
  }

  Future<void> remove(String id) async {
    try {
      final store = await ref.read(sessionStoreFutureProvider.future);
      await store.deleteSession(id);
      await reload();
    } catch (_) {}
  }
}

final sessionsListProvider =
    NotifierProvider<SessionsListNotifier, List<SessionMeta>>(
      SessionsListNotifier.new,
    );

/// 聊天控制器。
class ChatController extends Notifier<ChatState> {
  StreamSubscription<AgentEvent>? _sub;
  final List<({String text, List<ChatAttachment> attachments})> _queue = [];
  SubagentRunnerHolder? _subagentHolder;

  @override
  ChatState build() {
    ref.onDispose(() => _sub?.cancel());
    return ChatState(sessionId: _newSessionId());
  }

  static String _newSessionId() => 's${DateTime.now().millisecondsSinceEpoch}';

  // ---------- 公开操作 ----------

  /// 发送一条用户消息(或斜杠命令)。忙碌时自动排队,当前轮结束后依次发送。
  Future<void> send(
    String text, {
    int attempt = 0,
    List<ChatAttachment> attachments = const [],
  }) async {
    final content = text.trim();
    if (content.isEmpty && attachments.isEmpty) return;

    // 忙碌:入队,等当前轮结束后自动发送(对话排队)。
    if (state.status != ChatStatus.idle) {
      _queue.add((text: content, attachments: attachments));
      state = state.copyWith(queuedCount: _queue.length);
      return;
    }

    if (attempt > 0) {
      // 自动重连:移除上一轮追加的用户消息,保留干净历史重新发起。
      final trimmed = [...state.messages];
      while (trimmed.isNotEmpty &&
          trimmed.last.role == ChatRole.user &&
          trimmed.last.content == content) {
        trimmed.removeLast();
        break;
      }
      state = state.copyWith(
        messages: trimmed,
        reconnecting: attempt,
        error: '连接中断,正在自动重连($attempt/3)…',
      );
    }

    if (content.startsWith('/')) {
      await _handleCommand(content);
      return;
    }

    final config = ref.read(activeConfigProvider);
    if (config == null) {
      state = state.copyWith(error: '请先在设置中添加并选择一个模型供应商');
      return;
    }

    final registry = ref.read(toolRegistryProvider);
    final services = await _buildServices();
    _wireSubagentRunner(config, services);
    await _ensureMcpTools(registry, services.workspace.rootPath);
    final memory = MemoryManager(services.workspace.rootPath);
    final history = _cleanHistory(state.messages);
    final planMode = ref.read(permissionModeProvider) == PermissionMode.plan;

    // 自动 compact(阈值由用户在对话界面调节)。
    final contextMgr = ContextManager(
      maxContextTokens: ref.read(contextLimitProvider),
    );
    var effectiveHistory = history;
    if (contextMgr.needsCompact(history)) {
      await _runCompact(contextMgr, config.model, force: false);
      if (state.status != ChatStatus.idle) return;
      effectiveHistory = _cleanHistory(state.messages);
    }

    // 追加用户消息(供 UI 立即显示;Agent 内部自行构造)。
    state = state.copyWith(
      messages: [
        ...effectiveHistory,
        ChatMessage(
          role: ChatRole.user,
          content: content,
          attachments: attachments.isEmpty ? null : attachments,
        ),
      ],
      status: ChatStatus.streaming,
      clearError: true,
      liveTools: [],
      sessionTitle: state.sessionTitle ?? _titleFrom(content),
    );

    // 权限:默认规则 + 用户自定义放行前缀。
    final pm = PermissionManager(
      mode: ref.read(permissionModeProvider),
      rules: [
        ...PermissionManager.defaultRules(),
        for (final prefix in ref.read(allowedPrefixesProvider))
          PermissionRule(tool: 'Bash', pattern: prefix, allow: true),
      ],
    );
    final hooks = await HookManager.load(services.workspace.rootPath);
    final thinkingLevel = ref.read(thinkingLevelProvider);
    final loop = AgentLoop(
      streamFn: LlmGateway(config: config).stream,
      model: config.model,
      registry: registry,
      services: services,
      permissionManager: pm,
      systemPrompt: await _buildSystemPromptAsync(services, memory),
      readOnlyOnly: planMode,
      thinkingBudget:
          thinkingLevel > 0 && config.protocol == ProviderProtocol.anthropic
          ? ThinkingLevelNotifier.budgets[thinkingLevel]
          : null,
      hooks: hooks,
      enableImageInput: config.enableImageInput,
    )..asker = _askPermission;

    _sub?.cancel();
    _sub = loop
        .run(effectiveHistory, content, attachments: attachments)
        .listen(
          (event) => _onAgentEvent(event),
          onError: (Object e) {
            _sub?.cancel();
            if (attempt < 2) {
              // 断网/流失败自动重连,最多 3 次。
              Future<void>.delayed(Duration(seconds: 1 + attempt)).then(
                (_) => send(
                  content,
                  attempt: attempt + 1,
                  attachments: attachments,
                ),
              );
              return;
            }
            state = state.copyWith(
              status: ChatStatus.idle,
              reconnecting: 0,
              error: '连接失败(已自动重连 3 次):$e',
            );
            _saveSession();
            _endKeepAlive();
            _dequeue();
          },
          onDone: () {
            if (state.status == ChatStatus.streaming) {
              state = state.copyWith(
                status: ChatStatus.idle,
                reconnecting: 0,
                clearError: true,
              );
              _saveSession();
            }
            _endKeepAlive();
            _dequeue();
          },
        );

    // 执行期间启动前台服务保活,防止退到后台被系统冻结打断。
    _beginKeepAlive();
  }

  /// 执行期间的前台服务保活。
  Future<void> _beginKeepAlive() async {
    try {
      if (!await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.startService(
          notificationTitle: 'OxygenCode 任务执行中',
          notificationText: '正在执行对话与工具调用,返回桌面不会中断',
        );
      }
    } catch (_) {}
  }

  Future<void> _endKeepAlive() async {
    try {
      if (_queue.isNotEmpty) {
        // 还有排队任务,保持保活直到全部完成。
        return;
      }
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.stopService();
      }
    } catch (_) {}
  }

  /// 当前轮结束后发送队列中的下一条消息。
  void _dequeue() {
    if (_queue.isEmpty) return;
    final next = _queue.removeAt(0);
    state = state.copyWith(queuedCount: _queue.length);
    Future.microtask(() => send(next.text, attachments: next.attachments));
  }

  /// 清空排队消息。
  void clearQueue() {
    _queue.clear();
    state = state.copyWith(queuedCount: 0);
  }

  /// 重试最后一轮:截断末轮响应后,重新发送最后的用户输入。
  /// 用于连接中断、流失败后的"重连重试"。
  Future<void> retryLast() async {
    if (state.status != ChatStatus.idle) return;
    final msgs = [...state.messages];
    int? lastUserIdx;
    for (var i = msgs.length - 1; i >= 0; i--) {
      if (msgs[i].role == ChatRole.user) {
        lastUserIdx = i;
        break;
      }
    }
    if (lastUserIdx == null) return;
    final text = msgs[lastUserIdx].content;
    if (text.startsWith('/')) return;
    final attachments =
        msgs[lastUserIdx].attachments ?? const <ChatAttachment>[];
    msgs.removeRange(lastUserIdx, msgs.length);
    state = state.copyWith(messages: msgs, clearError: true);
    _saveSession();
    await send(text, attachments: attachments);
  }

  /// 中断当前执行。
  void stop() {
    _sub?.cancel();
    if (state.status != ChatStatus.idle) {
      state = state.copyWith(status: ChatStatus.idle);
      _saveSession();
    }
    _endKeepAlive();
  }

  /// 清空会话(保留会话 ID)。
  void clear() {
    _sub?.cancel();
    state = ChatState(sessionId: state.sessionId ?? _newSessionId());
    _saveSession();
  }

  /// 开启新会话。
  void newSession() {
    _sub?.cancel();
    _queue.clear();
    state = ChatState(sessionId: _newSessionId());
    // 切新对话清空未执行的计划卡与子智能体运行记录。
    ref.read(planApprovalProvider.notifier).set(null);
    ref.read(subagentRunsProvider.notifier).clear();
    ref.read(sessionsListProvider.notifier).reload();
  }

  /// 加载历史会话。
  Future<void> loadSession(String id) async {
    if (state.status != ChatStatus.idle) return;
    try {
      final store = await ref.read(sessionStoreFutureProvider.future);
      final messages = await store.loadSession(id);
      final metas = await store.listSessions();
      final meta = metas.where((m) => m.id == id).firstOrNull;
      state = ChatState(
        messages: messages,
        sessionId: id,
        sessionTitle: meta?.title,
      );
    } catch (e) {
      state = state.copyWith(error: '加载会话失败:$e');
    }
  }

  /// 撤回最近一轮:移除最后一条用户消息及其后的助手/工具消息,
  /// 返回被撤回的用户输入(供输入框回填)。
  String? recallLastTurn() {
    if (state.status != ChatStatus.idle) return null;
    final msgs = [...state.messages];
    int? lastUserIdx;
    for (var i = msgs.length - 1; i >= 0; i--) {
      if (msgs[i].role == ChatRole.user) {
        lastUserIdx = i;
        break;
      }
    }
    if (lastUserIdx == null) return null;
    final userText = msgs[lastUserIdx].content;
    // 撤回命令通知类消息不回填。
    final isCommand = userText.startsWith('/');
    msgs.removeRange(lastUserIdx, msgs.length);
    state = state.copyWith(messages: msgs, clearError: true);
    _saveSession();
    return isCommand ? null : userText;
  }

  /// 删除指定位置的消息。若删除的是带工具调用的助手消息,连带其后工具结果。
  void deleteMessageAt(int index) {
    if (state.status != ChatStatus.idle) return;
    final msgs = [...state.messages];
    if (index < 0 || index >= msgs.length) return;
    final m = msgs[index];
    if (m.role == ChatRole.system) return;
    msgs.removeAt(index);
    // 助手消息携带工具调用时,紧跟其后的 tool 结果一并删除。
    if (m.role == ChatRole.assistant && (m.toolCalls?.isNotEmpty ?? false)) {
      if (index < msgs.length && msgs[index].role == ChatRole.tool) {
        msgs.removeAt(index);
      }
    }
    state = state.copyWith(messages: msgs, clearError: true);
    _saveSession();
  }

  /// 导出当前会话为 Markdown,返回导出路径。
  Future<String?> exportCurrent() async {
    try {
      final store = await ref.read(sessionStoreFutureProvider.future);
      return store.exportMarkdown(state.sessionId ?? 'unknown', state.messages);
    } catch (_) {
      return null;
    }
  }

  // ---------- Agent 事件 ----------

  void _onAgentEvent(AgentEvent event) {
    switch (event) {
      case AgentTextDelta():
        _appendAssistant((m) => m.content += event.text);
      case AgentThinkingDelta():
        _appendAssistant((m) => m.thinking = (m.thinking ?? '') + event.text);
      case AgentToolStarted():
        state = state.copyWith(
          liveTools: [
            ...state.liveTools,
            ToolRunView(tool: event.tool, summary: event.summary),
          ],
        );
      case AgentToolFinished():
        _markLastRunningTool(event.ok);
        // 任务类工具执行后刷新对话区清单卡。
        if (event.tool.startsWith('Task')) {
          ref.read(todoRefreshProvider.notifier).refresh();
        }
      case AgentToolDenied():
        _markLastRunningTool(false);
      case AgentBlockBreak():
        // 每轮工具调用后收束成一个块:清空实时工具行,插入分隔标记。
        state = state.copyWith(
          messages: [
            ...state.messages,
            ChatMessage(
              role: ChatRole.system,
              content: '── 第 ${event.turn} 轮 · ${event.toolCount} 次工具调用 ──',
            ),
          ],
          liveTools: [],
        );
      case AgentCompleted():
        state = state.copyWith(
          messages: event.messages,
          liveTools: [],
          status: ChatStatus.idle,
        );
        _saveSession();
        _endKeepAlive();
        ref.read(sessionsListProvider.notifier).reload();
        // AI 自动拟标题(首轮完成后,异步不阻塞)。
        if (state.messages.where((m) => m.role == ChatRole.user).length == 1) {
          _autoTitle();
        }
        // 计划模式下产出计划 → 触发批准对话框。
        if (ref.read(permissionModeProvider) == PermissionMode.plan &&
            event.text.isNotEmpty) {
          ref.read(planApprovalProvider.notifier).set(event.text);
        }
      case AgentFailed():
        state = state.copyWith(
          messages: event.messages,
          liveTools: [],
          status: ChatStatus.idle,
          error: event.message,
        );
        _saveSession();
        _endKeepAlive();
        ref.read(sessionsListProvider.notifier).reload();
    }
  }

  void _markLastRunningTool(bool ok) {
    final live = [...state.liveTools];
    for (var i = live.length - 1; i >= 0; i--) {
      if (live[i].ok == null) {
        live[i].ok = ok;
        break;
      }
    }
    state = state.copyWith(liveTools: live);
  }

  void _appendAssistant(void Function(ChatMessage m) mutate) {
    final msgs = [...state.messages];
    if (msgs.isNotEmpty && msgs.last.role == ChatRole.assistant) {
      final last = msgs.last;
      mutate(last);
      msgs[msgs.length - 1] = last;
    } else {
      final m = ChatMessage(role: ChatRole.assistant);
      mutate(m);
      msgs.add(m);
    }
    state = state.copyWith(messages: msgs);
  }

  // ---------- 子代理 / MCP / Skills ----------

  /// 注入子代理执行器(每次发送时刷新,保证使用当前网关)。
  void _wireSubagentRunner(ProviderConfig config, AgentServices services) {
    _subagentHolder ??= SubagentRunnerHolder.instance;
    SubagentRunnerHolder.instance.set(_runSubagent(config, services));
  }

  Future<TaskOutcome> Function(String, String) _runSubagent(
    ProviderConfig config,
    AgentServices services,
  ) {
    return (String type, String prompt) async {
      final runs = ref.read(subagentRunsProvider.notifier);
      final runId = runs.startRun(type, prompt);
      // 文本增量缓冲(节流刷新到运行记录)。
      var textBuf = '';
      var lastFlush = DateTime.now();
      void flushText({bool force = false}) {
        if (textBuf.isEmpty) return;
        final now = DateTime.now();
        if (!force && now.difference(lastFlush).inMilliseconds < 700) return;
        runs.appendTurn(runId, SubagentTurn(role: 'assistant', text: textBuf));
        textBuf = '';
        lastFlush = now;
      }

      try {
        final defs = await loadSubagents(services.workspace.rootPath);
        final def = defs.where((d) => d.name == type).firstOrNull;
        if (def == null) {
          runs.finishRun(runId, ok: false, summary: '未找到子代理类型 [$type]');
          return TaskOutcome(
            text: '未找到子代理类型 [$type]。可用: ${defs.map((d) => d.name).join("、")}',
            ok: false,
          );
        }
        // 白名单注册表(排除 Task 本身,避免子代理嵌套派发)。
        final base = ref.read(toolRegistryProvider);
        final chosen = base.tools
            .where((t) => t.name != 'Task')
            .where((t) => def.tools == null || def.tools!.contains(t.name))
            .toList();
        final subRegistry = ToolRegistry.fromTools(chosen);
        final subLoop = AgentLoop(
          streamFn: LlmGateway(config: config).stream,
          model: config.model,
          registry: subRegistry,
          services: services,
          permissionManager: PermissionManager(
            mode: def.readOnly
                ? PermissionMode.plan
                : PermissionMode.bypassPermissions,
          ),
          systemPrompt: '${def.prompt}\n\n${await _envSection(services)}',
          readOnlyOnly: def.readOnly,
          maxTurns: def.maxTurns,
        )..asker = _askPermission;

        String brief(String s, [int max = 600]) =>
            s.length <= max ? s : '${s.substring(0, max)}…(已截断)';
        List<SubagentTurn> turnsFrom(List<ChatMessage> msgs) {
          final out = <SubagentTurn>[];
          for (final m in msgs) {
            switch (m.role) {
              case ChatRole.user:
                if (m.content.trim().isNotEmpty) {
                  out.add(SubagentTurn(role: 'user', text: m.content));
                }
              case ChatRole.assistant:
                if (m.content.trim().isNotEmpty) {
                  out.add(SubagentTurn(role: 'assistant', text: m.content));
                }
                for (final tc in m.toolCalls ?? const <ToolCallRequest>[]) {
                  out.add(
                    SubagentTurn(
                      role: 'tool',
                      tool: tc.name,
                      text: '参数: ${brief(tc.argumentsJson)}',
                    ),
                  );
                }
              case ChatRole.tool:
                for (final tr in m.toolResults ?? const <ToolResultPayload>[]) {
                  out.add(
                    SubagentTurn(
                      role: 'tool',
                      tool: tr.toolName,
                      text:
                          '→ ${tr.isError ? "失败" : "完成"}: ${brief(tr.content)}',
                      isError: tr.isError,
                    ),
                  );
                }
              case ChatRole.system:
                break;
            }
          }
          return out;
        }

        final buf = StringBuffer();
        await for (final ev in subLoop.run([], prompt)) {
          switch (ev) {
            case AgentTextDelta(:final text):
              textBuf += text;
              flushText();
            case AgentToolStarted(:final tool, :final summary):
              flushText(force: true);
              runs.appendTurn(
                runId,
                SubagentTurn(
                  role: 'tool',
                  tool: tool,
                  text: '参数: ${brief(summary)}',
                  running: true,
                ),
              );
            case AgentToolFinished(
              :final tool,
              :final ok,
              :final outputPreview,
            ):
              flushText(force: true);
              runs.completeToolTurn(runId, tool, outputPreview, ok: ok);
            case AgentToolDenied(:final tool):
              flushText(force: true);
              runs.appendTurn(
                runId,
                SubagentTurn(
                  role: 'tool',
                  tool: tool,
                  text: '→ 权限拒绝',
                  isError: true,
                ),
              );
            case AgentCompleted():
              buf.write(ev.text);
              flushText(force: true);
              runs.replaceTurns(runId, turnsFrom(ev.messages));
              runs.finishRun(runId, ok: true, summary: ev.text);
            case AgentFailed():
              flushText(force: true);
              runs.finishRun(runId, ok: false, summary: ev.message);
              return TaskOutcome(text: ev.message, ok: false);
            default:
              break;
          }
        }
        return TaskOutcome(text: buf.isEmpty ? '(子代理未返回文本)' : buf.toString());
      } catch (e) {
        runs.finishRun(runId, ok: false, summary: '子代理执行异常:$e');
        return TaskOutcome(text: '子代理执行异常:$e', ok: false);
      }
    };
  }

  /// 每会话一次性注册 MCP 工具与插件脚本工具。
  Future<void> _ensureMcpTools(ToolRegistry registry, String root) async {
    if (!registry.mcpLoaded) {
      registry.mcpLoaded = true;
      try {
        await registerMcpTools(registry, root);
      } catch (_) {}
    }
    if (!registry.pluginToolsLoaded) {
      registry.pluginToolsLoaded = true;
      try {
        PluginManager.instance.registerScriptTools(registry);
      } catch (_) {}
    }
  }

  // ---------- 权限审批桥 ----------

  Future<PermissionDecision> _askPermission(PermissionRequest req) {
    final completer = Completer<PermissionDecision>();
    ref
        .read(pendingApprovalProvider.notifier)
        .set(
          PendingApproval(
            tool: req.tool,
            summary: req.summary,
            completer: completer,
          ),
        );
    return completer.future.then((d) {
      ref.read(pendingApprovalProvider.notifier).set(null);
      return d;
    });
  }

  // ---------- 斜杠命令 ----------

  Future<void> _handleCommand(String input) async {
    final parts = input.substring(1).split(' ');
    final name = parts.first.toLowerCase();
    final args = parts.skip(1).join(' ').trim();

    switch (name) {
      case 'help':
        _notice(_helpText());
      case 'clear':
        clear();
      case 'new':
        newSession();
        _notice('已开启新会话。');
      case 'compact':
        final config = ref.read(activeConfigProvider);
        if (config == null) {
          _notice('未配置模型供应商,无法压缩。');
        } else {
          await _runCompact(
            ContextManager(maxContextTokens: ref.read(contextLimitProvider)),
            config.model,
            force: true,
          );
        }
      case 'model':
        _notice('请在右上角设置页中切换供应商与模型。');
      case 'env':
        _notice('Linux 环境管理位于:设置 → Linux 环境(提供 Ubuntu 与运行时安装)。');
      case 'tools':
        final registry = ref.read(toolRegistryProvider);
        final names = registry.tools.map((t) => t.name).join('、');
        _notice('可用工具(${registry.tools.length}):$names');
      case 'plugins':
        _notice('插件市场位于:设置 → 插件(GitHub oxy-* 仓库)。');
      default:
        // 先查插件命令,再查工作区自定义命令。
        final pluginTemplate = PluginManager.instance.customCommands[name];
        if (pluginTemplate != null) {
          await send(pluginTemplate.replaceAll(r'$ARGUMENTS', args));
          return;
        }
        final template = await _loadCustomCommand(name);
        if (template == null) {
          _notice('未知命令 /$name。输入 /help 查看可用命令。');
          return;
        }
        final prompt = template.replaceAll(r'$ARGUMENTS', args);
        await send(prompt);
    }
  }

  void _notice(String text) {
    state = state.copyWith(
      messages: [
        ...state.messages,
        ChatMessage(role: ChatRole.assistant, content: text),
      ],
    );
    _saveSession();
  }

  String _helpText() => '''可用命令:
/help — 显示本帮助
/new — 开启新会话
/clear — 清空当前会话
/compact — 压缩上下文(手动)
/model — 模型切换指引
/env — Linux 环境指引
/tools — 列出可用工具
/plugins — 插件市场指引

自定义命令:放在工作区 .oxygencode/commands/<名称>.md,正文即提示词模板,\$ARGUMENTS 会被替换为参数。''';

  Future<String?> _loadCustomCommand(String name) async {
    try {
      final ws = await Workspace.instance();
      final f = File('${ws.rootPath}/.oxygencode/commands/$name.md');
      if (f.existsSync()) return f.readAsStringSync();
      return null;
    } catch (_) {
      return null;
    }
  }

  // ---------- compact ----------

  Future<void> _runCompact(
    ContextManager contextMgr,
    String model, {
    required bool force,
  }) async {
    final history = _cleanHistory(state.messages);
    if (history.isEmpty) return;
    if (!force && !contextMgr.needsCompact(history)) return;

    state = state.copyWith(status: ChatStatus.compacting);
    try {
      final config = ref.read(activeConfigProvider);
      if (config == null) {
        state = state.copyWith(status: ChatStatus.idle);
        return;
      }
      final req = contextMgr.compactRequest(history, model);
      final buf = StringBuffer();
      await for (final ev in LlmGateway(config: config).stream(req)) {
        if (ev is TextDelta) buf.write(ev.text);
        if (ev is LlmError) {
          state = state.copyWith(
            status: ChatStatus.idle,
            error: '压缩失败:${ev.message}',
          );
          return;
        }
      }
      final compacted = contextMgr.applyCompact(history, buf.toString());
      state = state.copyWith(
        messages: compacted,
        status: ChatStatus.idle,
        clearError: true,
      );
      _notice(force ? '上下文已压缩。' : '上下文较长,已自动压缩。');
    } catch (e) {
      state = state.copyWith(status: ChatStatus.idle, error: '压缩失败:$e');
    }
  }

  // ---------- 内部 ----------

  /// 深拷贝历史(去除尾空助手消息)。
  List<ChatMessage> _cleanHistory(List<ChatMessage> messages) {
    // system 消息仅用于 UI 分块/压缩断点;发给模型时转成 user 文本,
    // 否则断点摘要会丢失(用户消息仍原文保留)。
    final msgs = messages
        .map(
          (m) => ChatMessage(
            role: m.role == ChatRole.system ? ChatRole.user : m.role,
            content: m.content,
            thinking: m.thinking,
            toolCalls: m.toolCalls,
            toolResults: m.toolResults,
          ),
        )
        .toList();
    while (msgs.isNotEmpty &&
        msgs.last.role == ChatRole.assistant &&
        msgs.last.content.isEmpty &&
        (msgs.last.toolCalls?.isEmpty ?? true)) {
      msgs.removeLast();
    }
    return msgs;
  }

  Future<AgentServices> _buildServices() async {
    final ws = await Workspace.instance();
    final todos = FileTodoStore(ws.rootPath);
    return AgentServices(
      workspace: ws,
      shell: ref.read(shellRunnerProvider),
      todos: todos,
      web: DioWebService(),
    );
  }

  Future<String> _buildSystemPromptAsync(
    AgentServices services,
    MemoryManager memory,
  ) async {
    final style = ref.read(promptStyleProvider);
    final buf = StringBuffer(
      style == PromptStyle.claudeLike
          ? PromptSections.claudeLike()
          : kBaseSystemPrompt,
    );
    buf.writeln(await _envSection(services));
    final oxy = memory.load();
    if (oxy != null) {
      buf.writeln();
      buf.writeln('## 工作区记忆(OXYGEN.md)');
      buf.writeln(oxy);
    }
    final skills = await _skillsSection(services.workspace.rootPath);
    if (skills != null) {
      buf.writeln();
      buf.writeln('## 可用技能(Skills)');
      buf.writeln(skills);
    }
    final pluginPrompt = OxyThemeOverrides.promptAdditions.toString();
    if (pluginPrompt.trim().isNotEmpty) {
      buf.writeln();
      buf.writeln('## 插件补充约定');
      buf.writeln(pluginPrompt);
    }
    if (ref.read(webSearchEnabledProvider)) {
      buf.writeln();
      buf.writeln('## 联网搜索');
      buf.writeln(
        '用户已开启联网搜索:凡涉及最新信息、版本号、新闻、外部文档,'
        '请主动调用 WebSearch 检索,并用 WebFetch 阅读关键页面,不要凭记忆回答时效性问题。',
      );
    }
    // 用户导入并勾选的提示词包:固定部分全文注入,按需部分仅注入索引。
    final pack = await PromptPackService.instance.loadSelected();
    if (pack.fixed.isNotEmpty) {
      buf.writeln();
      buf.writeln('## 补充提示词包(固定注入,按序生效)');
      for (final s in pack.fixed) {
        buf.writeln();
        buf.writeln('### ${s.name}');
        buf.writeln(s.content);
      }
    }
    if (pack.onDemand.isNotEmpty) {
      buf.writeln();
      buf.writeln('## 提示词包索引(按需加载)');
      buf.writeln(
        '以下提示词文件已入库,未全文注入。当当前任务与其规则相关、'
        '需要详细指令时,调用 PromptPack 工具传入文件名获取全文:',
      );
      for (final s in pack.onDemand) {
        buf.writeln('- ${s.name}:${s.content}');
      }
    }
    return buf.toString();
  }

  Future<String> _envSection(AgentServices services) async {
    final buf = StringBuffer();
    buf.writeln('## 运行环境');
    buf.writeln('- 工作区目录:${services.workspace.rootPath}');
    buf.writeln('- 平台:Android(文件工具被限制在工作区内;Bash 运行于内置 Ubuntu 环境)');
    buf.writeln('- 当前时间:${DateTime.now().toIso8601String()}');
    return buf.toString();
  }

  /// 扫描 .oxygencode/skills/*/SKILL.md 列出技能清单。
  Future<String?> _skillsSection(String root) async {
    try {
      final dir = Directory('$root/.oxygencode/skills');
      if (!dir.existsSync()) return null;
      final lines = <String>[];
      for (final d in dir.listSync().whereType<Directory>()) {
        final f = File('${d.path}/SKILL.md');
        if (!f.existsSync()) continue;
        final content = f.readAsStringSync();
        // 提取 frontmatter 的 name/description。
        String? name;
        String? desc;
        if (content.startsWith('---')) {
          final end = content.indexOf('\n---', 3);
          if (end > 0) {
            final fm = content.substring(3, end);
            for (final line in fm.split('\n')) {
              final idx = line.indexOf(':');
              if (idx < 0) continue;
              final key = line.substring(0, idx).trim().toLowerCase();
              final value = line.substring(idx + 1).trim();
              if (key == 'name') name = value;
              if (key == 'description') desc = value;
            }
          }
        }
        name ??= d.path.split('/').last;
        final firstText = content
            .replaceAll(RegExp(r'^---[\s\S]*?---'), '')
            .trim()
            .split('\n')
            .first;
        lines.add(
          '- $name:${desc?.isNotEmpty == true ? desc : firstText}'
          '(详情读取 ${f.path})',
        );
      }
      return lines.isEmpty
          ? null
          : '${lines.join('\n')}\n需要某项技能的详细步骤时,用 Read 读取对应 SKILL.md。';
    } catch (_) {
      return null;
    }
  }

  /// AI 自动拟标题:首轮结束后用一个轻量请求生成短标题。
  Future<void> _autoTitle() async {
    if (!ref.read(autoTitleEnabledProvider)) return;
    final config = ref.read(activeConfigProvider);
    if (config == null) return;
    try {
      final firstUser = state.messages
          .firstWhere((m) => m.role == ChatRole.user)
          .content;
      final req = LlmRequest(
        messages: [
          ChatMessage(
            role: ChatRole.user,
            content:
                '请为下面这条用户消息生成一个不超过 16 个字的中文会话标题。'
                '只输出标题本身,不要引号、解释或标点。\n\n$firstUser',
          ),
        ],
        model: config.model,
        maxTokens: 64,
        temperature: 0.2,
      );
      final buf = StringBuffer();
      await for (final ev in LlmGateway(config: config).stream(req)) {
        if (ev is TextDelta) buf.write(ev.text);
        if (ev is LlmError) return;
      }
      final title = buf.toString().trim().replaceAll(RegExp(r'["“”\n]'), '');
      if (title.isEmpty || title.length > 32) return;
      state = state.copyWith(sessionTitle: title);
      _saveSession();
      ref.read(sessionsListProvider.notifier).reload();
    } catch (_) {}
  }

  String _titleFrom(String text) {
    final t = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.length <= 24 ? t : '${t.substring(0, 24)}…';
  }

  Future<void> _saveSession() async {
    try {
      final store = await ref.read(sessionStoreFutureProvider.future);
      await store.saveSession(
        state.sessionId ?? _newSessionId(),
        state.messages,
        title: state.sessionTitle,
      );
    } catch (_) {}
  }

  /// 当前任务清单(对话区清单卡显示)。
  Future<List<TodoItem>> loadTodos() async {
    try {
      final services = await _buildServices();
      return services.todos.items;
    } catch (_) {
      return const [];
    }
  }
}

final chatControllerProvider = NotifierProvider<ChatController, ChatState>(
  ChatController.new,
);
