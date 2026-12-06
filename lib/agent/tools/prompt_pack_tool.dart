/// PromptPack 工具:按需加载提示词包文件全文。
///
/// 系统提示中只保留「文件名 + 一句话描述」索引;模型判断当前任务
/// 需要某条提示词的详细规则时,调用本工具获取全文。
library;

import '../prompt_pack.dart';
import 'tool.dart';

class PromptPackTool extends Tool {
  PromptPackTool();

  @override
  String get name => 'PromptPack';

  @override
  String get description =>
      '按需加载用户提示词包中的完整提示词文件。系统提示只注入了索引'
      '(文件名+描述),当任务与某条索引提示词的规则相关、需要其详细'
      '指令时调用本工具获取全文。传入的 name 必须与索引中完全一致。';

  @override
  Map<String, dynamic> get parameters => Schemas.object(
        properties: {
          'name': Schemas.string(
              '提示词文件名(与索引一致),如 system-prompt-xxx.md'),
        },
        requiredList: ['name'],
      );

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> args,
    AgentServices services,
  ) async {
    final name = (args['name'] as String? ?? '').trim();
    if (name.isEmpty) return ToolResult.error('name 不能为空。');
    final content = await PromptPackService.instance.readFile(name);
    if (content == null) {
      return ToolResult.error(
          '未找到提示词文件 [$name]。请确认名称与索引完全一致;'
          '该文件需已在 设置-提示词包 中导入并勾选。');
    }
    return ToolResult('提示词包 [$name] 全文:\n\n$content');
  }
}
