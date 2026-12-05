/// 工具基座:所有内置与动态工具的公共协议。
library;

import '../../llm/protocol.dart';

/// 工具执行结果。
class ToolResult {
  const ToolResult(this.output, {this.isError = false});

  final String output;
  final bool isError;

  factory ToolResult.error(String message) =>
      ToolResult(message, isError: true);
}

/// Shell 执行抽象:M3 的 Linux 环境提供实现;未就绪时由 UnavailableShell 兜底。
abstract class ShellRunner {
  /// 是否可用(Linux 环境已安装)。
  bool get available;

  /// 执行一条命令,返回合并输出。
  Future<ShellResult> run(
    String command, {
    Duration timeout = const Duration(seconds: 120),
    String? workdir,
  });
}

/// Shell 执行结果。
class ShellResult {
  const ShellResult({
    required this.output,
    required this.exitCode,
    required this.timedOut,
  });

  final String output;
  final int exitCode;
  final bool timedOut;
}

/// 未就绪 Shell:所有调用返回友好错误。
class UnavailableShell implements ShellRunner {
  @override
  bool get available => false;

  @override
  Future<ShellResult> run(
    String command, {
    Duration timeout = const Duration(seconds: 120),
    String? workdir,
  }) async {
    return ShellResult(
      output: 'Linux 环境尚未安装。请到「设置 → Linux 环境」完成安装后再使用命令执行。',
      exitCode: -1,
      timedOut: false,
    );
  }
}

/// Agent 服务容器:工具执行时可见的运行时依赖。
class AgentServices {
  AgentServices({
    required this.workspace,
    required this.shell,
    required this.todos,
    required this.web,
  });

  /// 工作区(路径沙箱)。
  final WorkspaceRef workspace;

  /// Shell 执行器。
  final ShellRunner shell;

  /// 任务清单存储。
  final TodoStore todos;

  /// 网络服务。
  final WebService web;
}

/// 工作区引用(agent 层的最小接口,避免直接依赖 IO 细节)。
abstract class WorkspaceRef {
  String? resolve(String input);
  String get rootPath;
  String display(String absolutePath);
}

/// 任务清单存储抽象。
abstract class TodoStore {
  List<TodoItem> get items;
  TodoItem add(String subject);
  TodoItem? update(String id, {String? subject, String? status});
  TodoItem? get(String id);
}

/// 任务条目。
class TodoItem {
  TodoItem({
    required this.id,
    required this.subject,
    this.status = 'pending',
  });

  final String id;
  String subject;

  /// pending / in_progress / completed
  String status;

  Map<String, dynamic> toJson() =>
      {'id': id, 'subject': subject, 'status': status};
}

/// 网络服务抽象。
abstract class WebService {
  /// 抓取网页并转为纯文本。
  Future<FetchResult> fetch(String url, {String? prompt});

  /// 搜索并返回结果摘要。
  Future<SearchResult> search(String query);
}

/// 抓取结果。
class FetchResult {
  const FetchResult({required this.text, required this.finalUrl});
  final String text;
  final String finalUrl;
}

/// 搜索结果。
class SearchResult {
  const SearchResult({required this.summary, required this.results});
  final String summary;
  final List<SearchHit> results;
}

/// 单条搜索命中。
class SearchHit {
  const SearchHit({required this.title, required this.url, this.snippet = ''});
  final String title;
  final String url;
  final String snippet;
}

/// 工具基类。
abstract class Tool {
  /// 工具名(与 Claude Code 工具面对齐的命名)。
  String get name;

  /// 面向模型的描述。
  String get description;

  /// JSON Schema 参数描述。
  Map<String, dynamic> get parameters;

  /// 是否只读(计划模式下唯一可用类别)。
  bool get readOnly => false;

  /// 执行工具。
  Future<ToolResult> execute(
    Map<String, dynamic> args,
    AgentServices services,
  );

  /// 转为下发模型用的规格。
  ToolSpec toSpec() =>
      ToolSpec(name: name, description: description, parameters: parameters);
}

/// 常用 JSON Schema 片段。
class Schemas {
  Schemas._();

  static Map<String, dynamic> string(String description) =>
      {'type': 'string', 'description': description};

  static Map<String, dynamic> integer(String description) =>
      {'type': 'integer', 'description': description};

  static Map<String, dynamic> boolean(String description) =>
      {'type': 'boolean', 'description': description};

  static Map<String, dynamic> object({
    required Map<String, dynamic> properties,
    List<String> requiredList = const [],
  }) =>
      {
        'type': 'object',
        'properties': properties,
        if (requiredList.isNotEmpty) 'required': requiredList,
      };
}
