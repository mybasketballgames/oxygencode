/// Agent Loop:模型响应 → 权限检查 → 工具执行 → 结果回填 → 迭代。
///
/// 工作逻辑对齐 Claude Code 的执行-观察循环(自研实现):
/// 单轮 = 一次流式补全;若模型发出工具调用,则逐一权限检查、执行、
/// 把结果作为 tool 消息回填,再进入下一轮,直到模型给出最终回复,
/// 或达到轮次上限 / 发生错误。
library;

import 'dart:async';
import 'dart:convert';

import '../llm/protocol.dart';
import 'hooks.dart';
import 'permissions.dart';
import 'tool_registry.dart';
import 'tools/tool.dart';

/// Agent 过程事件(UI 渲染用)。
sealed class AgentEvent {
  const AgentEvent();
}

/// 正文增量。
class AgentTextDelta extends AgentEvent {
  const AgentTextDelta(this.text);
  final String text;
}

/// 思考增量。
class AgentThinkingDelta extends AgentEvent {
  const AgentThinkingDelta(this.text);
  final String text;
}

/// 工具调用开始(参数摘要)。
class AgentToolStarted extends AgentEvent {
  const AgentToolStarted({required this.tool, required this.summary});
  final String tool;
  final String summary;
}

/// 工具执行完成。
class AgentToolFinished extends AgentEvent {
  const AgentToolFinished({
    required this.tool,
    required this.ok,
    required this.outputPreview,
  });
  final String tool;
  final bool ok;
  final String outputPreview;
}

/// 工具被权限拒绝。
class AgentToolDenied extends AgentEvent {
  const AgentToolDenied({required this.tool});
  final String tool;
}

/// 正常结束(含最终文本与完整轨迹)。
class AgentCompleted extends AgentEvent {
  const AgentCompleted({required this.messages, required this.text});
  final List<ChatMessage> messages;
  final String text;
}

/// 异常终止。
class AgentFailed extends AgentEvent {
  const AgentFailed({required this.messages, required this.message});
  final List<ChatMessage> messages;
  final String message;
}

/// 过程块分隔(每轮思考/工具调用后新开一个展示块)。
class AgentBlockBreak extends AgentEvent {
  const AgentBlockBreak({required this.turn, required this.toolCount});
  final int turn;
  final int toolCount;
}

/// 请求流工厂(便于测试注入假网关)。
typedef StreamFn = Stream<LlmEvent> Function(LlmRequest request);

/// Agent Loop 执行器。
class AgentLoop {
  AgentLoop({
    required this.streamFn,
    required this.model,
    required this.registry,
    required this.services,
    required this.permissionManager,
    this.systemPrompt,
    this.maxTurns = 25,
    this.readOnlyOnly = false,
    this.maxTokens = 8192,
    this.thinkingBudget,
    this.hooks,
    this.enableImageInput = true,
  });

  final StreamFn streamFn;
  final String model;
  final ToolRegistry registry;
  final AgentServices services;
  final PermissionManager permissionManager;
  final String? systemPrompt;
  final int maxTurns;

  /// 计划模式:只暴露只读工具。
  final bool readOnlyOnly;
  final int maxTokens;
  final int? thinkingBudget;

  /// Hooks(PreToolUse/PostToolUse 规则)。
  final HookManager? hooks;

  /// 当前模型是否允许图片输入。
  final bool enableImageInput;

  /// 执行一轮完整任务。
  ///
  /// [history] 为已有会话消息(不含本次用户消息);[userText] 为本次输入。
  /// 返回结束后的事件流(包含增量与终态)。
  Stream<AgentEvent> run(
    List<ChatMessage> history,
    String userText, {
    List<ChatAttachment> attachments = const [],
  }) async* {
    final messages = [
      ...history,
      ChatMessage(
        role: ChatRole.user,
        content: userText,
        attachments: attachments.isEmpty ? null : attachments,
      ),
    ];
    final specs = registry.specs(readOnlyOnly: readOnlyOnly);
    final signatureCounts = <String, int>{};

    for (var turn = 1; turn <= maxTurns; turn++) {
      final request = LlmRequest(
        messages: messages,
        model: model,
        system: systemPrompt,
        maxTokens: maxTokens,
        thinkingBudget: thinkingBudget,
        tools: specs,
        enableImageInput: enableImageInput,
      );

      var assistant = ChatMessage(role: ChatRole.assistant);
      final callsByIndex = <int, _CallAccum>{};
      DateTime? thinkingStart;
      var pTok = 0;
      var cTok = 0;

      Stream<LlmEvent> events;
      try {
        events = streamFn(request);
      } catch (e) {
        yield AgentFailed(messages: messages, message: '请求失败:$e');
        return;
      }

      String? errorMessage;
      try {
        await for (final event in events) {
          switch (event) {
            case TextDelta(:final text):
              assistant.content += text;
              yield AgentTextDelta(text);
            case ThinkingDelta(:final text):
              if (thinkingStart == null) thinkingStart = DateTime.now();
              assistant.thinking = (assistant.thinking ?? '') + text;
              yield AgentThinkingDelta(text);
            case ToolCallStart(:final index, :final id, :final name):
              // 已有累积器时不覆盖(防同 index 重复 Start 丢参数)。
              final existing = callsByIndex[index];
              if (existing == null ||
                  (existing.id.isEmpty && existing.name.isEmpty)) {
                callsByIndex[index] = _CallAccum(id: id, name: name);
              }
            case ToolCallArgsDelta(:final index, :final argsDelta):
              final acc = callsByIndex[index];
              if (acc != null) acc.args.write(argsDelta);
            case LlmDone():
              pTok = event.promptTokens;
              cTok = event.completionTokens;
            case LlmError(:final message):
              errorMessage = message;
          }
        }
      } catch (e) {
        errorMessage = '流式连接中断:$e';
      }

      // 记录思考时长与 token 用量到助手消息。
      if (thinkingStart != null) {
        assistant = assistant.copyWith(
          thinkingDurationMs: DateTime.now().difference(thinkingStart).inMilliseconds,
          promptTokens: pTok,
          completionTokens: cTok,
        );
      } else {
        assistant = assistant.copyWith(
          promptTokens: pTok,
          completionTokens: cTok,
        );
      }

      if (errorMessage != null) {
        if (assistant.content.isNotEmpty) {
          messages.add(assistant);
        }
        yield AgentFailed(messages: messages, message: errorMessage);
        return;
      }

      final toolCalls = [
        for (final entry in callsByIndex.entries)
          ToolCallRequest(
            id: entry.value.id,
            name: entry.value.name,
            argumentsJson: entry.value.args.toString(),
          ),
      ];

      if (toolCalls.isEmpty) {
        // 无工具调用 → 最终回复。
        if (assistant.content.isNotEmpty) {
          messages.add(assistant);
        }
        yield AgentCompleted(messages: messages, text: assistant.content);
        return;
      }

      // 有工具调用 → 权限检查 + 执行 + 回填。
      assistant.toolCalls = toolCalls;
      messages.add(assistant);

      final results = <ToolResultPayload>[];
      for (final call in toolCalls) {
        final tool = registry.byName(call.name);
        final summary = _summarize(call);

        if (tool == null) {
          results.add(
            ToolResultPayload(
              toolCallId: call.id,
              toolName: call.name,
              content: '未找到工具:${call.name}',
              isError: true,
            ),
          );
          yield AgentToolFinished(
            tool: call.name,
            ok: false,
            outputPreview: '未找到工具',
          );
          continue;
        }

        if (readOnlyOnly && !tool.readOnly) {
          results.add(
            ToolResultPayload(
              toolCallId: call.id,
              toolName: call.name,
              content: '计划模式下只允许只读工具;请先产出计划等待用户批准。',
              isError: true,
            ),
          );
          yield AgentToolDenied(tool: call.name);
          continue;
        }

        // PreToolUse Hook 拦截。
        final verdict =
            hooks?.preToolCheck(call.name, summary) ??
            const HookVerdict(blocked: false);
        if (verdict.blocked) {
          results.add(
            ToolResultPayload(
              toolCallId: call.id,
              toolName: call.name,
              content: verdict.message,
              isError: true,
            ),
          );
          yield AgentToolDenied(tool: call.name);
          continue;
        }

        // 参数 JSON 校验:解析失败立即反馈,避免静默空参导致连锁报错。
        final callArgs = call.parsedArgs();
        final trimmedArgs = call.argumentsJson.trim();
        if (trimmedArgs.isNotEmpty &&
            trimmedArgs != '{}' &&
            trimmedArgs != 'null' &&
            callArgs.isEmpty) {
          results.add(
            ToolResultPayload(
              toolCallId: call.id,
              toolName: call.name,
              content:
                  '参数 JSON 解析失败,原始参数为:${_clip(trimmedArgs, 300)}。'
                  '请输出单个合法 JSON 对象,参数名以该工具声明的 Schema 为准。',
              isError: true,
            ),
          );
          yield AgentToolFinished(
            tool: call.name,
            ok: false,
            outputPreview: '参数 JSON 解析失败',
          );
          continue;
        }

        // 重复调用保护:同一工具+参数反复出现时注入纠正提示,3 次后强制中止,
        // 避免"参数错误 → 报错 → 原样重试"死循环导致任务卡死。
        final signature = '${call.name}:${call.argumentsJson}';
        final repeatCount = (signatureCounts[signature] ?? 0) + 1;
        signatureCounts[signature] = repeatCount;
        var repeatHint = '';
        if (repeatCount >= 3) {
          results.add(
            ToolResultPayload(
              toolCallId: call.id,
              toolName: call.name,
              content:
                  '同一工具与相同参数已连续重复调用 3 次,为避免死循环已中止本次任务。'
                  '请停止重试;向用户说明卡住的原因(如缺少权限、环境未安装、参数要求不明确),并请求指引。',
              isError: true,
            ),
          );
          messages.add(ChatMessage(role: ChatRole.tool, toolResults: results));
          yield AgentToolDenied(tool: call.name);
          yield AgentFailed(
            messages: messages,
            message:
                '检测到工具反复以相同参数调用(疑似死循环),已自动中止。'
                '常见原因:Linux 环境未安装、目标文件不存在、模型传参格式不符。可在对话中说明情况后重试。',
          );
          return;
        }
        if (repeatCount == 2) {
          repeatHint =
              '\n[提示] 这是第二次以完全相同的参数调用。请勿原样重试:检查参数名与取值是否正确、'
              '环境是否就绪,或改用其他工具/方法。';
        }

        final decision = await permissionManager.check(
          toolName: call.name,
          toolReadOnly: tool.readOnly,
          summary: summary,
          asker: _ask,
        );
        if (!decision.allowed) {
          results.add(
            ToolResultPayload(
              toolCallId: call.id,
              toolName: call.name,
              content: '用户拒绝了本次「${call.name}」操作。请调整方案或询问用户。',
              isError: true,
            ),
          );
          yield AgentToolDenied(tool: call.name);
          continue;
        }

        yield AgentToolStarted(tool: call.name, summary: summary);
        ToolResult result;
        try {
          result = await tool.execute(callArgs, services);
        } catch (e) {
          result = ToolResult.error('工具执行异常:$e');
        }
        if (result.isError) {
          // 失败结果统一附上纠正指引,引导模型修正而非原样重试。
          result = ToolResult(
            '${result.output}\n[提示] 本次调用失败。请勿原样重试:先核对参数名与取值'
            '(参数名必须与本工具 JSON Schema 完全一致),必要时先用只读工具确认现状。',
            isError: true,
          );
        }
        if (repeatHint.isNotEmpty) {
          result = ToolResult(
            '${result.output}$repeatHint',
            isError: result.isError,
          );
        }
        results.add(
          ToolResultPayload(
            toolCallId: call.id,
            toolName: call.name,
            content: result.output,
            isError: result.isError,
          ),
        );
        hooks?.postToolEvent(call.name, summary, !result.isError);
        yield AgentToolFinished(
          tool: call.name,
          ok: !result.isError,
          outputPreview: _clip(result.output, 200),
        );
      }

      messages.add(ChatMessage(role: ChatRole.tool, toolResults: results));

      // ViewImage 工具成功时,把 base64 图片转为多模态消息注入,
      // 让模型真正"看到"图片内容而非仅看到 base64 文本。
      for (final r in results) {
        if (r.isError || !r.content.contains('BASE64_BEGIN')) continue;
        final b64 = r.content
            .split('BASE64_BEGIN')
            .last
            .split('BASE64_END')
            .first
            .trim();
        if (b64.isEmpty) continue;
        try {
          final bytes = base64Decode(b64);
          // 从工具结果文本推断 MIME,再据此构造带正确扩展名的虚拟路径,
          // 否则 encodeAttachment 从空 path 推出空扩展名 → MIME 退化 → 图片被过滤。
          final mime = r.content.contains('image/png')
              ? 'image/png'
              : 'image/jpeg';
          final ext = mime == 'image/png' ? 'png' : 'jpg';
          messages.add(ChatMessage(
            role: ChatRole.user,
            content: '[图片内容已加载,请查看下方图片]',
            attachments: [
              ChatAttachment(
                path: 'preview.$ext',
                mime: mime,
                isImage: true,
                bytes: bytes,
              ),
            ],
          ));
        } catch (_) {}
      }

      // 本轮(一次思考 + 本轮所有工具调用)结束 → 新开展示块,避免无限堆叠。
      if (results.isNotEmpty) {
        yield AgentBlockBreak(turn: turn, toolCount: results.length);
      }
      // 硬上限:连续工具调用轮次过多时提前收尾,防止"一直调工具"。
      if (turn >= maxTurns - 1 && results.isNotEmpty) {
        yield AgentFailed(
          messages: messages,
          message:
              '本轮已连续执行 $turn 次工具调用,达到安全上限,已自动停止。'
              '请把任务拆小,或检查工具是否持续返回错误(如环境未安装)。',
        );
        return;
      }
      // 继续下一轮,让模型看到工具结果。
    }

    yield AgentFailed(
      messages: messages,
      message: '已达最大轮次($maxTurns)仍未完成任务,请缩小任务范围或继续对话。',
    );
  }

  PermissionAsker? _asker;

  set asker(PermissionAsker value) => _asker = value;

  Future<PermissionDecision> _ask(PermissionRequest request) async {
    final asker = _asker;
    if (asker == null) {
      return const PermissionDecision(allowed: false);
    }
    return asker(request);
  }

  static String _summarize(ToolCallRequest call) {
    final args = call.parsedArgs();
    return switch (call.name) {
      'Bash' => args['command']?.toString() ?? call.argumentsJson,
      'Read' ||
      'Write' ||
      'Edit' => args['file_path']?.toString() ?? call.argumentsJson,
      _ => _clip(call.argumentsJson, 120),
    };
  }

  static String _clip(String s, int n) =>
      s.length <= n ? s : '${s.substring(0, n)}…';
}

class _CallAccum {
  _CallAccum({required this.id, required this.name});
  final String id;
  final String name;
  final StringBuffer args = StringBuffer();
}
