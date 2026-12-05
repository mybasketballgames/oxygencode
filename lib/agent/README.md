# agent — Agent 内核层(Dart)

Claude Code 工作逻辑的等价实现(原创提示词),详见 `docs/REQUIREMENTS.md` FR-5 ~ FR-8:

- `engine/` — Agent Loop(模型响应 → 权限检查 → 工具执行 → 结果回填 → 迭代)
- `tools/` — 内置工具(Read/Write/Edit/Bash/Glob/Grep/Task/WebFetch…)+ 动态工具注册
- `subagents/` — 子智能体调度(general-purpose / Explore / Plan / 自定义)
- `context/` — 上下文管理(token 估算、自动 compact、OXYGEN.md 记忆)
- `permissions/` — 权限模式与 allow/ask/deny 规则
- `slash/` — 斜杠命令与 Skills
