/// Linux 运行环境管理:proot(静态)+ Ubuntu rootfs 的下载、安装与执行。
///
/// 方案(对应需求文档 FR-9 / 决策 D2、D3):
/// - 免 root;应用私有目录内完成;
/// - proot 使用 proot-me 官方静态构建(aarch64),经用户态 ptrace 映射根文件系统;
/// - rootfs 使用 Ubuntu 官方 ubuntu-base(arm64,tar.gz,Dart 可直接解压);
/// - 下载源可在设置页自定义(proot / rootfs 各一个 URL),自定义源优先,
///   失败后自动回退到内置候选镜像。
///
/// 说明:这是用户态路径翻译,不是 KVM 级虚拟机;`uname` 显示安卓内核属正常。
library;

import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart' show MethodChannel, rootBundle;
import 'package:flutter_pty/flutter_pty.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../agent/tools/tool.dart';
import '../agent/workspace.dart';
import 'rootfs_extractor.dart';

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
  }) => LinuxEnvState(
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

  static const MethodChannel _nativeChannel = MethodChannel('com.oxygencode/native');
  String? _nativeLibDir;

  /// 自愈时强制使用私有目录副本(绕开无执行位的 JNI 目录)。
  bool _forcePrivateProot = false;

  /// Android 系统解压 jniLibs 的目录(如 /data/app/.../lib/arm64)。
  /// 此目录的 .so 由系统安装时设为可执行(0755),规避 app 私有目录 noexec。
  /// 只有确认 libproot.so 真实存在才认定可用(否则 extractNativeLibs=false 时
  /// 目录存在但文件缺失,会导致错误地回退)。
  Future<String?> _getNativeLibDir() async {
    if (_nativeLibDir != null) return _nativeLibDir;
    // 只有确认成功才缓存;失败时允许下次重试(启动早期 MethodChannel 可能未就绪)。
    try {
      final v = await _nativeChannel.invokeMethod<String>('getNativeLibraryDir');
      if (v != null && v.isNotEmpty &&
          File('$v/libproot.so').existsSync()) {
        _nativeLibDir = v;
      }
    } catch (_) {}
    return _nativeLibDir;
  }

  /// 诊断信息:说明当前 proot 来源与权限,便于定位"不可执行"。
  Future<String> prootDiagnostics() async {
    final native = await _getNativeLibDir();
    final p = await prootPath();
    final f = File(p);
    final exists = f.existsSync();
    final mode = exists ? (f.statSync().mode & 7).toRadixString(8) : '-';
    return '来源:${native != null ? 'JNI库' : '私有目录'} | '
        '路径:$p | 存在:$exists | 权限位:$mode';
  }

  /// proot 可执行文件路径:优先 JNI 库目录(系统保证可执行),否则 app 私有目录。
  Future<String> prootPath() async {
    if (!_forcePrivateProot) {
      final native = await _getNativeLibDir();
      if (native != null) {
        final f = File('$native/libproot.so');
        if (f.existsSync()) return f.path;
      }
    }
    return '${await baseDir()}/linux/bin/proot';
  }

  /// loader 可执行文件路径:优先 JNI 库目录,否则 app 私有目录。
  Future<String> loaderPath() async {
    if (!_forcePrivateProot) {
      final native = await _getNativeLibDir();
      if (native != null) {
        final f = File('$native/libproot-loader.so');
        if (f.existsSync()) return f.path;
      }
    }
    return '${await baseDir()}/linux/bin/prootloader';
  }

  /// 返回 proot 是否来自 JNI 库目录(无需 chmod)。
  Future<bool> _prootIsNative() async {
    final p = await prootPath();
    return p.endsWith('libproot.so');
  }

  /// rootfs 根目录。
  Future<String> rootfsPath() async => '${await baseDir()}/linux/rootfs';

  /// 从内置 assets 安装 proot 与 loader(离线兜底)。
  /// 主路径已改为 jniLibs 的 libproot.so;仅当 JNI 目录不可用时才解压到私有目录。
  /// 返回 true 表示安装成功。
  Future<bool> installBundledProot({bool forcePrivate = false}) async {
    // JNI 库由系统安装时解压,天然可执行,无需也无法 chmod。
    // 但自愈场景(forcePrivate)必须强制解压到私有目录,不能跳过。
    if (!forcePrivate && await _prootIsNative()) return true;
    try {
      final base = await baseDir();
      final binDir = Directory('$base/linux/bin');
      await binDir.create(recursive: true);
      const bundled = {
        'assets/native/proot': 'proot',
        'assets/native/prootloader': 'prootloader',
        'assets/native/prootloader32': 'prootloader32',
      };
      for (final entry in bundled.entries) {
        final data = await rootBundle.load(entry.key);
        final target = File('${binDir.path}/${entry.value}');
        await target.writeAsBytes(data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        ));
        await _chmod(target.path);
      }
      final proot = File('${binDir.path}/proot');
      final head = proot.readAsBytesSync().sublist(0, 4);
      if (!(head[0] == 0x7f && head[1] == 0x45 && head[2] == 0x4c && head[3] == 0x46)) {
        return false;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 统一 chmod(app 私有目录需可执行位)。
  Future<void> _chmod(String path) async {
    try {
      await Process.run('/system/bin/chmod', ['700', path]);
    } catch (_) {}
  }

  /// 恢复持久化状态(应用启动时调用)。
  Future<void> restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_prefKeyReady) ?? false) {
        final rootfs = Directory(await rootfsPath());
        // 修复"升级后显示未安装":proot 现在由 JNI 库(APK 内)或 assets 内置提供,
        // 不再依赖私有目录里可能不存在的旧 proot 文件。只要 rootfs 已装过,
        // 就视为已安装;proot 缺失时主动从 assets 补装。
        if (File('${rootfs.path}/bin/bash').existsSync()) {
          final proot = File(await prootPath());
          if (!proot.existsSync()) {
            // 私有目录副本缺失:尝试从内置资源补装,失败也不应直接判"未安装"
            //(JNI 库在终端启动时会重新探测,APK 内一定存在)。
            await installBundledProot().catchError((_) => false);
          }
          _set(const LinuxEnvState(phase: LinuxEnvPhase.ready));
        } else {
          // rootfs 确实不完整才判定未安装,需重新安装。
          await prefs.setBool(_prefKeyReady, false);
          _set(const LinuxEnvState(phase: LinuxEnvPhase.notInstalled));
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

  /// 保存用户自定义下载源;传入空字符串表示恢复该源的默认候选列表。
  Future<void> setSources({String? prootUrl, String? rootfsUrl}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prootUrl != null) {
        await prefs.setString(_prefKeyProotUrl, prootUrl.trim());
      }
      if (rootfsUrl != null) {
        await prefs.setString(_prefKeyRootfsUrl, rootfsUrl.trim());
      }
    } catch (_) {}
  }

  /// 清空已安装环境(供"重新安装"使用),保留用户自定义下载源。
  Future<void> reset() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefKeyReady, false);
    } catch (_) {}
    final base = await baseDir();
    for (final path in [
      '$base/linux/rootfs',
      '$base/linux/rootfs.tar.gz',
      await prootPath(),
    ]) {
      try {
        final entity = FileSystemEntity.typeSync(path, followLinks: false);
        if (entity == FileSystemEntityType.notFound) continue;
        if (entity == FileSystemEntityType.directory) {
          await Directory(path).delete(recursive: true);
        } else {
          await File(path).delete();
        }
      } catch (_) {}
    }
    _set(const LinuxEnvState(phase: LinuxEnvPhase.notInstalled));
  }

  /// 按顺序尝试候选源并下载到 [target],返回成功的 URL;全部失败返回 null。
  ///
  /// [isValid] 用于剔除 404 页面等非预期内容(ELF / gzip magic)。
  Future<String?> _downloadFirstOk(
    List<String> candidates,
    File target,
    bool Function(List<int> head) isValid, {
    required String label,
  }) async {
    final tried = <String>[];
    for (final url in candidates) {
      try {
        _set(_state.copyWith(progress: 0, detail: '正在下载$label:\n$url'));
        await _download(url, target);
        // 只读前几个字节,避免把 HTTP 404 页面当成二进制包。
        final head = await target.openRead(0, 4).first;
        if (!isValid(head)) {
          tried.add('$url (内容无效)');
          continue;
        }
        return url;
      } catch (_) {
        tried.add('$url (连接失败)');
      }
    }
    _set(_state.copyWith(detail: '全部$label下载源失败:\n${tried.join('\n')}'));
    return null;
  }

  /// 安装完整环境(下载 proot + rootfs → 解压 → 写 DNS)。
  Future<bool> install() async {
    try {
      _set(
        const LinuxEnvState(
          phase: LinuxEnvPhase.downloadingProot,
          detail: '正在选择下载镜像…',
        ),
      );
      final base = await baseDir();
      final binDir = Directory('$base/linux/bin');
      await binDir.create(recursive: true);
      final prootFile = File(await prootPath());

      // 优先使用内置 assets 的 proot + loader(离线、无网络依赖)。
      _set(
        const LinuxEnvState(
          phase: LinuxEnvPhase.downloadingProot,
          detail: '正在安装内置 proot(离线)…',
        ),
      );
      var prootReady = await installBundledProot();

      // 内置失败(如资源缺失)才回退到下载源。
      if (!prootReady) {
        _set(
          const LinuxEnvState(
            phase: LinuxEnvPhase.downloadingProot,
            detail: '内置 proot 不可用,正在选择下载镜像…',
          ),
        );
        final prootCandidates = <String>[
          await prootUrl(),
          ...LinuxEnvSources.prootCandidates,
        ].map((u) => u.trim()).where((u) => u.isNotEmpty).toList();
        final prootPick = await _downloadFirstOk(
          prootCandidates,
          prootFile,
          (h) =>
              h.length >= 4 &&
              h[0] == 0x7f &&
              h[1] == 0x45 &&
              h[2] == 0x4c &&
              h[3] == 0x46,
          label: 'proot',
        );
        prootReady = prootPick != null;
      }
      if (!prootReady) {
        _set(
          LinuxEnvState(
            phase: LinuxEnvPhase.failed,
            error: 'proot 安装失败(内置资源与下载源均不可用)。请重新安装或检查网络。',
          ),
        );
        return false;
      }
      // JNI 库目录由系统设可执行位,无需 chmod;仅私有目录兜底副本需要。
      if (!await _prootIsNative()) {
        await _chmod(prootFile.path);
        final loaderFile = File(await loaderPath());
        if (loaderFile.existsSync()) await _chmod(loaderFile.path);
      }

      final rootfsCandidates = <String>[
        await rootfsUrl(),
        ...LinuxEnvSources.rootfsCandidates,
      ].map((u) => u.trim()).where((u) => u.isNotEmpty).toList();
      _set(
        const LinuxEnvState(
          phase: LinuxEnvPhase.downloadingRootfs,
          detail: '正在选择 rootfs 下载源…',
        ),
      );
      final rootfsTar = File('$base/linux/rootfs.tar.gz');
      final rootfsDir = Directory(await rootfsPath());

      // 镜像可能返回 404 页面或损坏包:逐源下载校验 gzip magic 并解压验证 /bin/bash。
      var rootfsOk = false;
      for (final candidate in rootfsCandidates) {
        try {
          _set(
            _state.copyWith(
              phase: LinuxEnvPhase.downloadingRootfs,
              progress: 0,
              detail: '正在下载 rootfs:\n$candidate',
            ),
          );
          await _download(candidate, rootfsTar);
          final head = await rootfsTar.openRead(0, 2).first;
          if (head.length < 2 || head[0] != 0x1f || head[1] != 0x8b) {
            _set(_state.copyWith(detail: '镜像返回了无效内容,换下一个源…'));
            continue;
          }
          if (rootfsDir.existsSync()) {
            await rootfsDir.delete(recursive: true);
          }
          await rootfsDir.create(recursive: true);
          var extracting = false;
          await extractRootfsTarGz(
            rootfsTar,
            rootfsDir,
            onProgress: (done, total) {
              if (!extracting) {
                extracting = true;
                _set(
                  _state.copyWith(
                    phase: LinuxEnvPhase.extracting,
                    progress: 0,
                    detail: '正在解压 rootfs…',
                  ),
                );
              }
              if (total > 0) {
                _set(_state.copyWith(progress: done * 100 ~/ total));
              }
            },
          );
          // ubuntu-base 的 /bin 是指向 usr/bin 的符号链接,解压器必须还原它。
          final bash = File('${rootfsDir.path}/bin/bash');
          if (bash.existsSync()) {
            rootfsOk = true;
            _set(_state.copyWith(detail: '镜像验证通过:$candidate'));
            break;
          }
          _set(_state.copyWith(detail: '镜像包缺少 /bin/bash,换下一个源…'));
        } catch (_) {
          _set(_state.copyWith(detail: '镜像下载/解压失败,换下一个源…'));
        }
      }
      if (!rootfsOk) {
        _set(
          LinuxEnvState(
            phase: LinuxEnvPhase.failed,
            error:
                '所有镜像均无法提供完整的 Ubuntu rootfs(缺少 /bin/bash)。'
                '请在设置 → Linux 环境 → 下载源中自定义镜像后重试。',
          ),
        );
        return false;
      }
      if (rootfsTar.existsSync()) await rootfsTar.delete();

      // 写 DNS(ubuntu-base 的 /etc/resolv.conf 常为悬空符号链接,需先移除)。
      final etcDir = Directory('${rootfsDir.path}/etc');
      if (etcDir.existsSync()) {
        try {
          final path = '${etcDir.path}/resolv.conf';
          final type = FileSystemEntity.typeSync(path, followLinks: false);
          if (type == FileSystemEntityType.link) {
            Link(path).deleteSync();
          } else if (type == FileSystemEntityType.file) {
            File(path).deleteSync();
          }
          if (type != FileSystemEntityType.directory) {
            File(path).writeAsStringSync(
              'nameserver 8.8.8.8\nnameserver 114.114.114.114\n',
            );
          }
        } catch (_) {
          // DNS 写入失败不影响环境就绪,用户仍可在终端内自行配置。
        }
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
    _dio ??= Dio(
      BaseOptions(
        sendTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(minutes: 30),
      ),
    );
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
        _set(
          _state.copyWith(
            progress: pct,
            detail: '已下载 ${received ~/ 1048576} MB / ${total ~/ 1048576} MB',
          ),
        );
      }
    }
    await sink.close();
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
        'Ubuntu rootfs 不完整(缺少 /bin/bash)。请到 设置 → Linux 环境 重新安装。',
      );
    }
    // 动态链接器缺失会让 proot 的 execve 失败并以 255 退出。
    if (!File('$rootfs/lib/ld-linux-aarch64.so.1').existsSync()) {
      throw StateError(
        'Ubuntu rootfs 不完整(缺少 aarch64 动态加载器)。请到 设置 → Linux 环境 重新安装。',
      );
    }
    // 参数参考 dsh-Go(经过大量设备验证):
    // --kill-on-exit: tracer 退出时杀掉 tracee,避免残留;
    // --link2symlink / -L: Android 不支持某些 symlink 操作时的兼容;
    // --sysvipc: 让 guest 的 System V IPC 正常工作。
    return [
      '--kill-on-exit',
      '--link2symlink',
      '--sysvipc',
      '-L',
      '-0',
      '-r',
      rootfs,
      '-b',
      '/dev',
      '-b',
      '/proc',
      '-b',
      '/sys',
      '-b',
      '$ws:$guestWorkspace',
      '-w',
      '/root',
      '/bin/bash',
      if (loginShell) '-l',
    ];
  }

  /// 预检:快速验证 proot + bash 能否正常启动(终端页启动前调用)。
  /// 真正执行一次 proot 探测,返回 null 表示成功,否则返回错误详情。
  Future<String?> _tryProotOnce() async {
    final proot = await prootPath();
    final prootFile = File(proot);
    if (!prootFile.existsSync()) return 'proot 二进制不存在:$proot';
    // JNI 库目录的系统 .so 由安装器设可执行位;私有目录副本需自行确认。
    if (!await _prootIsNative()) {
      final mode = prootFile.statSync().mode;
      if ((mode & 7) == 0) {
        await _chmod(proot);
        if ((File(proot).statSync().mode & 7) == 0) {
          return 'proot 不可执行(权限位仍为0):$proot';
        }
      }
    }
    final args = await prootArgs();
    final tmpDir = await _writableTmpDir();
    final proc = await Process.start(
      proot,
      [...args, '-c', 'echo PROOT_OK'],
      environment: await _prootEnv(tmpDir),
    );
    final stdoutBytes = await proc.stdout.toList().timeout(
      const Duration(seconds: 10),
    );
    final stderrBytes = await proc.stderr.toList().timeout(
      const Duration(seconds: 5),
    );
    final out = String.fromCharCodes(stdoutBytes.expand((b) => b));
    final err = String.fromCharCodes(stderrBytes.expand((b) => b));
    final code = await proc.exitCode.timeout(const Duration(seconds: 5));
    if (code == 0 && out.contains('PROOT_OK')) return null;
    return [
      if (out.isNotEmpty) 'stdout: $out',
      if (err.isNotEmpty) 'stderr: $err',
      'exit: $code',
    ].join('\n');
  }

  /// 带详细日志的探测:用 --verbose=9 重跑,捕获 proot 内部失败点。
  Future<String> verboseProotTest() async {
    try {
      final proot = await prootPath();
      final args = await prootArgs();
      final tmpDir = await _writableTmpDir();
      final proc = await Process.start(
        proot,
        ['-v', '9', ...args, '/bin/bash', '-c', 'echo VERBOSE_OK'],
        environment: await _prootEnv(tmpDir),
      );
      final out = String.fromCharCodes(
        (await proc.stdout.timeout(const Duration(seconds: 10)).toList())
            .expand((b) => b),
      );
      final err = String.fromCharCodes(
        (await proc.stderr.timeout(const Duration(seconds: 5)).toList())
            .expand((b) => b),
      );
      final code = await proc.exitCode.timeout(const Duration(seconds: 5));
      // 只保留最后若干行,避免日志过长淹没在 UI 里。
      final lines = ['$out$err'].expand((s) => s.split('\n')).toList();
      final tail = lines.sublist(lines.length > 25 ? lines.length - 25 : 0).join('\n');
      return 'verbose执行(exit $code)尾部:\n$tail';
    } catch (e) {
      return 'verbose执行异常:$e';
    }
  }

  /// 最小参数探测:仅 rootfs + bash(去掉所有 -b 绑定和 -0),
  /// 用于判断是否是某个 bind 挂载导致的 255。
  Future<String> minimalProotTest() async {
    try {
      final proot = await prootPath();
      final rootfs = await rootfsPath();
      final tmpDir = await _writableTmpDir();
      final proc = await Process.start(
        proot,
        ['-r', rootfs, '-w', '/', '/bin/bash', '-c', 'echo MIN_OK'],
        environment: await _prootEnv(tmpDir),
      );
      final out = String.fromCharCodes(
        (await proc.stdout.timeout(const Duration(seconds: 10)).toList())
            .expand((b) => b),
      );
      final err = String.fromCharCodes(
        (await proc.stderr.timeout(const Duration(seconds: 5)).toList())
            .expand((b) => b),
      );
      final code = await proc.exitCode.timeout(const Duration(seconds: 5));
      return '最小参数(exit $code):${out.trim()}${err.isNotEmpty ? ' | err: ${err.trim()}' : ''}';
    } catch (e) {
      return '最小参数异常:$e';
    }
  }

  /// 裸执行测试:直接运行 `proot --version`,不加载 rootfs、不注入 loader。
  /// 用于区分"二进制本身不可执行"与"rootfs/映射参数有问题"。
  Future<String> bareProotTest() async {
    try {
      final proot = await prootPath();
      final tmpDir = await _writableTmpDir();
      final proc = await Process.start(
        proot,
        ['--version'],
        environment: {
          'TMPDIR': tmpDir,
          'PROOT_TMP_DIR': tmpDir,
          'PROOT_NO_SECCOMP': '1',
        },
      );
      final out = String.fromCharCodes(
        (await proc.stdout.toList()).expand((b) => b),
      );
      final err = String.fromCharCodes(
        (await proc.stderr.toList()).expand((b) => b),
      );
      final code = await proc.exitCode.timeout(const Duration(seconds: 5));
      if (code == 0) return '裸执行成功:${out.trim().isEmpty ? '(无输出)' : out.trim()}';
      return '裸执行失败(exit $code):${err.trim().isEmpty ? out.trim() : err.trim()}';
    } catch (e) {
      return '裸执行异常:$e';
    }
  }

  Future<String?> preflightCheck() async {
    // 第一次探测。
    String? firstFailure;
    try {
      firstFailure = await _tryProotOnce();
      if (firstFailure == null) return null;
    } catch (e) {
      firstFailure = '执行异常:$e';
    }

    // 裸执行测试:区分二进制问题与 rootfs 问题。
    final bare = await bareProotTest();
    // 最小参数 + verbose:定位是哪个 bind 挂载或 ptrace 环节导致的 255。
    final minimal = await minimalProotTest();
    final verbose = await verboseProotTest();

    // 自愈:强制从 assets 重装到私有目录并 chmod,再试一次。
    _set(_state.copyWith(detail: 'proot 预检失败,正在自动修复…'));
    String? repairResult;
    final repaired = await installBundledProot(forcePrivate: true)
        .catchError((_) => false);
    if (repaired) {
      _forcePrivateProot = true;
      try {
        final retry = await _tryProotOnce();
        if (retry == null) {
          _forcePrivateProot = false;
          return null;
        }
        repairResult = '私有目录重试失败:\n$retry';
      } catch (e) {
        repairResult = '私有目录重试异常:$e';
      }
      _forcePrivateProot = false;
    } else {
      repairResult = '自愈重装失败';
    }
    final diag = await prootDiagnostics();
    return [
      '首次失败:$firstFailure',
      bare,
      minimal,
      verbose,
      repairResult,
      '[$diag]',
    ].join('\n');
  }

  /// proot 公共环境变量:seccomp 兼容 + 可写 TMP。
  ///
  /// 仿照 dsh-Go 的完整 Termux proot 套件配置:
  /// - libproot.so / libproot-loader.so 同版本(5.1.107),配套使用
  /// - libtalloc.so / libandroid-shmem.so 通过 LD_LIBRARY_PATH 供动态链接
  /// - PROOT_NO_SECCOMP=1 规避 Android 内核 seccomp 与 proot 冲突(SIGSYS 31)
  Future<Map<String, String>> _prootEnv(String tmpDir) async {
    final native = await _getNativeLibDir();
    final env = <String, String>{
      'HOME': '/root',
      'PATH': '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin',
      'TMPDIR': tmpDir,
      'PROOT_TMP_DIR': tmpDir,
      'PROOT_NO_SECCOMP': '1',
    };
    if (native != null) {
      // 与 proot 同套的 loader(不再是版本不匹配的混搭)。
      final loader = File('$native/libproot-loader.so');
      if (loader.existsSync()) env['PROOT_LOADER'] = loader.path;
      // 让动态链接器找到 libtalloc.so / libandroid-shmem.so。
      env['LD_LIBRARY_PATH'] = native;
    }
    return env;
  }

  /// 组装一次 proot 执行(供 ShellRunner 复用,非交互)。
  Future<Process> startProotProcess({
    List<String> extraArgs = const [],
    Map<String, String> env = const {},
  }) async {
    final proot = await prootPath();
    final args = await prootArgs();
    final tmpDir = await _writableTmpDir();
    return Process.start(
      proot,
      [...args, ...extraArgs],
      environment: {
        ...await _prootEnv(tmpDir),
        ...env,
      },
    );
  }

  /// 启动 PTY 会话(终端页复用)。
  Future<Pty> startProotPty({
    List<String> extraArgs = const [],
    bool loginShell = false,
  }) async {
    final proot = await prootPath();
    // 部分安卓内核下 `bash -l` 会让 proot 直接以 255 退出;
    // PATH/HOME 已由 environment 显式给出,普通 bash 即可正常工作。
    final args = await prootArgs(loginShell: loginShell);
    final tmpDir = await _writableTmpDir();
    return Pty.start(
      proot,
      arguments: [...args, ...extraArgs],
      environment: {
        ...await _prootEnv(tmpDir),
        'TERM': 'xterm-256color',
        'LANG': 'C.UTF-8',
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

final linuxEnvProvider = NotifierProvider<LinuxEnvNotifier, LinuxEnvState>(
  LinuxEnvNotifier.new,
);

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
        output:
            'Linux 环境文件不完整(proot 或 Ubuntu rootfs 缺失)。'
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
