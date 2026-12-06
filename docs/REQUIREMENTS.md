# OxygenCode 需求文档(v0.1 · 待评审)

| 项 | 内容 |
|---|---|
| 产品名称 | oxygencode(OxygenCode) |
| 目标平台 | Android(arm64-v8a 优先) |
| 技术栈 | Flutter 3.44 / Dart 3.12 + Rust(flutter_rust_bridge) |
| 文档状态 | **v1.0 · M0~M7 全部完成(2026-12-05)** |
| 编写日期 | 2026-12-05 |

---

## 1. 项目概述

**一句话定位**:跑在安卓手机上的 AI 编程智能体客户端 —— 一个"手机版 Claude Code",内置 Ubuntu 开发环境,UI 采用 DeepSeek 式的克制、单蓝、留白风格。

**目标用户**:需要在手机上随时进行代码编写、项目维护、自动化任务的开发者。

**核心价值**:

1. **完整 Agent 能力**:不是聊天壳,而是和 Claude Code 相同工作逻辑的智能体 —— 自主读写文件、执行命令、迭代测试直到任务完成。
2. **本地 Linux 环境**:手机内直接运行 Ubuntu(proot 方案,免 root),Node.js / Python / Rust 等运行时按需安装。
3. **多供应商自由接入**:内置国内外主流供应商模板,支持 Anthropic / OpenAI 兼容 / Gemini 三协议,API Key 本地存储。
4. **可扩展**:插件系统通过 GitHub 搜索 `oxy-` 前缀仓库安装,插件可换肤、加工具、加命令。

---

## 2. 总体架构

```
┌────────────────────────────────────────────────────────┐
│  UI 层(Flutter)                                        │
│  会话界面 / 会话抽屉 / 终端页 / 设置 / 插件市场           │
├────────────────────────────────────────────────────────┤
│  Agent 内核层(Dart,纯逻辑可测试)                       │
│  Agent Loop · 权限系统 · 子智能体 · 上下文管理           │
│  内置工具 · 动态工具 · 斜杠命令 · Skills · Hooks         │
├───────────────────────────┬────────────────────────────┤
│  LLM 网关层               │  Rust 核心层(FRB v2)      │
│  Anthropic 协议           │  内容 grep · glob · diff    │
│  OpenAI 兼容协议          │  token 估算 · 大文件 IO     │
│  Gemini 协议 · 流式 SSE   │  (性能敏感模块)            │
├───────────────────────────┴────────────────────────────┤
│  Linux 运行环境层(免 root)                             │
│  Termux 风格 bootstrap(bash/apt)→ proot → Ubuntu 24.04 │
│  PTY(flutter_pty)· 运行时管理器(Node/Python/Rust…)   │
├────────────────────────────────────────────────────────┤
│  存储层                                                 │
│  会话记录(SQLite)· 密钥(secure_storage)· 工作区文件   │
└────────────────────────────────────────────────────────┘
```

**数据流**:用户消息 → Agent 内核组装系统提示词与上下文 → LLM 网关流式请求 → 模型返回文本/思考/工具调用 → 权限检查 → 工具在 Ubuntu 环境或本地执行 → 结果回填 → 循环直至最终回复 → UI 渲染(思考面板、工具折叠行、Markdown)。

---

## 3. 技术选型

| 领域 | 选型 | 说明 |
|---|---|---|
| UI 框架 | Flutter 3.44 (Dart 3.12) | 已初始化 |
| 状态管理 | flutter_riverpod | 已引入 |
| 网络/流式 | dio + SSE 手工解析 | 流式增量渲染 |
| 会话存储 | drift(SQLite)+ JSONL 导出 | M2 引入 |
| 密钥存储 | flutter_secure_storage | Android Keystore 加密 |
| 终端 | flutter_pty + xterm.dart | 真实 PTY,M3 引入 |
| Linux 环境 | bootstrap + proot + proot-distro | 免 root,M3 引入 |
| Rust 桥接 | flutter_rust_bridge v2 | M5 引入 |
| Markdown | gpt_markdown 或 flutter_markdown_plus | M1 引入 |
| 代码高亮 | re_highlight / 自选 | M1 引入 |

> 策略:M2 的 grep/glob/diff 先用 Dart 实现,Rust 版本(M5)就绪后无缝替换,保证功能先行。

---

## 4. 合规与实现边界(重要,请阅读)

1. **Claude Code 对齐方式**:oxygencode **不逆向、不破解、不复制** Claude Code CLI 的专有代码与内置提示词。实现路径:依据 Anthropic 官方公开文档、可观察的产品行为,以及开源生态(公开的开源 agent 框架)研究,**自研原创系统提示词**,实现**同等的工作逻辑** —— Agent Loop、工具协议、权限模式、子智能体、上下文压缩、计划模式等。功能对齐 ≠ 代码复制。
2. **DeepSeek 风格**:借鉴其设计语言(近单色画布、单一品牌蓝、思考折叠面板、模式胶囊),不使用 DeepSeek 商标/Logo/素材;品牌标记为自绘。
3. **开源组件许可**:Linux 环境复用 Termux/proot 等开源成果,将遵守相应开源许可(GPLv3 等),在关于页提供许可声明。
4. **Android 平台约束**:所有工具执行发生在应用沙箱与 proot 用户态环境内;不申请短信/通讯录等敏感系统权限;不请求 root。

---

## 5. 功能需求

### FR-1 应用外壳与会话管理
- 抽屉式会话列表(推挤式,DeepSeek 同款交互):搜索、按时间分组(今天/昨天/更早)、置顶、删除、多选批量操作。
- 会话自动保存与恢复;支持多会话并行运行(后台会话显示"运行中"状态)。
- 首启引导页:选择供应商模板 → 填 Key → 连通性测试 → 进入主界面。

### FR-2 聊天界面(DeepSeek 风格,详见第 6 节设计规范)
- 单栏对话;用户气泡右对齐淡蓝底;助手消息无气泡直排。
- **思考面板**:模型思考内容以"已深度思考(N 秒)"折叠条呈现,点击展开灰字思考轨迹。
- **工具调用折叠行**:如"读取了 3 个文件,执行了 1 条命令",点开展示每个工具的参数与输出明细。
- Markdown 全量渲染:标题/列表/表格/引用/公式;代码块带语言标签 + 复制按钮 + 语法高亮。
- 消息操作条:复制 / 重新生成 / 删除。
- 模式胶囊(输入框上方):**深度思考** / **联网搜索** / **计划模式**。
- 输入条:多行自适应(最多 6 行)、`@` 文件引用、图片发送、停止/发送三态键。
- 合规角标:AI 生成内容提示("回答由 AI 生成,仅供参考")。
- 深浅色主题 + 跟随系统。

### FR-3 LLM 网关层
- **三协议适配器**:Anthropic Messages(原生工具调用)、OpenAI Chat Completions 兼容(含国内几乎所有厂商)、Google Gemini;各家 function-calling 格式统一映射为内部 `ToolCall` 结构。
- SSE 流式解析:文本增量、思考增量、工具调用参数增量拼装。
- 容错:超时、限流、断流重连、错误码转中文提示(如"额度不足/模型限流")。
- 多配置管理:每个供应商可建多份配置;全局默认模型 + 摘要用小模型(compact 用)。

### FR-4 供应商模板库(已内置 28 个模板,见 `lib/llm/provider_catalog.dart`)
- 国际:Anthropic、OpenAI、Google Gemini、xAI、Mistral、Groq、OpenRouter、Azure OpenAI、AWS Bedrock、Together、Fireworks、Cerebras、Perplexity、Ollama(本机)、LM Studio(本机)。
- 国内:DeepSeek、通义千问、智谱 GLM、Kimi、豆包(火山方舟)、MiniMax、百度千帆、腾讯混元、硅基流动、阶跃星辰、讯飞星火、零一万物。
- 自定义 OpenAI 兼容端点;一键连通性测试;模型列表拉取。

### FR-5 Agent 内核(与 Claude Code 相同工作逻辑,原创提示词实现)
- **Agent Loop**:单轮 = 模型响应(文本/思考/工具调用)→ 权限检查 → 执行工具 → 结果回填 → 迭代直至最终回复;支持中断。
- **系统提示词组装**:身份定义 + 工具说明 + 环境信息 + 工作区记忆(OXYGEN.md)+ 动态注入(system-reminder)。
- **上下文管理**:token 估算、接近窗口上限时**自动 compact**(历史摘要压缩);手动 `/compact`、`/clear`。
- **计划模式(Plan Mode)**:只读探索 → 产出计划 → 用户批准 → 转入执行;拒绝写入类操作。
- **Todo/任务系统**:TaskCreate / TaskUpdate / TaskList 状态机(pending → in_progress → completed),输入条上方显示任务进度条。
- **斜杠命令**:`/help` `/clear` `/compact` `/model` `/agents` `/plugins` `/env` `/mcp` 等;自定义命令(.oxygencode/commands/*.md,支持 frontmatter)。
- **Skills**:技能包(SKILL.md + 脚本)按需加载。
- **Hooks**:PreToolUse / PostToolUse / Stop 等拦截点(内置规则 + 可执行脚本)。

### FR-6 内置工具集(对齐 Claude Code 工具面)
| 工具 | 说明 |
|---|---|
| Read | 读文件(带行号、分页、图片支持) |
| Write | 写文件(覆盖前自动备份快照) |
| Edit | old_string/new_string 精确替换,拒绝歧义匹配 |
| Bash | 在 Ubuntu 环境的持久 PTY 会话中执行;超时控制、后台运行、输出截断 |
| Glob | 文件模式匹配(Rust 后端) |
| Grep | 内容正则搜索(Rust 后端,ripgrep 风格) |
| Task | 子智能体调度(见 FR-7) |
| WebFetch | 抓取网页转 Markdown(含重定向处理) |
| WebSearch | 联网搜索(通过供应商支持的搜索能力或搜索 API) |
| TaskCreate/TaskUpdate/TaskList/TaskGet | 任务清单管理 |
| KillShell / BashOutput | 后台任务管理 |
| AskUserQuestion | 向用户提问(移动端原生问答卡) |
| NotebookEdit | Jupyter 单元格编辑(P3) |

**动态工具(AI 自己写工具)**:三种形态,均需用户批准后注册到 `.oxygencode/tools/`:
1. **提示词工具**(纯指令,零风险);
2. **脚本工具**(bash/python/node 脚本,在 Ubuntu 环境内执行,声明参数 schema);
3. **原生工具**(插件/Rust 扩展,P3)。

### FR-7 子智能体系统
- 内置:**general-purpose**(多步任务)、**Explore**(只读快速探索)、**Plan**(方案规划);支持自定义。
- 自定义定义:`.oxygencode/agents/*.md`(name / description / tools 白名单 / model / 正文系统提示)。
- 主代理经 Task 工具派发,子代理**独立上下文**运行,仅回传结果摘要,保护主上下文不被污染。
- 并行调度上限 2~3 个;UI 显示子智能体运行卡片。

### FR-8 权限与安全系统
- 四种权限模式:**default**(敏感操作逐次确认)/ **acceptEdits**(自动同意文件编辑)/ **plan**(只读规划)/ **bypassPermissions**(跳过确认,入口有醒目风险警示)。
- allow / ask / deny 规则,支持模式匹配(如 `Bash(git *)` 预授权);移动端以**审批卡**形式逐项确认,一次可勾选"本会话不再询问"。
- 所有 API Key 经 flutter_secure_storage 加密存储;日志脱敏。
- 默认拒绝清单:删除工作区外文件、`rm -rf` 类命令、访问短信/通讯录等系统权限永不申请。

### FR-9 Linux 运行环境(Ubuntu 虚拟机)
- **方案说明**:Android 无法在普通应用中运行 KVM 级真虚拟机;采用业界成熟方案 —— 应用私有目录内的 **Termux 风格 bootstrap**(bash/apt/coreutils)+ **proot**(用户态路径翻译)+ **proot-distro** 安装 **Ubuntu 24.04 rootfs**。免 root,`apt` 直接可用,类 DeepSeek 客户端中 Code FA 等项目已验证此路径可行。
- **终端页**:xterm.dart 全屏终端,支持多会话、复制粘贴、字体缩放。
- **工具接入**:Read/Write/Edit/Bash/Glob/Grep 的执行域即 Ubuntu 环境;工作区目录映射为 `~/workspace`。
- **运行时管理器(可选配置)**:Node.js LTS、Python 3 + pip、Rust(rustup + cargo)、Go、JDK 17 —— 按需下载安装,展示体积提示,进度可见,支持国内镜像源(清华 TUNA 等)与代理配置。
- **下载源可自定义**:Linux 环境页可填写 proot / Ubuntu rootfs 直链(留空恢复默认内置镜像);自定义源优先尝试,失败自动回退。安装时校验 ELF / gzip magic 与 `/bin/bash` 完整性,并正确还原 usrmerge 符号链接(`/bin → usr/bin`)。支持重新安装以修复旧版损坏的 rootfs。
- 生命周期:前台服务 + Wake-lock 保持运行;通知栏显示运行状态;低内存自动回收策略。

### FR-10 Rust 桥接层(flutter_rust_bridge v2)
- 首批能力:多线程内容 grep、glob 匹配、行级 diff(LCS)、token 估算、大文件分块读写、哈希摘要。
- M2 先以 Dart 实现同签名接口,M5 替换为 Rust 后端(UI 与工具层无感)。

### FR-11 插件系统(oxy- 生态)
- **发现**:GitHub Search API 搜索 `oxy-` 前缀仓库(支持 topic 过滤),应用内插件市场页可搜索/查看 README/查看版本。
- **安装**:解析仓库 `manifest.json`(id、版本、兼容 App 版本、扩展点声明、权限声明)→ 下载 Release 包 → 校验 → 安装至 `plugins/` 目录;支持卸载与版本回退。
- **扩展点(v1)**:
  1. 主题/皮肤(色彩 token 覆盖,深浅两套);
  2. UI 模块(声明式:首页问候语、输入条快捷胶囊、面板卡片);
  3. 工具包(脚本工具集合);
  4. 斜杠命令包;
  5. 子智能体预设;
  6. 供应商模板;
  7. 系统提示词附加段。
- **安全**:权限逐项声明 + 用户逐项批准;插件默认无法读取 API Key;插件能力在沙箱内执行;恶意行为(越权访问)检测提示。

### FR-12 设置中心
- 供应商与模型管理(模板一键创建、编辑、测试、删除)。
- 外观:主题模式、字号缩放、代码字体。
- 环境:Ubuntu 环境管理(安装/重置/备份)、运行时管理、镜像源与代理。
- 权限:默认权限模式、规则编辑。
- 数据:会话导出(JSONL/Markdown)、导入、全量备份。
- 关于:开源许可声明、版本信息。

---

## 6. UI/UX 设计规范(DeepSeek 风格基准)

### 6.1 色彩 Token(已实现于 `lib/design/tokens.dart`,评审确认版)
| Token | 浅色 | 深色 | 用途 |
|---|---|---|---|
| canvas | `#FFFFFF` | `#0E0E10` | 页面画布 |
| surface1 | `#F5F6F8` | `#1A1B1E` | 输入条/卡片 |
| surface2/3 | `#ECEEF2` | `#232428`/`#2C2D31` | 浮层/代码块 |
| reasoningBg | `#F7F8FA` | `#16171A` | 思考面板(凹陷层次) |
| divider | `#E4E6EB` | `#2E2F33` | 发丝级分割线 |
| textPrimary | `#0F1115` | `#ECECEC` | 主文本 |
| textSecondary / Tertiary | `#61666B` / `#81858C` | `#9A9BA0` / `#8A8B90` | 次级文字 |
| brand | `#4D6BFE`(按下 `#3B57E0`) | 同 | 核心品牌标识、用户气泡、发送键、激活胶囊 |
| brandChat | `#3964FE` | 同 | 聊天界面主交互(按钮/链接/输入) |
| brandAccent | `#4176E6` | 同 | 链接、信息按钮、焦点环、侧边栏选中 |
| brandPlatform | `#3B82F6` | 同 | 平台/文档辅助 |
| userBubble | `#EDF3FE` | `#1E2240` | 用户消息气泡底色 |
| 语义色 | 成功 `#22C55E` · 警告 `#F97316` · 错误 `#EF4444` | 同 | 状态反馈 |

### 6.2 版式与组件
- 单栏对话;用户气泡右对齐、淡蓝底、圆角 16、最大宽约 86% 内容区;助手消息无气泡直排。
- 思考面板:比画布更暗一档的底色 + 左侧 2pt 品牌蓝竖条,标题"已深度思考(N 秒)",灰字呈现思考轨迹。
- 工具折叠行:摘要式一行(动词化描述),展开后参数/输出用等宽字体。
- 代码块:banner(语言名 + 复制)1px 分隔线 + 代码区,圆角 8。
- 输入条:圆角 26 胶囊容器,上方模式胶囊行(深度思考/联网/计划),选中态淡蓝底 + 蓝字。
- 留白克制、无阴影或极浅阴影、150~250ms 克制动效。

### 6.3 字体
- 正文:系统默认(优先 Inter);代码:monospace。
- Markdown 阶梯:H1 24 / H2 22 / H3 20 / 正文 16 / 表格 15 / 代码块 13。

---

## 7. 非功能需求

| 类别 | 指标 |
|---|---|
| 性能 | 冷启动 ≤ 2s;流式渲染不卡顿(60fps);1 万文件 grep ≤ 1s(Rust 后端) |
| 稳定性 | 崩溃自动恢复会话;会话实时落盘 |
| 安全 | Key 加密存储不落明文;默认 HTTPS;工具执行在沙箱内 |
| 兼容 | Android 8.0(API 26)起步(待确认 D7);arm64-v8a 优先 |
| 包体 | 基础 APK ≤ 40MB;Ubuntu rootfs 约 60~80MB(分发方式见 D3);运行时按需下载 |
| 电量内存 | proot 空闲时不占用;前台服务 + 通知栏提示;低内存设备友好降级 |

---

## 8. 里程碑计划

| 里程碑 | 内容 | 交付验收 |
|---|---|---|
| **M0 项目骨架**(✅ 已完成) | Flutter 工程、设计 Token 与深浅主题、目录结构、供应商模板目录 | 工程可编译、冒烟测试通过 |
| **M1 LLM 网关 + 聊天 MVP**(✅ 已完成) | 三协议适配、SSE 流式、供应商设置页、消息流 UI、Markdown/代码块 | 可与任意 OpenAI 兼容/Anthropic 端点流式对话 |
| **M2 Agent 内核**(✅ 已完成) | Agent Loop、文件工具(Dart 版)、权限系统与审批卡、会话持久化、OXYGEN.md、compact | 端到端完成"读代码 → 改文件"任务 |
| **M3 Linux 环境**(✅ 已完成) | 静态 proot + Ubuntu rootfs(ubuntu-base tar.gz)安装、PTY 终端页、Bash 工具接入 | 应用内执行 apt/git/python 命令 |
| **M4 智能体进阶**(✅ 已完成) | 子智能体(Task 工具 + agents/*.md)、计划批准流、斜杠命令、Skills、Hooks、MCP(远程 HTTP) | 子任务派发;计划-批准-执行流程可用 |
| **M5 Rust 与运行时**(✅ 已完成)* | 运行时管理器(Node/Python/Rust/Go/JDK);Rust 工程就绪并通过 cargo check | Ubuntu 内可装语言环境 |
| **M6 插件系统**(✅ 已完成) | GitHub oxy-* 市场、manifest 解析、主题/UI/工具扩展点 | 从市场安装插件并生效换肤/加工具 |
| **M7 打磨发布**(✅ 已完成) | 主题持久化、导出、关于与许可、签名 release APK 构建 | 可日常使用的 release APK |

> *M5 备注:FRB 完整接线需要 Android NDK 环境 + flutter_rust_bridge_codegen 安装;当前 Rust 核心层工程已就绪(cargo check 通过),工具层使用同签名 Dart 实现,后续接入 Rust 后端时 UI 与工具层无感替换。

---

## 9. 风险与对策

| 风险 | 对策 |
|---|---|
| Android 沙箱限制命令执行 | 采用 proot 成熟方案(参考 Code FA / Termux 生态);工具域内自洽 |
| 各家 function-calling 格式差异大 | 网关层统一 ToolCall 抽象;按供应商做适配单测 |
| Claude Code 行为复刻偏差 | 以公开文档与黑盒行为为准;原创提示词 + 持续对齐 |
| APK 体积过大 | rootfs 与运行时全部按需下载,支持镜像源 |
| 低端机内存不足 | 子代理并行数自适应;Ubuntu 空闲回收;proot 按需启动 |
| 开源许可合规 | 关于页集中声明;GPL 组件合规使用 |
| 国内网络下载困难 | 镜像源可配置 + 代理支持 + 断点续传 |

---

## 10. 决策记录(D1~D8,2026-12-05 评审确认)

| 编号 | 决策点 | 结论 |
|---|---|---|
| D1 | 需求范围与里程碑顺序 | ✅ 已确认,按本文档执行,当前进行 M1 |
| D2 | Ubuntu 环境采用 proot 方案(免 root、用户态) | ✅ 已确认 |
| D3 | Ubuntu rootfs 分发方式 | ✅ 已确认:**首启下载** + 国内镜像源 |
| D4 | CPU 架构:仅 arm64-v8a | ✅ 已确认 |
| D5 | 品牌色体系 | ✅ 已确认:主色 `#4D6BFE`,辅以 `#3964FE`(聊天)/`#4176E6`(强调)/`#3B82F6`(平台),语义色 `#22C55E`/`#F97316`/`#EF4444`,详见 6.1 |
| D6 | Claude Code 对齐方式 | ✅ 已确认:公开文档/行为研究 + **原创提示词**等价实现,不破解专有软件 |
| D7 | 最低支持 Android 版本:API 26(Android 8.0) | ✅ 已确认 |
| D8 | 应用 ID:`com.oxygencode.app` | 沿用 flutter create 生成值 `com.oxygencode.oxygencode`(不影响功能,发布前可改) |

---

## 附录 A:计划目录结构

```
oxygencode/
├── android/               # Android 工程(minSdk/targetSdk 按 D7/D4 调整)
├── rust/                  # Rust 核心层(FRB,M5)
│   ├── Cargo.toml
│   └── src/lib.rs
├── lib/
│   ├── main.dart          # 入口
│   ├── app.dart           # 应用根
│   ├── design/            # 设计 Token 与主题(已就绪)
│   ├── ui/home/           # 页面占位(已就绪)
│   ├── agent/             # Agent 内核(M2/M4)
│   ├── llm/               # 网关层(M1);provider_catalog.dart 已就绪
│   ├── linux_env/         # Linux 环境层(M3)
│   └── features/          # 功能页面(chat/sessions/settings/terminal/plugins)
├── docs/
│   └── REQUIREMENTS.md    # 本文档
└── test/
```
