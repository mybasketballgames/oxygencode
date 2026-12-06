# linux_env — Linux 运行环境层

安卓端 Ubuntu 环境方案(无 root),详见 `docs/REQUIREMENTS.md` FR-9:

- 静态 proot(proot-me 官方 aarch64)+ Ubuntu 24.04 ubuntu-base(arm64 tar.gz),应用私有目录内直接解压,免 Termux bootstrap
- `rootfs_extractor.dart`:完整还原 tar 中的目录、符号链接与硬链接。ubuntu-base 采用 usrmerge(`/bin → usr/bin`),若把链接写成空文件会导致 `/bin/bash` 缺失
- 下载源:内置 USTC / TUNA / NJU / 官方候选;设置页可自定义 proot 与 rootfs 直链(留空恢复默认)。自定义源优先,失败自动回退;下载后校验 ELF / gzip magic 与 `/bin/bash` 完整性
- `restore()` 与 `prootArgs()` 均校验 `/bin/bash`,旧版损坏安装会被识别为未安装;设置页提供「重新安装」入口
- `flutter_pty` + xterm.dart 提供真实 PTY 终端界面
- Bash / Grep / Glob 等工具在 Ubuntu 环境内执行;工作区映射到 `/root/workspace`
- 运行时管理器:Node.js / Python / Rust / Go / JDK 按需下载安装(支持国内镜像源)
