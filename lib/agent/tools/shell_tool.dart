/// Bash 工具:命令经由 ShellRunner(Linux 环境)执行。
library;

import 'tool.dart';

/// Shell 命令执行工具。
class BashTool extends Tool {
  BashTool({this.defaultTimeout = const Duration(seconds: 120)});

  final Duration defaultTimeout;

  @override
  String get name => 'Bash';

  @override
  String get description =>
      '在 Linux 环境中执行 shell 命令(bash),返回合并的标准输出/错误与退出码。适合 git、构建、测试、脚本运行等。命令有超时限制;长任务建议拆分。';

  @override
  Map<String, dynamic> get parameters => Schemas.object(
        properties: {
          'command': Schemas.string('要执行的命令'),
          'timeout': Schemas.integer('超时秒数(默认 120,最大 600)'),
        },
        requiredList: ['command'],
      );

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> args,
    AgentServices services,
  ) async {
    final command = (args['command'] as String? ?? '').trim();
    if (command.isEmpty) {
      return ToolResult.error(
          '缺少必填参数 "command"(要执行的命令字符串)。本次收到的参数键:${args.isEmpty ? "(空)" : args.keys.join(", ")}。');
    }
    final seconds = ((args['timeout'] as int?) ?? defaultTimeout.inSeconds)
        .clamp(1, 600);
    final result = await services.shell.run(
      command,
      timeout: Duration(seconds: seconds),
    );
    final header = result.timedOut
        ? '[超时中断]'
        : '[退出码 ${result.exitCode}]';
    var output = result.output;
    if (output.length > 30000) {
      output = '${output.substring(0, 30000)}\n…[输出截断]';
    }
    return ToolResult(
      '$header\n$output',
      isError: result.exitCode != 0 || result.timedOut,
    );
  }
}
