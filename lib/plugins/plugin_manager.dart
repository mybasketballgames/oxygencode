/// 插件系统:GitHub oxy-* 仓库发现、安装与扩展点应用。
///
/// 仓库规范:根目录放置 `oxygen-plugin.json`(兼容旧名 `oxygencode-plugin.json`):
/// ```json
/// {
///   "id": "oxy-example",
///   "name": "示例插件",
///   "version": "1.0.0",
///   "description": "…",
///   "author": "…",
///   "extensionPoints": {
///     "brandColor": "#FF5722",
///     "greeting": "今天写点什么?",
///     "promptAdditions": "遵循团队的 ADR 规范…",
///     "providers": [{"id": "x","name":"X","protocol":"openaiCompatible","baseUrl":"…","region":"domestic"}],
///     "commands": [{"name": "review", "template": "请审查 $ARGUMENTS 的改动"}],
///     "tools": [{"name": "lint", "description": "运行 lint", "script": "scripts/lint.sh",
///                "parameters": {"type":"object","properties":{}}}]
///   }
/// }
/// ```
/// 安全:安装时展示全部扩展点与权限,用户确认后生效;脚本工具经 Linux 环境
/// 执行,不触碰 API Key。
library;

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart' show Color;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../agent/tool_registry.dart';
import '../agent/tools/tool.dart';
import '../agent/prompt_pack.dart';
import '../design/tokens.dart';
import '../llm/provider_catalog.dart';

/// 插件清单。
class PluginManifest {
  PluginManifest({
    required this.id,
    required this.name,
    required this.version,
    this.description = '',
    this.author = '',
    this.extensionPoints = const {},
  });

  final String id;
  final String name;
  final String version;
  final String description;
  final String author;

  /// 原始扩展点声明。
  final Map<String, dynamic> extensionPoints;

  static PluginManifest? parse(Map<String, dynamic> json) {
    final id = json['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    return PluginManifest(
      id: id,
      name: json['name']?.toString() ?? id,
      version: json['version']?.toString() ?? '0.0.0',
      description: json['description']?.toString() ?? '',
      author: json['author']?.toString() ?? '',
      extensionPoints:
          (json['extensionPoints'] as Map?) == null
              ? {}
              : Map<String, dynamic>.from(json['extensionPoints'] as Map),
    );
  }

  int? get brandColor {
    final v = extensionPoints['brandColor']?.toString();
    if (v == null || v.isEmpty) return null;
    final hex = v.replaceFirst('#', '');
    final value = int.tryParse(hex, radix: 16);
    return value == null ? null : 0xFF000000 | value;
  }

  String? get greeting => extensionPoints['greeting']?.toString();

  String? get promptAdditions => extensionPoints['promptAdditions']?.toString();

  List<Map<String, dynamic>> get commands => [
        for (final c in (extensionPoints['commands'] as List?) ?? const [])
          if (c is Map) Map<String, dynamic>.from(c),
      ];

  List<Map<String, dynamic>> get tools => [
        for (final t in (extensionPoints['tools'] as List?) ?? const [])
          if (t is Map) Map<String, dynamic>.from(t),
      ];

  List<ProviderTemplate> get providers => [
        for (final pr in (extensionPoints['providers'] as List?) ?? const [])
          if (pr is Map)
            ProviderTemplate(
              id: pr['id']?.toString() ?? '',
              name: pr['name']?.toString() ?? '',
              protocol: ProviderProtocol.values.firstWhere(
                (e) => e.name == (pr['protocol']?.toString() ?? ''),
                orElse: () => ProviderProtocol.openaiCompatible,
              ),
              baseUrl: pr['baseUrl']?.toString() ?? '',
              region: (pr['region']?.toString() == 'international')
                  ? ProviderRegion.international
                  : ProviderRegion.domestic,
              note: '插件:$id',
            ),
      ];
}

/// GitHub 搜索结果条目。
class RepoHit {
  const RepoHit({
    required this.fullName,
    required this.description,
    required this.stars,
    required this.defaultBranch,
  });
  final String fullName;
  final String description;
  final int stars;
  final String defaultBranch;
}

/// 已安装插件(清单 + 本地目录)。
class InstalledPlugin {
  InstalledPlugin({required this.manifest, required this.dir});
  final PluginManifest manifest;
  final Directory dir;
}

/// 插件脚本工具(经 Linux 环境执行)。
class PluginScriptTool extends Tool {
  PluginScriptTool({
    required this.pluginId,
    required this.spec,
    required this.scriptPath,
  });

  final String pluginId;
  final Map<String, dynamic> spec;
  final String scriptPath;

  @override
  String get name => 'oxy_${pluginId}_${spec['name']}';

  @override
  String get description => '[插件:$pluginId] ${spec['description'] ?? spec['name']}';

  @override
  Map<String, dynamic> get parameters {
    final s = spec['parameters'];
    return s is Map<String, dynamic> ? s : Schemas.object(properties: {});
  }

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> args,
    AgentServices services,
  ) async {
    final shell = services.shell;
    final result = await shell.run(
      'sh $scriptPath',
      timeout: const Duration(minutes: 10),
    );
    return ToolResult(
      result.output,
      isError: result.exitCode != 0,
    );
  }
}

/// 插件管理器。
class PluginManager {
  PluginManager._();

  static final PluginManager instance = PluginManager._();

  static const _ghSearchUrl = 'https://api.github.com/search/repositories';

  Dio? _dio;
  final List<InstalledPlugin> _installed = [];
  bool _loaded = false;
  bool _packSynced = false;

  /// 运行时扩展覆盖(写入 OxyThemeOverrides,UI 层读取)。
  int? get brandColorOverride => OxyThemeOverrides.brandColor;

  String? get greetingOverride => OxyThemeOverrides.greeting;

  /// 插件提供的自定义命令(斜杠)。
  final Map<String, String> customCommands = {};

  /// 插件提供的供应商模板。
  final List<ProviderTemplate> providerTemplates = [];

  /// 插件根目录。
  Future<String> pluginsRoot() async {
    String base;
    try {
      base = (await getApplicationDocumentsDirectory()).path;
    } catch (_) {
      base = Directory.systemTemp.path;
    }
    return p.join(base, 'workspace', '.oxygencode', 'plugins');
  }

  /// 插件清单文件名:优先新规范 `oxygen-plugin.json`,
  /// 兼容旧的 `oxygencode-plugin.json`。
  static const _manifestNames = [
    'oxygen-plugin.json',
    'oxygencode-plugin.json',
  ];

  /// 在目录中定位插件清单文件(两种命名都识别)。
  File? _manifestFileIn(String dirPath) {
    for (final n in _manifestNames) {
      final f = File(p.join(dirPath, n));
      if (f.existsSync()) return f;
    }
    return null;
  }

  /// 加载已安装插件并应用扩展点(应用启动时调用一次)。
  Future<void> loadInstalled() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final root = await pluginsRoot();
      final dir = Directory(root);
      if (!dir.existsSync()) return;
      for (final sub in dir.listSync().whereType<Directory>()) {
        final mf = _manifestFileIn(sub.path);
        if (mf == null) continue;
        try {
          final manifest = PluginManifest.parse(
            Map<String, dynamic>.from(jsonDecode(mf.readAsStringSync()) as Map),
          );
          if (manifest == null) continue;
          _installed.add(InstalledPlugin(manifest: manifest, dir: sub));
        } catch (_) {}
      }
      _applyExtensions();
    } catch (_) {}
    // 插件携带的提示词同步进提示词包。
    try {
      await syncPromptPack();
    } catch (_) {}
  }

  /// 把已安装插件携带的提示词导入提示词包:
  /// - `prompts/*.md` 全量导入(命名 `<插件id>-<文件名>`);
  /// - 清单里的 commands 模板各生成一份提示词文件。
  /// 全部按「按需注入」勾选(仅索引,不占常驻上下文)。幂等,可重复调用。
  Future<int> syncPromptPack({bool force = false}) async {
    if (_packSynced && !force) return 0;
    _packSynced = true;
    final pack = PromptPackService.instance;
    final selected = [...await pack.selectedNames()];
    final selSet = selected.toSet();
    var changed = false;
    var count = 0;
    Future<void> put(String name, String content) async {
      final isNew = await pack.writeContent(name, content);
      if (!selSet.contains(name)) {
        selSet.add(name);
        changed = true;
      }
      if (isNew) changed = true;
      count++;
    }

    for (final pl in _installed) {
      final id = pl.manifest.id;
      // prompts/*.md
      final promptsDir = Directory(p.join(pl.dir.path, 'prompts'));
      if (promptsDir.existsSync()) {
        for (final f in promptsDir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.toLowerCase().endsWith('.md'))) {
          try {
            await put('$id-${p.basename(f.path)}', f.readAsStringSync());
          } catch (_) {}
        }
      }
      // commands 模板 → 提示词文件。
      for (final c in pl.manifest.commands) {
        final name = c['name']?.toString();
        final template = c['template']?.toString();
        if (name != null && template != null && template.isNotEmpty) {
          await put('$id-command-$name.md',
              '<!--\nname: "插件命令 $name"\ndescription: "插件 $id 的斜杠命令模板"\n-->\n$template');
        }
      }
    }
    if (changed) await pack.setSelected(selSet.toList());
    return count;
  }

  /// 应用扩展点(主题覆盖、问候语、提示词附加、命令、供应商)。
  void _applyExtensions() {
    for (final plugin in _installed) {
      final m = plugin.manifest;
      OxyThemeOverrides.brandColor ??= m.brandColor;
      OxyThemeOverrides.greeting ??= m.greeting;
      if (m.promptAdditions != null && m.promptAdditions!.isNotEmpty) {
        OxyThemeOverrides.promptAdditions
          ..writeln()
          ..writeln(m.promptAdditions);
      }
      for (final c in m.commands) {
        final name = c['name']?.toString();
        final template = c['template']?.toString();
        if (name != null && template != null) {
          customCommands[name] = template;
        }
      }
      providerTemplates.addAll(m.providers);
    }
  }

  /// 注册插件脚本工具到注册表(Linux 环境就绪后调用)。
  int registerScriptTools(ToolRegistry registry) {
    var count = 0;
    for (final plugin in _installed) {
      for (final t in plugin.manifest.tools) {
        final name = t['name']?.toString() ?? '';
        final script = t['script']?.toString() ?? '';
        if (name.isEmpty || script.isEmpty) continue;
        final path = p.join(plugin.dir.path, script);
        if (!File(path).existsSync()) continue;
        final ok = registry.register(PluginScriptTool(
          pluginId: plugin.manifest.id,
          spec: t,
          scriptPath: path,
        ));
        if (ok) count++;
      }
    }
    return count;
  }

  /// GitHub 搜索 oxy- 前缀仓库。
  Future<List<RepoHit>> search(String query) async {
    _dio ??= Dio(BaseOptions(
      sendTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 30),
    ));
    final q = query.isEmpty ? 'oxy- in:name' : 'oxy- in:name $query';
    final resp = await _dio!.get<Map<String, dynamic>>(
      _ghSearchUrl,
      queryParameters: {'q': q, 'sort': 'updated', 'per_page': 20},
      options: Options(headers: {
        'User-Agent': 'oxygencode/1.0',
        'Accept': 'application/vnd.github+json',
      }),
    );
    final items = resp.data?['items'] as List? ?? const [];
    return [
      for (final it in items.whereType<Map>())
        RepoHit(
          fullName: it['full_name']?.toString() ?? '',
          description: it['description']?.toString() ?? '',
          stars: (it['stargazers_count'] as int?) ?? 0,
          defaultBranch: it['default_branch']?.toString() ?? 'main',
        ),
    ];
  }

  /// 获取远端仓库的插件清单(安装前预览;先后尝试两种清单命名)。
  Future<PluginManifest?> fetchManifest(String fullName, String branch) async {
    _dio ??= Dio();
    for (final name in _manifestNames) {
      final url =
          'https://raw.githubusercontent.com/$fullName/$branch/$name';
      try {
        final resp = await _dio!.get<String>(url,
            options: Options(headers: {'User-Agent': 'oxygencode/1.0'}));
        final manifest = PluginManifest.parse(
          Map<String, dynamic>.from(jsonDecode(resp.data ?? '{}') as Map),
        );
        if (manifest != null) return manifest;
      } catch (_) {}
    }
    return null;
  }

  /// 安装:下载 zipball → 解压 → 写入 `plugins/<id>/`。
  Future<void> install(RepoHit repo) async {
    _dio ??= Dio(BaseOptions(
      receiveTimeout: const Duration(minutes: 10),
    ));
    final url =
        'https://api.github.com/repos/${repo.fullName}/zipball/${repo.defaultBranch}';
    final resp = await _dio!.get<List<int>>(
      url,
      options: Options(responseType: ResponseType.bytes),
    );
    final archive = ZipDecoder().decodeBytes(resp.data ?? const []);
    final root = await pluginsRoot();
    final target = Directory(p.join(root, repo.fullName.split('/').last));
    if (target.existsSync()) {
      await target.delete(recursive: true);
    }
    await target.create(recursive: true);
    for (final file in archive.files) {
      // zipball 有顶层目录前缀,剥离一层。
      final parts = file.name.split('/');
      if (parts.length <= 1) continue;
      final rel = parts.sublist(1).join('/');
      if (rel.isEmpty) continue;
      final outPath = p.join(target.path, rel);
      if (file.isFile) {
        final out = File(outPath);
        await out.create(recursive: true);
        await out.writeAsBytes(file.content as List<int>);
      } else {
        await Directory(outPath).create(recursive: true);
      }
    }
    // 校验清单存在(兼容 oxygen-plugin.json / oxygencode-plugin.json)。
    final mf = _manifestFileIn(target.path);
    if (mf == null) {
      await target.delete(recursive: true);
      throw Exception('仓库缺少 oxygen-plugin.json(或旧名 oxygencode-plugin.json),'
          '不是有效的 OxygenCode 插件');
    }
    _loaded = false;
    await loadInstalled();
    // 新装插件提示词立即同步进提示词包。
    await syncPromptPack(force: true);
  }

  /// 已安装列表。
  List<InstalledPlugin> get installed => List.unmodifiable(_installed);

  /// 卸载并回滚扩展点(简单实现:清空全部覆盖并重新加载)。
  Future<void> uninstall(String id) async {
    final root = await pluginsRoot();
    final dir = Directory(p.join(root, id));
    if (dir.existsSync()) {
      await dir.delete(recursive: true);
    }
    _installed.removeWhere((pl) => pl.manifest.id == id);
    // 清理该插件导入进提示词包的文件。
    try {
      await PromptPackService.instance.removeByPrefix('$id-');
    } catch (_) {}
    _resetOverrides();
    _applyExtensions();
  }

  void _resetOverrides() {
    OxyThemeOverrides.brandColor = null;
    OxyThemeOverrides.greeting = null;
    OxyThemeOverrides.promptAdditions.clear();
    customCommands.clear();
    providerTemplates.clear();
    _applyExtensions();
  }
}

/// 供 UI 获取生效的品牌色(插件覆盖 > 默认)。
Color effectiveBrandColor() => OxyThemeOverrides.brand;

/// 供首页获取问候语(插件覆盖 > 默认)。
String? effectiveGreeting() => OxyThemeOverrides.greeting;
