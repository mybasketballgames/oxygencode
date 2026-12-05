# linux_env — Linux 运行环境层

安卓端 Ubuntu 环境方案(无 root),详见 `docs/REQUIREMENTS.md` FR-9:

- 应用私有目录内的 Termux 风格 bootstrap(bash / apt / coreutils)
- proot + proot-distro 安装 Ubuntu rootfs(用户态路径翻译,非内核级虚拟机)
- `flutter_pty` + `xterm.dart` 提供真实 PTY 终端界面
- Bash / Grep / Glob 等工具在 Ubuntu 环境内执行
- 运行时管理器:Node.js / Python / Rust / Go / JDK 按需下载安装(支持国内镜像源)
