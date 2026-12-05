import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../agent/permissions.dart';
import '../../design/tokens.dart';
import '../chat/chat_controller.dart';

/// 权限设置页:默认权限模式 + Bash 放行前缀。
class PermissionSettingsPage extends ConsumerStatefulWidget {
  const PermissionSettingsPage({super.key});

  @override
  ConsumerState<PermissionSettingsPage> createState() =>
      _PermissionSettingsPageState();
}

class _PermissionSettingsPageState
    extends ConsumerState<PermissionSettingsPage> {
  final TextEditingController _prefixCtrl = TextEditingController();

  @override
  void dispose() {
    _prefixCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = OxyPalette.of(context);
    final mode = ref.watch(permissionModeProvider);
    final prefixes = ref.watch(allowedPrefixesProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('权限设置')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('默认权限模式',
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: p.textPrimary)),
          const SizedBox(height: 4),
          Text(
            '决定工具执行前是否需要逐次确认;计划模式胶囊仍可在对话中临时切换。',
            style: TextStyle(fontSize: 11, color: p.textTertiary),
          ),
          const SizedBox(height: 10),
          // RadioGroup 管理 groupValue/onChanged(替代已弃用的 RadioListTile 参数)。
          RadioGroup<PermissionMode>(
            groupValue: mode,
            onChanged: (v) {
              if (v != null) {
                ref.read(permissionModeProvider.notifier).set(v);
              }
            },
            child: Column(
              children: [
                for (final m in const [
                  PermissionMode.defaultMode,
                  PermissionMode.acceptEdits,
                  PermissionMode.bypassPermissions,
                ])
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      color: p.surface1,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: mode == m ? p.brand : p.divider,
                        width: mode == m ? 1.5 : 1,
                      ),
                    ),
                    child: RadioListTile<PermissionMode>(
                      value: m,
                      title: Text(m.label,
                          style: TextStyle(
                              fontSize: 14,
                              color: m == PermissionMode.bypassPermissions
                                  ? p.danger
                                  : p.textPrimary)),
                      subtitle: Text(_modeDesc(m),
                          style: TextStyle(
                              fontSize: 11, color: p.textTertiary)),
                    ),
                  ),
              ],
            ),
          ),
          if (mode == PermissionMode.bypassPermissions)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: p.warning.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(Icons.warning_amber_outlined,
                      size: 16, color: p.warning),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '跳过确认模式下 AI 可不经询问执行写文件与命令,请注意风险。',
                      style:
                          TextStyle(fontSize: 11, color: p.warning),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 16),
          Text('Bash 放行前缀',
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: p.textPrimary)),
          const SizedBox(height: 4),
          Text(
            '以这些前缀开头的命令将跳过确认直接执行(如 "npm run"、@"git push" 需谨慎)。模式匹配:精确命令或前缀加 *。',
            style: TextStyle(fontSize: 11, color: p.textTertiary),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _prefixCtrl,
                  decoration: const InputDecoration(
                    hintText: '如 npm run 或 git fetch *',
                  ),
                  onSubmitted: (_) => _add(),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                onPressed: _add,
                icon: const Icon(Icons.add),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (prefixes.isEmpty)
            Text('暂无自定义前缀',
                style: TextStyle(fontSize: 12, color: p.textTertiary))
          else
            ...prefixes.map(
              (prefix) => Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: p.surface1,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: p.divider),
                ),
                child: Row(
                  children: [
                    Icon(Icons.check_circle_outline,
                        size: 14, color: OxyColors.success),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(prefix,
                          style: TextStyle(
                              fontSize: 13,
                              fontFamily: 'monospace',
                              color: p.textPrimary)),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: Icon(Icons.close,
                          size: 16, color: p.textTertiary),
                      onPressed: () => ref
                          .read(allowedPrefixesProvider.notifier)
                          .remove(prefix),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 16),
          Text(
            '说明:只读工具(Read/Glob/Grep/WebFetch/Task*)始终免确认;'
            '编辑与命令在默认模式下逐次确认,确认时可选择「本次会话允许」。',
            style: TextStyle(
                fontSize: 11, height: 1.6, color: p.textTertiary),
          ),
        ],
      ),
    );
  }

  void _add() {
    final v = _prefixCtrl.text.trim();
    if (v.isEmpty) return;
    ref.read(allowedPrefixesProvider.notifier).add(v);
    _prefixCtrl.clear();
  }

  static String _modeDesc(PermissionMode m) => switch (m) {
        PermissionMode.defaultMode =>
          '写文件与命令逐次弹窗确认,可勾选本会话不再询问',
        PermissionMode.acceptEdits => '自动接受文件编辑;命令仍需确认',
        PermissionMode.bypassPermissions => '全部跳过确认(高风险)',
        _ => '',
      };
}
