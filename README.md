# OxygenCode(oxygencode)

跑在安卓手机上的 AI 编程智能体客户端 —— 内置 Ubuntu 环境的"手机版 Claude Code",DeepSeek 风格 UI。

- 🧠 **Agent 内核**:Agent Loop / 12+ 内置工具 / 子智能体 / 计划模式 / 权限审批 / compact(自研实现,工作逻辑对齐 Claude Code)
- 🎨 **DeepSeek 风格**:近单色画布 + 品牌蓝 `#4D6BFE` + 思考折叠面板 + 模式胶囊
- 🐧 **Linux 环境**:静态 proot + Ubuntu 24.04(免 root),终端页 + Bash 工具,工作区映射 `/root/workspace`
- ⚙️ **运行时管理**:Node.js / Python / Rust / Go / JDK 在 Ubuntu 内按需安装
- 🌐 **28+ 供应商模板**:Anthropic / OpenAI 兼容 / Gemini 三协议,API Key 加密存储
- 🔌 **插件生态**:GitHub `oxy-*` 仓库一键安装,支持换肤、加工具、加命令
- 🕸️ **MCP**:远程 MCP 服务器(JSON-RPC over HTTP)工具接入
- 📋 需求与里程碑:见 [docs/REQUIREMENTS.md](docs/REQUIREMENTS.md)

## 构建

```bash
flutter pub get                 # 安装依赖
flutter analyze && flutter test # 检查与测试(32 项)
flutter build apk --release --target-platform android-arm64   # 构建 APK
```

产物:`build/app/outputs/flutter-apk/app-release.apk`(Android 8.0+,arm64)。

## 首次使用

1. 安装 APK → 右上角设置 → 添加供应商(从模板选,填 API Key)
2. (可选)设置 → Linux 环境 → 安装 Ubuntu(约 70~80 MB,支持镜像源)
3. 回到主页开始对话;复杂任务可开启「计划模式」;输入 `/help` 查看命令

## 目录速览

```
lib/
├── design/     # 设计 Token 与主题(DeepSeek 风格 + 插件覆盖)
├── ui/         # 会话主页
├── agent/      # Agent 内核(loop/工具/子智能体/Hooks/MCP/上下文)
├── llm/        # LLM 网关(三协议)+ 供应商配置
├── linux_env/  # proot + Ubuntu 环境管理
├── features/   # chat/sessions/settings/terminal/plugins
└── plugins/    # 插件系统(oxy-* 市场)
rust/           # Rust 核心层(FRB 接入点)
docs/           # 需求文档
```

## 合规说明

- Claude Code 对齐方式:基于公开文档与行为研究**自研原创提示词与实现**,不逆向专有软件
- DeepSeek 仅为视觉风格参考,不使用其商标/素材
- 开源组件许可见应用内「关于 → 查看开源许可」
