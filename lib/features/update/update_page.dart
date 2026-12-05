import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/tokens.dart';
import 'update_service.dart';

/// 更新页:当前版本、检查更新、下载进度、安装、更新源配置。
class UpdatePage extends ConsumerStatefulWidget {
  const UpdatePage({super.key});

  @override
  ConsumerState<UpdatePage> createState() => _UpdatePageState();
}

class _UpdatePageState extends ConsumerState<UpdatePage> {
  final TextEditingController _sourceCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final updater = ref.read(updateProvider.notifier);
    await updater.loadCurrentVersion();
    _sourceCtrl.text = await updater.sourceUrl();
  }

  @override
  void dispose() {
    _sourceCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = OxyPalette.of(context);
    final st = ref.watch(updateProvider);
    final manifest = st.manifest;

    return Scaffold(
      appBar: AppBar(title: const Text('软件更新')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // 当前版本卡。
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: p.surface1,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: p.divider),
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: OxyColors.brand,
                  ),
                  alignment: Alignment.center,
                  child: const Text('O',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.w800)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('OxygenCode',
                          style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: p.textPrimary)),
                      Text(
                        '当前版本 ${st.currentVersion.isEmpty ? "…" : "v${st.currentVersion}"}'
                        '(${st.currentBuild})',
                        style: TextStyle(
                            fontSize: 12, color: p.textSecondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          if (st.activeMirror.isNotEmpty) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Icon(Icons.route, size: 14, color: p.textTertiary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '当前线路:${st.activeMirror}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10, color: p.textTertiary),
                  ),
                ),
              ],
            ),
          ],
          if (st.retryCount > 0) ...[
            const SizedBox(height: 6),
            Text('自动换线重试:${st.retryCount}/2',
                style: TextStyle(fontSize: 11, color: OxyColors.warning)),
          ],
          const SizedBox(height: 16),

          // 状态 / 操作区。
          if (st.phase == UpdatePhase.idle ||
              st.phase == UpdatePhase.upToDate ||
              st.phase == UpdatePhase.checking ||
              st.phase == UpdatePhase.available)
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: OxyColors.brand),
              icon: st.phase == UpdatePhase.checking
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.search),
              label: Text(st.phase == UpdatePhase.checking
                  ? '正在检查…'
                  : '检查更新'),
              onPressed:
                  st.phase == UpdatePhase.checking ? null : () => ref.read(updateProvider.notifier).check(),
            ),
          if (st.phase == UpdatePhase.upToDate) ...[
            const SizedBox(height: 12),
            Row(children: [
              Icon(Icons.check_circle_outline,
                  size: 16, color: OxyColors.success),
              const SizedBox(width: 8),
              Text('已是最新版本',
                  style: TextStyle(fontSize: 13, color: p.textSecondary)),
            ]),
          ],
          if (st.phase == UpdatePhase.available && manifest != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: p.surface1,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: OxyColors.success),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('新版本 v${manifest.versionName}(${manifest.versionCode})',
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: OxyColors.success)),
                  if (manifest.notes.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(manifest.notes,
                        style: TextStyle(
                            fontSize: 12, color: p.textSecondary)),
                  ],
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                        backgroundColor: OxyColors.brand),
                    icon: const Icon(Icons.download),
                    label: const Text('下载更新'),
                    onPressed: () =>
                        ref.read(updateProvider.notifier).download(),
                  ),
                ],
              ),
            ),
          ],
          if (st.phase == UpdatePhase.downloading) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: st.progress / 100,
              backgroundColor: p.surface2,
              color: OxyColors.brand,
            ),
            const SizedBox(height: 8),
            Text(
              '${st.progress}%  ${st.receivedMb}/${st.totalMb} MB',
              style: TextStyle(fontSize: 12, color: p.textSecondary),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              icon: const Icon(Icons.cancel_outlined, size: 16),
              label: const Text('取消下载'),
              onPressed: () => ref.read(updateProvider.notifier).cancelDownload(),
            ),
          ],
          if (st.phase == UpdatePhase.ready) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: p.surface1,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: OxyColors.success),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Icon(Icons.verified,
                        size: 16, color: OxyColors.success),
                    const SizedBox(width: 8),
                    Text('下载完成,已通过 SHA256 校验',
                        style: TextStyle(
                            fontSize: 13, color: p.textSecondary)),
                  ]),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                        backgroundColor: OxyColors.success),
                    icon: const Icon(Icons.system_update),
                    label: const Text('立即安装'),
                    onPressed: () =>
                        ref.read(updateProvider.notifier).install(),
                  ),
                ],
              ),
            ),
          ],
          if (st.error != null) ...[
            const SizedBox(height: 12),
            Text(st.error!,
                style: TextStyle(fontSize: 12, color: p.danger)),
          ],

          const SizedBox(height: 24),
          Text('更新源',
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: p.textPrimary)),
          const SizedBox(height: 4),
          Text(
            '指向版本清单 JSON 的 URL,内容含 versionName/versionCode/url/sha256/notes。'
            '可更换为你自己托管的地址(GitHub Releases、对象存储等)。',
            style: TextStyle(fontSize: 11, color: p.textTertiary),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _sourceCtrl,
            keyboardType: TextInputType.url,
            maxLines: 3,
            minLines: 1,
            decoration: const InputDecoration(hintText: 'https://…/update.json'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            icon: const Icon(Icons.save_outlined, size: 16),
            label: const Text('保存更新源'),
            onPressed: () async {
              await ref
                  .read(updateProvider.notifier)
                  .setSourceUrl(_sourceCtrl.text);
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('更新源已保存')),
              );
            },
          ),
        ],
      ),
    );
  }
}
