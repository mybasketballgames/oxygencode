/// 供应商配置模型与本地安全存储。
///
/// 配置(含 API Key)整体存放在 flutter_secure_storage(Android Keystore
/// 加密),不落明文偏好文件。详见 docs/REQUIREMENTS.md FR-4 / FR-8。
library;

import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'provider_catalog.dart';

/// 单个供应商接入配置。
class ProviderConfig {
  ProviderConfig({
    required this.id,
    required this.name,
    required this.protocol,
    required this.baseUrl,
    required this.apiKey,
    required this.model,
    this.enableImageInput = true,
  });

  final String id;
  final String name;
  final ProviderProtocol protocol;
  final String baseUrl;
  final String apiKey;

  /// 本次配置使用的模型标识。
  final String model;

  /// 是否向该模型发送原生图片内容块(关闭后只发送文本/PDF)。
  final bool enableImageInput;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'protocol': protocol.name,
    'baseUrl': baseUrl,
    'apiKey': apiKey,
    'model': model,
    'enableImageInput': enableImageInput,
  };

  factory ProviderConfig.fromJson(Map<String, dynamic> json) => ProviderConfig(
    id: json['id'] as String,
    name: json['name'] as String? ?? '',
    protocol: ProviderProtocol.values.byName(
      json['protocol'] as String? ?? 'openaiCompatible',
    ),
    baseUrl: json['baseUrl'] as String? ?? '',
    apiKey: json['apiKey'] as String? ?? '',
    model: json['model'] as String? ?? '',
    enableImageInput: json['enableImageInput'] as bool? ?? true,
  );

  ProviderConfig copyWith({
    String? name,
    ProviderProtocol? protocol,
    String? baseUrl,
    String? apiKey,
    String? model,
    bool? enableImageInput,
  }) => ProviderConfig(
    id: id,
    name: name ?? this.name,
    protocol: protocol ?? this.protocol,
    baseUrl: baseUrl ?? this.baseUrl,
    apiKey: apiKey ?? this.apiKey,
    model: model ?? this.model,
    enableImageInput: enableImageInput ?? this.enableImageInput,
  );
}

/// 全部供应商配置 + 当前激活项。
class ProviderState {
  const ProviderState({this.configs = const [], this.activeId});

  final List<ProviderConfig> configs;
  final String? activeId;

  Map<String, dynamic> toJson() => {
    'configs': configs.map((c) => c.toJson()).toList(),
    'activeId': activeId,
  };

  factory ProviderState.fromJson(Map<String, dynamic> json) => ProviderState(
    configs: (json['configs'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map((m) => ProviderConfig.fromJson(Map<String, dynamic>.from(m)))
        .toList(),
    activeId: json['activeId'] as String?,
  );
}

/// 基于 flutter_secure_storage 的持久化仓库。
class ProviderStore {
  ProviderStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  static const String _storageKey = 'oxy.provider_state.v1';

  final FlutterSecureStorage _storage;

  Future<ProviderState> load() async {
    final raw = await _storage.read(key: _storageKey);
    if (raw == null || raw.isEmpty) return const ProviderState();
    try {
      return ProviderState.fromJson(
        Map<String, dynamic>.from((await _ensureJson(raw)) as Map),
      );
    } catch (_) {
      return const ProviderState();
    }
  }

  Future<Object?> _ensureJson(String raw) async => jsonDecode(raw);

  Future<void> save(ProviderState state) async {
    await _storage.write(key: _storageKey, value: jsonEncode(state.toJson()));
  }
}
