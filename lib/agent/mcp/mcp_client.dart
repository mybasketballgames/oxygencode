/// 远程 MCP 客户端(Streamable HTTP / JSON-RPC)。
///
/// 配置位于工作区 .oxygencode/mcp.json:
/// ```json
/// {
///   "servers": [
///     {"name": "docs", "url": "https://example.com/mcp", "headers": {"Authorization": "Bearer xx"}}
///   ]
/// }
/// ```
/// 支持 initialize / tools/list / tools/call;stdio 型服务器需本地进程,
/// 后续里程碑结合 Linux 环境支持。
library;

import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';

import '../tool_registry.dart';
import '../tools/tool.dart';

/// MCP 服务器配置。
class McpServerConfig {
  const McpServerConfig({
    required this.name,
    required this.url,
    this.headers = const {},
  });

  final String name;
  final String url;
  final Map<String, String> headers;

  factory McpServerConfig.fromJson(Map<String, dynamic> json) =>
      McpServerConfig(
        name: json['name']?.toString() ?? '',
        url: json['url']?.toString() ?? '',
        headers: Map<String, String>.from(
            (json['headers'] as Map?)?.map((k, v) => MapEntry(k.toString(), v.toString())) ??
                const {}),
      );
}

/// 加载 MCP 配置;缺失返回空列表。
Future<List<McpServerConfig>> loadMcpServers(String workspaceRoot) async {
  try {
    final f = File([
      workspaceRoot,
      '.oxygencode',
      'mcp.json',
    ].join('/'));
    if (!f.existsSync()) return const [];
    final json = jsonDecode(f.readAsStringSync());
    if (json is! Map<String, dynamic>) return const [];
    final servers = json['servers'];
    if (servers is! List) return const [];
    return servers
        .whereType<Map>()
        .map((m) => McpServerConfig.fromJson(Map<String, dynamic>.from(m)))
        .where((s) => s.name.isNotEmpty && s.url.isNotEmpty)
        .toList();
  } catch (_) {
    return const [];
  }
}

/// MCP 客户端(JSON-RPC over HTTP POST)。
class McpClient {
  McpClient(this.config, {Dio? dio})
      : _dio = dio ?? Dio(BaseOptions(
          sendTimeout: const Duration(seconds: 20),
          receiveTimeout: const Duration(seconds: 60),
        ));

  final McpServerConfig config;
  final Dio _dio;
  int _nextId = 1;

  Future<dynamic> _rpc(String method, [Map<String, dynamic>? params]) async {
    final id = _nextId++;
    final resp = await _dio.post<String>(
      config.url,
      options: Options(headers: {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        ...config.headers,
      }),
      data: jsonEncode({
        'jsonrpc': '2.0',
        'id': id,
        'method': method,
        'params': ?params,
      }),
    );
    final body = jsonDecode(resp.data ?? '{}');
    if (body is Map<String, dynamic>) {
      if (body['error'] != null) {
        throw Exception('MCP 错误:${jsonEncode(body['error'])}');
      }
      return body['result'];
    }
    return null;
  }

  /// 初始化并列出工具。
  Future<List<McpToolInfo>> listTools() async {
    await _rpc('initialize', {
      'protocolVersion': '2024-11-05',
      'capabilities': {},
      'clientInfo': {'name': 'oxygencode', 'version': '1.2.2'},
    });
    // initialized 通知(无响应)。
    try {
      await _dio.post<String>(
        config.url,
        options: Options(headers: {
          'Content-Type': 'application/json',
          ...config.headers,
        }),
        data: jsonEncode({
          'jsonrpc': '2.0',
          'method': 'notifications/initialized',
        }),
      );
    } catch (_) {}
    final result = await _rpc('tools/list');
    final tools = (result is Map ? result['tools'] : null) as List?;
    if (tools == null) return const [];
    return [
      for (final t in tools.whereType<Map>())
        McpToolInfo(
          name: t['name']?.toString() ?? '',
          description: t['description']?.toString() ?? '',
          inputSchema: (t['inputSchema'] as Map?) == null
              ? <String, dynamic>{}
              : Map<String, dynamic>.from(t['inputSchema'] as Map),
        ),
    ];
  }

  /// 调用工具,返回文本结果。
  Future<String> callTool(String name, Map<String, dynamic> args) async {
    final result = await _rpc('tools/call', {'name': name, 'arguments': args});
    if (result is! Map) return jsonEncode(result);
    final content = result['content'];
    if (content is List) {
      return content
          .whereType<Map>()
          .map((c) => c['text']?.toString() ?? '')
          .where((s) => s.isNotEmpty)
          .join('\n');
    }
    return jsonEncode(result);
  }
}

/// MCP 工具描述。
class McpToolInfo {
  const McpToolInfo({
    required this.name,
    required this.description,
    required this.inputSchema,
  });
  final String name;
  final String description;
  final Map<String, dynamic> inputSchema;
}

/// MCP 工具包装(注册进 ToolRegistry)。
class McpTool extends Tool {
  McpTool({
    required this.serverName,
    required this.info,
    required this.client,
  });

  final String serverName;
  final McpToolInfo info;
  final McpClient client;

  @override
  String get name => 'mcp__${serverName}__${info.name}';

  @override
  String get description =>
      '[MCP:$serverName] ${info.description.isEmpty ? info.name : info.description}';

  @override
  Map<String, dynamic> get parameters =>
      info.inputSchema.isEmpty
          ? Schemas.object(properties: {})
          : info.inputSchema;

  @override
  bool get readOnly => false;

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> args,
    AgentServices services,
  ) async {
    try {
      final text = await client.callTool(info.name, args);
      return ToolResult(text.isEmpty ? '(空结果)' : text);
    } catch (e) {
      return ToolResult.error('MCP 调用失败:$e');
    }
  }
}

/// 把全部已配置 MCP 服务器的工具注册进注册表。返回注册数量。
Future<int> registerMcpTools(ToolRegistry registry, String workspaceRoot) async {
  final servers = await loadMcpServers(workspaceRoot);
  var count = 0;
  for (final server in servers) {
    try {
      final client = McpClient(server);
      final tools = await client.listTools();
      for (final info in tools) {
        final registered = registry.register(
          McpTool(serverName: server.name, info: info, client: client),
        );
        if (registered) count++;
      }
    } catch (_) {
      // 单个服务器失败不影响其他。
    }
  }
  return count;
}
