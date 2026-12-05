# OxygenCode(oxygencode)

跑在安卓手机上的 AI 编程智能体客户端 —— 内置 Ubuntu 开发环境的"手机版 Claude Code",DeepSeek 风格 UI。

- 📋 **需求文档**:[docs/REQUIREMENTS.md](docs/REQUIREMENTS.md)(评审通过后进入开发)
- 🎨 设计基准:DeepSeek 式近单色画布 + 单一品牌蓝 + 思考折叠面板
- 🧠 Agent 逻辑:对齐 Claude Code 工作流(Agent Loop / 工具 / 子智能体 / 权限 / compact)
- 🐧 Linux 环境:proot Ubuntu(免 root)+ Node/Python/Rust 等可选运行时
- 🔌 插件生态:GitHub `oxy-` 前缀仓库一键安装,支持换肤与工具扩展
- ⚙️ 供应商:内置 28 个国内外模板(Anthropic / OpenAI 兼容 / Gemini 三协议)

## 当前状态

**M0 项目骨架已完成** —— Flutter 工程、设计 Token 与深浅主题、分层目录、供应商模板目录已就绪,等待需求评审。

## 开发

```bash
flutter pub get      # 安装依赖
flutter run          # 运行(需连接设备或模拟器)
flutter analyze      # 静态检查
flutter test         # 测试
flutter build apk --release   # 构建 APK
```

## 目录速览

```
lib/
├── design/     # 设计 Token 与主题(DeepSeek 风格)
├── ui/         # 页面
├── agent/      # Agent 内核(loop/工具/子智能体/权限)
├── llm/        # LLM 网关 + 供应商模板
├── linux_env/  # proot Ubuntu 环境层
└── features/   # 功能模块
rust/           # Rust 核心层(flutter_rust_bridge,M5)
docs/           # 需求文档
```
