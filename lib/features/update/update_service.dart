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

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  });

  final UpdatePhase phase;
  final UpdateManifest? manifest;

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

  /// 检查更新。
  Future<void> check() async {
    state = state.copyWith(phase: UpdatePhase.checking, clearError: true);
    final url = await sourceUrl();
    if (url.isEmpty) {
      state = state.copyWith(
          phase: UpdatePhase.error, error: '未配置更新源,请在下方填写清单地址');
      return;
    }
    try {
      final resp = await _dioInst.get<String>(url);
      final json =
          jsonDecode(resp.data ?? '{}');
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
      state = state.copyWith(
          phase: UpdatePhase.error, error: '检查更新失败:$e');
    }
  }

  /// 下载新版本 APK(带进度与 SHA256 校验)。
  Future<void> download() async {
    final manifest = state.manifest;
    if (manifest == null) return;
    state = state.copyWith(
        phase: UpdatePhase.downloading,
        progress: 0,
        receivedMb: 0,
        totalMb: 0,
        clearError: true);
    _cancel = CancelToken();
    try {
      final dir = await getTemporaryDirectory();
      final fileName =
          'oxygencode-${manifest.versionName}-${manifest.versionCode}.apk';
      final target = File('${dir.path}/$fileName');
      if (target.existsSync()) await target.delete();

      final resp = await _dioInst.get<ResponseBody>(
        manifest.url,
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

      // SHA256 校验。
      if (manifest.sha256.isNotEmpty) {
        final digest =
            sha256.convert(await target.readAsBytes()).toString();
        if (digest != manifest.sha256.toLowerCase()) {
          await target.delete();
          state = state.copyWith(
            phase: UpdatePhase.error,
            error: '文件校验失败(SHA256 不匹配),已删除下载文件。请重试或更换更新源。',
          );
          return;
        }
      }
      state = state.copyWith(
          phase: UpdatePhase.ready, filePath: target.path);
    } catch (e) {
      state = state.copyWith(phase: UpdatePhase.error, error: '下载失败:$e');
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

/// 默认更新源:GitHub Releases 发布清单(稳定 latest 链接;可在设置中更换)。
const String kDefaultUpdateManifestUrl =
    'https://github.com/mybasketballgames/oxygencode-release/releases/latest/download/updates.json';
