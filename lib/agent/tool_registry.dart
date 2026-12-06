/// 工具注册表:内置工具 + 动态/插件工具的统一登记。
library;

import '../llm/protocol.dart';
import 'tools/tool.dart';
import 'tools/file_tools.dart';
import 'tools/image_tool.dart';
import 'tools/search_tools.dart';
import 'tools/task_tools.dart';
import 'tools/web_tools.dart';
import 'tools/shell_tool.dart';
import 'tools/prompt_pack_tool.dart';

/// 工具注册表。
class ToolRegistry {
  ToolRegistry({List<Tool>? extraTools})
      : _tools = [
          // 与 Claude Code 工具面对齐的内置集合(自研实现)。
          ReadTool(),
          ViewImageTool(),
          WriteTool(),
          EditTool(),
          GlobTool(),
          GrepTool(),
          BashTool(),
          WebFetchTool(),
          WebSearchTool(),
          TaskCreateTool(),
          TaskUpdateTool(),
          TaskListTool(),
          TaskGetTool(),
          PromptPackTool(),
          ...?extraTools,
        ];

  /// 从给定工具集合构建(子智能体的白名单注册表)。
  ToolRegistry.fromTools(List<Tool> tools) : _tools = [...tools];

  final List<Tool> _tools;

  /// MCP 工具是否已注册(每会话一次)。
  bool mcpLoaded = false;

  /// 插件脚本工具是否已注册(每会话一次)。
  bool pluginToolsLoaded = false;

  /// 全部工具(只读视图)。
  List<Tool> get tools => List.unmodifiable(_tools);

  /// 按名查找。
  Tool? byName(String name) {
    for (final t in _tools) {
      if (t.name == name) return t;
    }
    return null;
  }

  /// 注册动态工具(重复名会被拒绝)。
  bool register(Tool tool) {
    if (byName(tool.name) != null) return false;
    _tools.add(tool);
    return true;
  }

  /// 移除动态工具。
  void unregister(String name) {
    _tools.removeWhere((t) => t.name == name);
  }

  /// 过滤出只读工具(计划模式)。
  List<Tool> readOnlyTools() => _tools.where((t) => t.readOnly).toList();

  /// 转为下发模型用的规格列表。
  List<ToolSpec> specs({bool readOnlyOnly = false}) =>
      (readOnlyOnly ? readOnlyTools() : _tools)
          .map((t) => t.toSpec())
          .toList();
}
