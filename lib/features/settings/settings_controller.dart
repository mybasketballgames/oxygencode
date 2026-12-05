/// 设置页状态管理:供应商配置列表与激活项(Riverpod)。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../llm/provider_config.dart';

/// 存储仓库单例。
final providerStoreProvider =
    Provider<ProviderStore>((ref) => ProviderStore(const FlutterSecureStorage()));

/// 供应商配置列表Notifier(懒加载本地存储)。
class ProviderConfigList extends Notifier<List<ProviderConfig>> {
  bool _loaded = false;

  @override
  List<ProviderConfig> build() {
    if (!_loaded) {
      _loaded = true;
      _load();
    }
    return const [];
  }

  Future<void> _load() async {
    try {
      final state0 = await ref.read(providerStoreProvider).load();
      if (state0.configs.isNotEmpty) {
        state = state0.configs;
        // 保证激活项指向存在的配置。
        final active = ref.read(activeConfigIdProvider);
        if (active == null || !state0.configs.any((c) => c.id == active)) {
          ref
              .read(activeConfigIdProvider.notifier)
              .set(state0.activeId ?? state0.configs.first.id);
        }
      }
    } catch (_) {
      // 平台通道不可用(如测试环境)或存储损坏时保持空列表。
    }
  }

  Future<void> add(ProviderConfig config) async {
    state = [...state, config];
    await _persist();
    ref.read(activeConfigIdProvider.notifier).set(config.id);
  }

  Future<void> update(ProviderConfig config) async {
    state = [
      for (final c in state) if (c.id == config.id) config else c,
    ];
    await _persist();
  }

  Future<void> remove(String id) async {
    state = state.where((c) => c.id != id).toList();
    final active = ref.read(activeConfigIdProvider);
    if (active == id) {
      ref.read(activeConfigIdProvider.notifier).set(state.isEmpty ? null : state.first.id);
    }
    await _persist();
  }

  Future<void> _persist() async {
    final store = ref.read(providerStoreProvider);
    await store.save(ProviderState(
      configs: state,
      activeId: ref.read(activeConfigIdProvider),
    ));
  }
}

/// 当前激活配置 ID。
class ActiveConfigId extends Notifier<String?> {
  bool _loaded = false;

  @override
  String? build() {
    if (!_loaded) {
      _loaded = true;
      _load();
    }
    return null;
  }

  Future<void> _load() async {
    try {
      state = (await ref.read(providerStoreProvider).load()).activeId;
    } catch (_) {
      // 平台通道不可用(如测试环境)时保持 null。
    }
  }

  Future<void> set(String? id) async {
    state = id;
    final store = ref.read(providerStoreProvider);
    await store.save(ProviderState(
      configs: ref.read(providerConfigListProvider),
      activeId: id,
    ));
  }
}

final providerConfigListProvider =
    NotifierProvider<ProviderConfigList, List<ProviderConfig>>(
        ProviderConfigList.new);

final activeConfigIdProvider =
    NotifierProvider<ActiveConfigId, String?>(ActiveConfigId.new);

/// 当前激活的供应商配置(无配置时为 null)。
final activeConfigProvider = Provider<ProviderConfig?>((ref) {
  final configs = ref.watch(providerConfigListProvider);
  final id = ref.watch(activeConfigIdProvider);
  if (id == null) return null;
  for (final c in configs) {
    if (c.id == id) return c;
  }
  return null;
});
