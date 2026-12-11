/// 应用内更新(OTA):检查清单 → 下载 APK → SHA256 校验 → 拉起安装。
///
/// 更新源是一个版本清单 JSON(默认托管于匿名文件站,可在设置中更换):
/// ```json
/// {
///   "versionName": "1.1.0",
///   "versionCode": 2,
///   "url": "https://…/oxygencode-1.1.0.apk",
///   "sha256": "…",
///   "notes": "更新说明…"
/// }
/// ```
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 更新线路:同一资源的多个镜像,下载前并发探测选最快可达者。
class UpdateMirrors {
  const UpdateMirrors._();

  /// GitHub 资源代理前缀(国内常见加速线路)。
  static const List<String> proxyPrefixes = [
    '', // 官方直连
    'https://gh-proxy.com/',
    'https://ghfast.top/',
    'https://github.moeyy.xyz/',
  ];

  /// 根据官方 URL 生成候选线路。
  static List<String> candidates(String officialUrl) {
    final urls = <String>[officialUrl];
    if (officialUrl.contains('github.com')) {
      for (final prefix in proxyPrefixes.where((p) => p.isNotEmpty)) {
        urls.add('$prefix$officialUrl');
      }
    }
    return urls;
  }
}

/// 更新清单。
class UpdateManifest {
  const UpdateManifest({
    required this.versionName,
    required this.versionCode,
    required this.url,
    this.sha256 = '',
    this.notes = '',
  });

  final String versionName;
  final int versionCode;
  final String url;
  final String sha256;
  final String notes;

  static UpdateManifest? parse(Map<String, dynamic> json) {
    final url = json['url']?.toString() ?? '';
    if (url.isEmpty) return null;
    return UpdateManifest(
      versionName: json['versionName']?.toString() ?? '',
      versionCode: int.tryParse(json['versionCode']?.toString() ?? '') ?? 0,
      url: url,
      sha256: json['sha256']?.toString() ?? '',
      notes: json['notes']?.toString() ?? '',
    );
  }
}

/// 更新流程阶段。
enum UpdatePhase {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  ready,
  error;

  String get label => switch (this) {
        idle => '未检查',
        checking => '正在检查…',
        upToDate => '已是最新版本',
        available => '发现新版本',
        downloading => '正在下载…',
        ready => '下载完成,待安装',
        error => '出错',
      };
}

/// 更新状态。
class UpdateState {
  const UpdateState({
    this.phase = UpdatePhase.idle,
    this.manifest,
    this.progress = 0,
    this.receivedMb = 0,
    this.totalMb = 0,
    this.filePath,
    this.error,
    this.currentVersion = '',
    this.currentBuild = 0,
    this.activeMirror = '',
    this.retryCount = 0,
  });

  final UpdatePhase phase;
  final UpdateManifest? manifest;
  final String activeMirror;
  final int retryCount;

  /// 0~100。
  final int progress;
  final int receivedMb;
  final int totalMb;
  final String? filePath;
  final String? error;
  final String currentVersion;
  final int currentBuild;

  UpdateState copyWith({
    UpdatePhase? phase,
    UpdateManifest? manifest,
    int? progress,
    int? receivedMb,
    int? totalMb,
    String? filePath,
    String? error,
    bool clearError = false,
    String? currentVersion,
    int? currentBuild,
    String? activeMirror,
    int? retryCount,
  }) =>
      UpdateState(
        phase: phase ?? this.phase,
        manifest: manifest ?? this.manifest,
        progress: progress ?? this.progress,
        receivedMb: receivedMb ?? this.receivedMb,
        totalMb: totalMb ?? this.totalMb,
        filePath: filePath ?? this.filePath,
        error: clearError ? null : (error ?? this.error),
        currentVersion: currentVersion ?? this.currentVersion,
        currentBuild: currentBuild ?? this.currentBuild,
        activeMirror: activeMirror ?? this.activeMirror,
        retryCount: retryCount ?? this.retryCount,
      );
}

/// 更新状态控制器。
class UpdateNotifier extends Notifier<UpdateState> {
  Dio? _dio;
  CancelToken? _cancel;

  @override
  UpdateState build() => const UpdateState();

  Dio get _dioInst =>
      _dio ??= Dio(BaseOptions(
        sendTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(minutes: 30),
      ));

  /// 当前更新源(持久化)。
  Future<String> sourceUrl() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString('oxy.updateSource') ?? kDefaultUpdateManifestUrl;
    } catch (_) {
      return kDefaultUpdateManifestUrl;
    }
  }

  Future<void> setSourceUrl(String url) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('oxy.updateSource', url.trim());
    } catch (_) {}
  }

  /// 并发探测候选线路,返回响应最快且 2xx 的 URL;全失败返回 null。
  Future<String?> _pickFastest(
    List<String> candidates, {
    required String label,
  }) async {
    final tried = <String>[];
    final completer = Completer<String?>();
    var settled = false;
    for (final url in candidates) {
      tried.add(url);
      _dioInst.head(url).then((resp) {
        if (!settled && resp.statusCode != null && resp.statusCode! < 400) {
          settled = true;
          if (!completer.isCompleted) completer.complete(url);
        }
      }).catchError((_) {});
    }
    // 探测窗口 6 秒;超时后取首个成功者,否则 null。
    Future<void>.delayed(const Duration(seconds: 6)).then((_) {
      if (!settled) {
        settled = true;
        if (!completer.isCompleted) completer.complete(null);
      }
    });
    final picked = await completer.future;
    if (picked == null) {
      state = state.copyWith(
          error: '$label 全部线路不可达(${tried.length} 条):请检查网络或更新源');
    }
    return picked;
  }

  /// 加载当前版本信息(页面打开时调用)。
  Future<void> loadCurrentVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      state = state.copyWith(
        currentVersion: info.version,
        currentBuild: int.tryParse(info.buildNumber) ?? 0,
      );
    } catch (_) {}
  }

  /// 检查更新(自动选最快清单镜像,失败自动换线重试)。
  Future<void> check({int attempt = 0}) async {
    state = state.copyWith(
        phase: UpdatePhase.checking,
        clearError: true,
        retryCount: attempt);
    final source = await sourceUrl();
    if (source.isEmpty) {
      state = state.copyWith(
          phase: UpdatePhase.error, error: '未配置更新源,请在下方填写清单地址');
      return;
    }
    try {
      // 每轮尝试把上一次失败最快的线路置后,依次探测。
      final candidates = UpdateMirrors.candidates(source);
      final fastest = await _pickFastest(candidates, label: '更新清单');
      if (fastest == null) {
        if (attempt < 2) {
          await Future<void>.delayed(Duration(seconds: 1 + attempt));
          return check(attempt: attempt + 1);
        }
        state = state.copyWith(
            phase: UpdatePhase.error,
            error: '清单检查失败:所有线路均不可达(已重试 3 次)');
        return;
      }
      state = state.copyWith(activeMirror: fastest);
      final resp = await _dioInst.get<String>(fastest);
      final json = jsonDecode(resp.data ?? '{}');
      final manifest =
          json is Map<String, dynamic> ? UpdateManifest.parse(json) : null;
      if (manifest == null) {
        state = state.copyWith(
            phase: UpdatePhase.error, error: '清单格式无效(缺少 url 字段)');
        return;
      }
      if (state.currentBuild == 0) await loadCurrentVersion();
      final newer = manifest.versionCode > state.currentBuild;
      state = state.copyWith(
        phase: newer ? UpdatePhase.available : UpdatePhase.upToDate,
        manifest: manifest,
        clearError: true,
      );
    } catch (e) {
      // 网络抖动/断网:自动换线路重试,最多 3 次。
      if (attempt < 2) {
        state = state.copyWith(
            error: '连接中断,正在自动重连(${(attempt + 1)}/3)…');
        await Future<void>.delayed(Duration(seconds: 1 + attempt));
        return check(attempt: attempt + 1);
      }
      state = state.copyWith(
          phase: UpdatePhase.error,
          error: '检查更新失败(已重试 3 次):$e');
    }
  }

  /// 从单条线路下载到 [target];返回 true 表示成功,sha256 通过。
  Future<bool> _downloadFrom(
    String url,
    File target,
    UpdateManifest manifest,
  ) async {
    final resp = await _dioInst.get<ResponseBody>(
      url,
      options: Options(responseType: ResponseType.stream),
      cancelToken: _cancel,
    );
    final total =
        int.tryParse(resp.headers.value('content-length') ?? '') ?? 0;
    final sink = target.openWrite();
    var received = 0;
    await for (final chunk in resp.data!.stream) {
      sink.add(chunk);
      received += chunk.length;
      state = state.copyWith(
        progress: total > 0 ? (received * 100 ~/ total).clamp(0, 100) : 0,
        receivedMb: received ~/ 1048576,
        totalMb: total ~/ 1048576,
      );
    }
    await sink.close();

    // SHA256 校验(不通过返回 false,由外层换线重试)。
    if (manifest.sha256.isNotEmpty) {
      final digest = sha256.convert(await target.readAsBytes()).toString();
      if (digest != manifest.sha256.toLowerCase()) {
        await target.delete();
        return false;
      }
    }
    return true;
  }

  /// 下载新版本 APK(自动选最快线路 + SHA 不匹配自动换线 + 断线重试)。
  Future<void> download({int attempt = 0}) async {
    final manifest = state.manifest;
    if (manifest == null) return;
    state = state.copyWith(
        phase: UpdatePhase.downloading,
        progress: 0,
        receivedMb: 0,
        totalMb: 0,
        retryCount: attempt,
        clearError: true);
    _cancel = CancelToken();
    try {
      final dir = await getTemporaryDirectory();
      final fileName =
          'oxygencode-${manifest.versionName}-${manifest.versionCode}.apk';
      final target = File('${dir.path}/$fileName');
      if (target.existsSync()) await target.delete();

      // 逐条线路尝试:下载 → SHA256 校验;某条线路文件损坏/缓存过期时
      // 自动换下一条,全部失败才报错。
      final candidates = UpdateMirrors.candidates(manifest.url);
      var okMirror = '';
      for (var i = 0; i < candidates.length; i++) {
        final url = candidates[i];
        state = state.copyWith(
            activeMirror: url,
            error: i == 0
                ? null
                : '线路 ${i + 1}/${candidates.length} 校验失败,正在换线…');
        try {
          if (await _downloadFrom(url, target, manifest)) {
            okMirror = url;
            break;
          }
        } catch (e) {
          if (target.existsSync()) await target.delete();
          if (i + 1 < candidates.length) continue;
          state = state.copyWith(
            phase: UpdatePhase.error,
            error: '线路 ${i + 1}/${candidates.length} 下载异常:$e',
          );
          return;
        }
      }
      if (okMirror.isEmpty) {
        state = state.copyWith(
          phase: UpdatePhase.error,
          error:
              '文件校验失败:所有 ${candidates.length} 条线路的 APK 哈希均不匹配,'
              '请更换更新源或稍后重试(可能是镜像缓存过期)。',
        );
        return;
      }
      state = state.copyWith(
        phase: UpdatePhase.ready,
        filePath: target.path,
        clearError: true,
      );
    } catch (e) {
      if (attempt < 2) {
        state = state.copyWith(
            error: '下载中断,正在自动换线重连(${(attempt + 1)}/3)…');
        await Future<void>.delayed(Duration(seconds: 1 + attempt));
        return download(attempt: attempt + 1);
      }
      state = state.copyWith(
          phase: UpdatePhase.error, error: '下载失败(已重试 3 次):$e');
    }
  }

  void cancelDownload() {
    _cancel?.cancel('用户取消');
    state = state.copyWith(phase: UpdatePhase.available, clearError: true);
  }

  /// 拉起系统安装器。
  Future<void> install() async {
    final path = state.filePath;
    if (path == null || !File(path).existsSync()) return;
    try {
      await OpenFilex.open(
        path,
        type: 'application/vnd.android.package-archive',
      );
    } catch (e) {
      state = state.copyWith(error: '无法启动安装器:$e');
    }
  }
}

final updateProvider =
    NotifierProvider<UpdateNotifier, UpdateState>(UpdateNotifier.new);

/// 默认更新源:GitHub Releases 最新版的版本清单(稳定 latest 链接;可在设置中更换)。
/// 走 releases/latest/download 自动重定向到最新 Release 的 update.json,
/// 域名含 github.com,自动启用 gh-proxy 等加速线路。
const String kDefaultUpdateManifestUrl =
    'https://github.com/mybasketballgames/oxygencode/releases/latest/download/update.json';
