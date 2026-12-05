/// Hooks:PreToolUse / PostToolUse 拦截规则。
///
/// 配置位于工作区 .oxygencode/settings.json:
/// ```json
/// {
///   "hooks": {
///     "preToolUse":  [{"matcher": "Bash", "action": "block", "message": "禁止 shell"}],
///     "postToolUse": [{"matcher": "Write", "action": "log"}]
///   }
/// }
/// ```
/// action: block(拦截并回填 message)/ allow(放行)/ log(记录)。
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// 单条 Hook 规则。
class HookRule {
  const HookRule({
    required this.matcher,
    required this.action,
    this.message = '',
  });

  final String matcher;

  /// block / allow / log
  final String action;
  final String message;

  bool matches(String tool) =>
      tool == matcher || matcher == '*' || tool.startsWith(matcher);
}

/// Hook 判定结果。
class HookVerdict {
  const HookVerdict({required this.blocked, this.message = ''});
  final bool blocked;
  final String message;
}

/// Hook 管理器。
class HookManager {
  HookManager({this.preToolUse = const [], this.postToolUse = const []});

  final List<HookRule> preToolUse;
  final List<HookRule> postToolUse;

  static HookManager empty = HookManager();

  /// 从工作区加载;文件缺失或格式错误返回空配置。
  static Future<HookManager> load(String workspaceRoot) async {
    try {
      final f = File(p.join(workspaceRoot, '.oxygencode', 'settings.json'));
      if (!f.existsSync()) return HookManager.empty;
      final json = jsonDecode(f.readAsStringSync());
      if (json is! Map<String, dynamic>) return HookManager.empty;
      final hooks = json['hooks'];
      if (hooks is! Map<String, dynamic>) return HookManager.empty;
      return HookManager(
        preToolUse: _parseRules(hooks['preToolUse']),
        postToolUse: _parseRules(hooks['postToolUse']),
      );
    } catch (_) {
      return HookManager.empty;
    }
  }

  static List<HookRule> _parseRules(dynamic raw) {
    if (raw is! List) return const [];
    return [
      for (final item in raw.whereType<Map>())
        HookRule(
          matcher: item['matcher']?.toString() ?? '*',
          action: item['action']?.toString() ?? 'log',
          message: item['message']?.toString() ?? '',
        ),
    ];
  }

  /// 工具执行前判定。
  HookVerdict preToolCheck(String tool, String summary) {
    for (final rule in preToolUse) {
      if (!rule.matches(tool)) continue;
      switch (rule.action) {
        case 'block':
          return HookVerdict(
              blocked: true,
              message:
                  rule.message.isEmpty ? '被 PreToolUse Hook 拦截' : rule.message);
        case 'allow':
          return const HookVerdict(blocked: false);
      }
    }
    return const HookVerdict(blocked: false);
  }

  /// 工具执行后处理(当前仅记录;扩展点供插件使用)。
  void postToolEvent(String tool, String summary, bool ok) {
    for (final rule in postToolUse) {
      if (rule.matches(tool) && rule.action == 'block' && !ok) {
        // 失败阻断类 hook 预留:后续可触发自动重试策略。
      }
    }
  }
}
