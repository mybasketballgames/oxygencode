/// 权限系统:四种模式 + allow/deny 规则 + 会话级授权记忆。
///
/// 对齐 Claude Code 的权限体验:default 逐次确认、acceptEdits 自动同意
/// 编辑、plan 只读、bypassPermissions 跳过确认(入口有醒目风险提示)。
library;

/// 权限模式。
enum PermissionMode {
  defaultMode,
  acceptEdits,
  plan,
  bypassPermissions;

  String get label => switch (this) {
        defaultMode => '默认确认',
        acceptEdits => '自动接受编辑',
        plan => '计划模式',
        bypassPermissions => '跳过确认(高风险)',
      };
}

/// 一条权限规则:Bash 命令前缀模式 / 工具名。
class PermissionRule {
  const PermissionRule({
    required this.tool,
    required this.pattern,
    required this.allow,
  });

  /// 规则适用于哪个工具,如 Bash。
  final String tool;

  /// 前缀/glob 模式,如 "git *"。
  final String pattern;

  /// true=allow,false=deny。
  final bool allow;

  bool matches(String value) {
    final pat = pattern.trim();
    if (pat.isEmpty || pat == '*') return true;
    if (pat.endsWith('*')) {
      // "git status*" → 前缀匹配。
      return value.startsWith(pat.substring(0, pat.length - 1));
    }
    // 精确匹配或前缀+空格(视为同前缀命令)。
    return value == pat || value.startsWith('$pat ');
  }
}

/// 待用户裁决的请求。
class PermissionRequest {
  PermissionRequest({
    required this.tool,
    required this.summary,
    required this.key,
  });

  /// 工具名。
  final String tool;

  /// 面向用户的摘要(如命令行 / 目标文件)。
  final String summary;

  /// 会话级"不再询问"的记忆键。
  final String key;
}

/// 裁决结果。
class PermissionDecision {
  const PermissionDecision({required this.allowed, this.remember = false});
  final bool allowed;
  final bool remember;
}

/// 提问回调(UI 提供):弹审批卡。
typedef PermissionAsker = Future<PermissionDecision> Function(
    PermissionRequest request);

/// 权限管理器。
class PermissionManager {
  PermissionManager({
    this.mode = PermissionMode.defaultMode,
    List<PermissionRule>? rules,
  }) : _rules = rules ?? defaultRules();

  PermissionMode mode;
  final List<PermissionRule> _rules;
  final Set<String> _sessionGrants = {};

  /// 默认规则(常见安全只读命令预授权)。
  static List<PermissionRule> defaultRules() => [
        const PermissionRule(
            tool: 'Bash', pattern: 'git status*', allow: true),
        const PermissionRule(tool: 'Bash', pattern: 'git diff*', allow: true),
        const PermissionRule(tool: 'Bash', pattern: 'git log*', allow: true),
        const PermissionRule(tool: 'Bash', pattern: 'ls *', allow: true),
        const PermissionRule(tool: 'Bash', pattern: 'cat *', allow: true),
        const PermissionRule(tool: 'Bash', pattern: 'pwd*', allow: true),
      ];

  /// 会话级授权(允许一次/总是)。
  void grantSession(String key) => _sessionGrants.add(key);

  /// 是否需要询问。返回:allowed(直接放行) / denied(直接拒绝) / null(需询问)。
  PermissionDecision? preCheck(PermissionRequest request) {
    if (mode == PermissionMode.bypassPermissions) {
      return const PermissionDecision(allowed: true);
    }
    if (_sessionGrants.contains(request.key)) {
      return const PermissionDecision(allowed: true);
    }
    if (request.tool == 'Bash') {
      for (final rule in _rules) {
        if (rule.tool == 'Bash' && rule.matches(request.summary)) {
          return PermissionDecision(allowed: rule.allow);
        }
      }
    }
    return null;
  }

  /// 只读工具(Read/Glob/Grep/Task*/Web*/Bash 只读白名单)默认放行。
  static const _readOnlyTools = {
    'Read', 'Glob', 'Grep', 'WebFetch', 'WebSearch',
    'TaskCreate', 'TaskUpdate', 'TaskList', 'TaskGet',
  };

  /// 完整检查流程:先 preCheck,否则询问。
  Future<PermissionDecision> check({
    required String toolName,
    required bool toolReadOnly,
    required String summary,
    required PermissionAsker asker,
  }) async {
    final request = PermissionRequest(
      tool: toolName,
      summary: summary,
      key: '$toolName:$summary',
    );

    // 计划模式:只放行只读工具,其余一律拒绝。
    if (mode == PermissionMode.plan) {
      if (toolReadOnly || _readOnlyTools.contains(toolName)) {
        return const PermissionDecision(allowed: true);
      }
      return const PermissionDecision(allowed: false);
    }

    if (_readOnlyTools.contains(toolName)) {
      return const PermissionDecision(allowed: true);
    }

    final quick = preCheck(request);
    if (quick != null) return quick;

    if (mode == PermissionMode.acceptEdits &&
        (toolName == 'Write' || toolName == 'Edit')) {
      return const PermissionDecision(allowed: true);
    }

    final decision = await asker(request);
    if (decision.allowed && decision.remember) {
      grantSession(request.key);
    }
    return decision;
  }
}
