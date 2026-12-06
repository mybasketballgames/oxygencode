/// Linux 运行环境管理:proot(静态)+ Ubuntu rootfs 的下载、安装与执行。
///
/// 方案(对应需求文档 FR-9 / 决策 D2、D3):
/// - 免 root;应用私有目录内完成;
/// - proot 使用 proot-me 官方静态构建(aarch64),经用户态 ptrace 映射根文件系统;
/// - rootfs 使用 Ubuntu 官方 ubuntu-base(arm64,tar.gz,Dart 可直接解压);
/// - 所有下载源可在设置中更换镜像(默认提供清华 TUNA 备选)。
///
/// 说明:这是用户态路径翻译,不是 KVM 级虚拟机;`uname` 显示安卓内核属正常。
library;

import 'dart:async';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter_pty/flutter_pty.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../agent/tools/tool.dart';
import '../agent/workspace.dart';

/// 环境安装阶段。
enum LinuxEnvPhase {
  notInstalled,
  downloadingProot,
  downloadingRootfs,
  extracting,
  ready,
  failed;

  String get label => switch (this) {
        notInstalled => '未安装',
        downloadingProot => '下载 proot…',
        downloadingRootfs => '下载 Ubuntu rootfs…',
        extracting => '解压 rootfs…',
        ready => '已就绪',
        failed => '安装失败',
      };
}

/// 下载源配置(多候选自动探测,国内镜像优先)。
class LinuxEnvSources {
  const LinuxEnvSources();

  /// Ubuntu 24.04 rootfs(arm64)候选源,按序探测,首个可用者胜出。
  /// 注意:文件名以 ubuntu-base-24.04.3 为准(24.04.2 不存在,曾导致 404)。
  static const List<String> rootfsCandidates = [
    'https://mirrors.ustc.edu.cn/ubuntu-cdimage/ubuntu-base/releases/24.04/release/ubuntu-base-24.04.3-base-arm64.tar.gz',
    'https://mirrors.tuna.tsinghua.edu.cn/ubuntu-cdimage/ubuntu-base/releases/24.04/release/ubuntu-base-24.04.3-base-arm64.tar.gz',
    'https://mirror.nju.edu.cn/ubuntu-cdimage/ubuntu-base/releases/24.04/release/ubuntu-base-24.04.3-base-arm64.tar.gz',
    'https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/ubuntu-base-24.04.3-base-arm64.tar.gz',
  ];

  /// proot 静态构建(aarch64)候选源。
  static const List<String> prootCandidates = [
    'https://github.com/proot-me/proot/releases/download/v5.3.0/proot-v5.3.0-aarch64-static',
    'https://gh-proxy.com/https://github.com/proot-me/proot/releases/download/v5.3.0/proot-v5.3.0-aarch64-static',
    'https://ghfast.top/https://github.com/proot-me/proot/releases/download/v5.3.0/proot-v5.3.0-aarch64-static',
  ];
}

/// 环境状态快照。
class LinuxEnvState {
  const LinuxEnvState({
    this.phase = LinuxEnvPhase.notInstalled,
    this.progress = 0,
    this.detail = '',
    this.error,
  });

  final LinuxEnvPhase phase;

  /// 0~100 下载进度。
  final int progress;
  final String detail;
  final String? error;

  bool get ready => phase == LinuxEnvPhase.ready;

  LinuxEnvState copyWith({
    LinuxEnvPhase? phase,
    int? progress,
    String? detail,
    String? error,
    bool clearError = false,
  }) =>
      LinuxEnvState(
        phase: phase ?? this.phase,
        progress: progress ?? this.progress,
        detail: detail ?? this.detail,
        error: clearError ? null : (error ?? this.error),
      );
}

/// Linux 环境管理器(单例;状态经广播流同步到 Riverpod)。
class LinuxEnvManager {
  LinuxEnvManager._();

  static final LinuxEnvManager instance = LinuxEnvManager._();

  static const _prefKeyReady = 'oxy.linuxenv.ready';
  static const _prefKeyProotUrl = 'oxy.linuxenv.prootUrl';
  static const _prefKeyRootfsUrl = 'oxy.linuxenv.rootfsUrl';

  /// 工作区在客户机内的挂载点。
  static const guestWorkspace = '/root/workspace';

  LinuxEnvState _state = const LinuxEnvState();

  /// 当前状态(不依赖 Riverpod,可安全地在工具层访问)。
  LinuxEnvState get current => _state;

  final StreamController<LinuxEnvState> _controller =
      StreamController<LinuxEnvState>.broadcast();

  /// 状态流。
  Stream<LinuxEnvState> get stream => _controller.stream;

  void _set(LinuxEnvState s) {
    _state = s;
    _controller.add(s);
  }

  String? _baseDir;
  Dio? _dio;

  /// 应用支持目录。
  Future<String> baseDir() async {
    final cached = _baseDir;
    if (cached != null) return cached;
    String dir;
    try {
      dir = (await getApplicationSupportDirectory()).path;
    } catch (_) {
      dir = Directory.systemTemp.path;
    }
    _baseDir = dir;
    return dir;
  }

  /// proot 可执行文件路径。
  Future<String> prootPath() async => '${await baseDir()}/linux/bin/proot';

  /// rootfs 根目录。
  Future<String> rootfsPath() async => '${await baseDir()}/linux/rootfs';

  /// 恢复持久化状态(应用启动时调用)。
  Future<void> restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_prefKeyReady) ?? false) {
        final proot = File(await prootPath());
        final rootfs = Directory(await rootfsPath());
        if (proot.existsSync() && rootfs.existsSync()) {
          _set(const LinuxEnvState(phase: LinuxEnvPhase.ready));
        } else {
          await prefs.setBool(_prefKeyReady, false);
        }
      }
    } catch (_) {}
  }

  Future<String> prootUrl() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_prefKeyProotUrl) ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<String> rootfsUrl() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_prefKeyRootfsUrl) ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> setSources({String? prootUrl, String? rootfsUrl}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prootUrl != null) await prefs.setString(_prefKeyProotUrl, prootUrl);
      if (rootfsUrl != null) {
        await prefs.setString(_prefKeyRootfsUrl, rootfsUrl);
      }
    } catch (_) {}
  }

  /// 探测候选源:HEAD 请求,返回首个可用的 URL;全部失败返回 null。
  Future<String?> _probe(List<String> candidates, String label) async {
    _dio ??= Dio(BaseOptions(
      sendTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
      validateStatus: (s) => s != null && s < 400,
    ));
    final tried = <String>[];
    for (final url in candidates) {
      try {
        _set(_state.copyWith(detail: '探测$label镜像:$url'));
        await _dio!.head(url);
        return url;
      } catch (_) {
        tried.add(url);
      }
    }
    _set(_state.copyWith(
        detail: '全部镜像探测失败:\n${tried.join('\n')}'));
    return null;
  }

  /// 安装完整环境(自动选镜像 → 下载 proot + rootfs → 解压 → 写 DNS)。
  Future<bool> install() async {
    try {
      _set(const LinuxEnvState(
          phase: LinuxEnvPhase.downloadingProot, detail: '正在选择下载镜像…'));
      final base = await baseDir();
      final binDir = Directory('$base/linux/bin');
      await binDir.create(recursive: true);
      final prootFile = File(await prootPath());

      // 自动探测可用镜像(用户手动设置的源优先)。
      final prootCandidates = [await prootUrl(), ...LinuxEnvSources.prootCandidates]
          .where((u) => u.isNotEmpty)
          .toList();
      final prootPick = await _probe(prootCandidates, 'proot');
      if (prootPick == null) {
        _set(LinuxEnvState(
            phase: LinuxEnvPhase.failed,
            error: 'proot 下载源全部不可用,请检查网络后在设置中更换下载源重试'));
        return false;
      }

      _set(_state.copyWith(
          phase: LinuxEnvPhase.downloadingProot,
          progress: 0,
          detail: '开始下载 proot'));
      await _download(prootPick, prootFile);
      // 确保可执行(targetSdk 28 下允许 exec 应用私有目录)。
      await Process.run('/system/bin/chmod', ['700', prootFile.path]);

      final rootfsCandidates = [
        if ((await rootfsUrl()).isNotEmpty) await rootfsUrl(),
        ...LinuxEnvSources.rootfsCandidates,
      ];
      final rootfsPick = await _probe(rootfsCandidates, 'rootfs');
      if (rootfsPick == null) {
        _set(LinuxEnvState(
            phase: LinuxEnvPhase.failed,
            error: 'Ubuntu rootfs 下载源全部不可用,请检查网络或在设置中更换下载源重试'));
        return false;
      }

      _set(_state.copyWith(
          phase: LinuxEnvPhase.downloadingRootfs,
          progress: 0,
          detail: '开始下载 Ubuntu rootfs'));
      final rootfsTar = File('$base/linux/rootfs.tar.gz');
      final rootfsDir = Directory(await rootfsPath());

      // rootfs 镜像可能返回 404 页面或损坏包:逐个尝试,直到解压出 /bin/bash。
      var rootfsOk = false;
      for (final candidate in rootfsCandidates) {
        try {
          await _download(candidate, rootfsTar);
          // 下载内容必须是有效 gzip(magic 1f 8b),否则是 404 HTML 页面。
          final head = await rootfsTar.openRead().first;
          if (head.length < 2 || head[0] != 0x1f || head[1] != 0x8b) {
            _set(_state.copyWith(detail: '镜像返回了无效内容,换下一个源…'));
            continue;
          }
          if (rootfsDir.existsSync()) {
            await rootfsDir.delete(recursive: true);
          }
          await rootfsDir.create(recursive: true);
          await _extractTarGz(rootfsTar, rootfsDir);
          final bash = File('${rootfsDir.path}/bin/bash');
          if (bash.existsSync()) {
            rootfsOk = true;
            break;
          }
          _set(_state.copyWith(detail: '镜像包缺少 /bin/bash,换下一个源…'));
        } catch (_) {
          _set(_state.copyWith(detail: '镜像下载/解压失败,换下一个源…'));
        }
      }
      if (!rootfsOk) {
        _set(LinuxEnvState(
            phase: LinuxEnvPhase.failed,
            error: '所有镜像均无法提供完整的 Ubuntu rootfs(缺少 /bin/bash)。'
                '请在设置中更换下载源或稍后重试。'));
        return false;
      }
      if (rootfsTar.existsSync()) await rootfsTar.delete();

      // 写 DNS(ubuntu-base 无 resolv.conf)。
      final etcDir = Directory('${rootfsDir.path}/etc');
      if (etcDir.existsSync()) {
        File('${etcDir.path}/resolv.conf').writeAsStringSync(
            'nameserver 8.8.8.8\nnameserver 114.114.114.114\n');
      }

      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefKeyReady, true);
      _set(const LinuxEnvState(phase: LinuxEnvPhase.ready, detail: '环境就绪'));
      return true;
    } catch (e) {
      _set(LinuxEnvState(phase: LinuxEnvPhase.failed, error: '安装失败:$e'));
      return false;
    }
  }

  Future<void> _download(String url, File target) async {
    _dio ??= Dio(BaseOptions(
      sendTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(minutes: 30),
    ));
    final resp = await _dio!.get<ResponseBody>(
      url,
      options: Options(responseType: ResponseType.stream),
    );
    final total = int.tryParse(resp.headers.value('content-length') ?? '') ?? 0;
    final sink = target.openWrite();
    var received = 0;
    await for (final chunk in resp.data!.stream) {
      sink.add(chunk);
      received += chunk.length;
      if (total > 0) {
        final pct = (received * 100 ~/ total).clamp(0, 100);
        _set(_state.copyWith(
            progress: pct,
            detail:
                '已下载 ${received ~/ 1048576} MB / ${total ~/ 1048576} MB'));
      }
    }
    await sink.close();
  }

  /// 解压 tar.gz(Dart archive 实现,保留可执行位)。
  Future<void> _extractTarGz(File tarGz, Directory dest) async {
    final bytes = await tarGz.readAsBytes();
    final gzip = GZipDecoder().decodeBytes(bytes);
    final tar = TarDecoder().decodeBytes(gzip);
    var done = 0;
    for (final file in tar.files) {
      done++;
      if (done % 500 == 0) {
        _set(_state.copyWith(detail: '解压中…($done 个文件)'));
      }
      final outPath = '${dest.path}/${file.name}';
      if (file.isFile) {
        final out = File(outPath);
        await out.create(recursive: true);
        await out.writeAsBytes(file.content as List<int>);
        if ((file.mode & 0x111) != 0) {
          await Process.run('/system/bin/chmod', ['755', outPath]);
        }
      } else {
        await Directory(outPath).create(recursive: true);
      }
    }
  }

  /// 宿主侧工作区路径(与 Workspace.instance().rootPath 一致)。
  Future<String> hostWorkspacePath() async {
    final ws = await Workspace.instance();
    return ws.rootPath;
  }

  /// 构建 proot 参数(共享给 Shell 与终端页)。
  Future<List<String>> prootArgs({bool loginShell = false}) async {
    final rootfs = await rootfsPath();
    final ws = await hostWorkspacePath();
    // 完整性校验:旧版 404 rootfs 会缺 /bin/bash,proot 会报晦涩错误。
    if (!File('$rootfs/bin/bash').existsSync()) {
      throw StateError(
          'Ubuntu rootfs 不完整(缺少 /bin/bash)。请到 设置 → Linux 环境 重新安装。');
    }
    return [
      '-0',
      '-r', rootfs,
      '-b', '/dev',
      '-b', '/proc',
      '-b', '/sys',
      '-b', '$ws:$guestWorkspace',
      '-w', '/root',
      '/bin/bash',
      if (loginShell) '-l',
    ];
  }

  /// 组装一次 proot 执行(供 ShellRunner 复用,非交互)。
  Future<Process> startProotProcess({
    List<String> extraArgs = const [],
    Map<String, String> env = const {},
  }) async {
    final proot = await prootPath();
    final args = await prootArgs();
    final tmpDir = await _writableTmpDir();
    return Process.start(proot, [...args, ...extraArgs],
        environment: {
          'HOME': '/root',
          'PATH': '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin',
          'TMPDIR': tmpDir,
          'PROOT_TMP_DIR': tmpDir,
          'PROOT_NO_SECCOMP': '1',
          ...env,
        });
  }

  /// 启动 PTY 会话(终端页复用)。
  Future<Pty> startProotPty({
    List<String> extraArgs = const [],
  }) async {
    final proot = await prootPath();
    final args = await prootArgs(loginShell: true);
    final tmpDir = await _writableTmpDir();
    return Pty.start(
      proot,
      arguments: [...args, ...extraArgs],
      environment: {
        'HOME': '/root',
        'PATH': '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin',
        'TERM': 'xterm-256color',
        'LANG': 'C.UTF-8',
        // proot 稳定性:可写 TMP 与旧内核 seccomp 兼容开关。
        'TMPDIR': tmpDir,
        'PROOT_TMP_DIR': tmpDir,
        'PROOT_NO_SECCOMP': '1',
      },
    );
  }

  /// 宿主侧可写临时目录(proot 用于自身解包)。
  Future<String> _writableTmpDir() async {
    final base = await baseDir();
    final dir = Directory('$base/tmp');
    await dir.create(recursive: true);
    return dir.path;
  }
}

/// Linux 环境状态 Notifier(桥接单例状态流)。
class LinuxEnvNotifier extends Notifier<LinuxEnvState> {
  StreamSubscription<LinuxEnvState>? _sub;

  @override
  LinuxEnvState build() {
    _sub ??= LinuxEnvManager.instance.stream.listen((s) => state = s);
    ref.onDispose(() => _sub?.cancel());
    // 初始同步一次(可能已在启动时 restore)。
    Future.microtask(() async {
      await LinuxEnvManager.instance.restore();
      state = LinuxEnvManager.instance.current;
    });
    return LinuxEnvManager.instance.current;
  }
}

final linuxEnvProvider =
    NotifierProvider<LinuxEnvNotifier, LinuxEnvState>(LinuxEnvNotifier.new);

/// 基于 proot Ubuntu 的 ShellRunner(Bash 工具后端)。
class LinuxShell implements ShellRunner {
  @override
  bool get available => LinuxEnvManager.instance.current.ready;

  @override
  Future<ShellResult> run(
    String command, {
    Duration timeout = const Duration(seconds: 120),
    String? workdir,
  }) async {
    if (!available) {
      return const ShellResult(
        output: 'Linux 环境尚未安装。请到「设置 → Linux 环境」完成安装。',
        exitCode: -1,
        timedOut: false,
      );
    }
    final manager = LinuxEnvManager.instance;
    // 就绪守卫:proot 与 rootfs 必须真实存在,避免"假就绪"导致神秘报错。
    final prootFile = File(await manager.prootPath());
    final rootfsDir = Directory(await manager.rootfsPath());
    if (!prootFile.existsSync() || !rootfsDir.existsSync()) {
      return const ShellResult(
        output: 'Linux 环境文件不完整(proot 或 Ubuntu rootfs 缺失)。'
            '请到「设置 → Linux 环境」重新安装后重试。',
        exitCode: -1,
        timedOut: false,
      );
    }
    // 脚本必须写入工作区:proot 只绑定工作区到 /root/workspace,
    // 写在应用私有目录的脚本在客户机内不可见(曾导致 can't open script)。
    final ws = await manager.hostWorkspacePath();
    final scriptDir = Directory('$ws/.oxygencode/scripts');
    await scriptDir.create(recursive: true);
    const guestScript =
        '${LinuxEnvManager.guestWorkspace}/.oxygencode/scripts/tmp_cmd.sh';
    final script = File('$ws/.oxygencode/scripts/tmp_cmd.sh');
    await script.writeAsString('#!/bin/sh\n$command\n');
    try {
      final proc = await manager.startProotProcess(
        extraArgs: ['-c', 'sh $guestScript'],
      );
      final outBuf = <int>[];
      final errBuf = <int>[];
      final stdoutSub = proc.stdout.listen(outBuf.addAll);
      final stderrSub = proc.stderr.listen(errBuf.addAll);
      var timedOut = false;
      final timer = Timer(timeout, () {
        timedOut = true;
        proc.kill();
      });
      final code = await proc.exitCode;
      timer.cancel();
      await stdoutSub.cancel();
      await stderrSub.cancel();
      try {
        await script.delete();
      } catch (_) {}
      final output = [
        String.fromCharCodes(outBuf),
        if (errBuf.isNotEmpty) String.fromCharCodes(errBuf),
      ].join();
      return ShellResult(
        output: output.isEmpty ? '(无输出)' : output,
        exitCode: timedOut ? 124 : code,
        timedOut: timedOut,
      );
    } catch (e) {
      return ShellResult(output: '执行失败:$e', exitCode: -1, timedOut: false);
    }
  }
}
