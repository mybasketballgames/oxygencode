import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../agent/prompt_presets.dart';
import '../../app.dart';
import '../../design/tokens.dart';
import '../../llm/llm_gateway.dart';
import '../../llm/provider_catalog.dart';
import '../../llm/provider_config.dart';
import '../chat/chat_controller.dart';
import '../plugins/plugins_page.dart';
import '../terminal/terminal_page.dart';
import '../update/update_page.dart';
import 'env_page.dart';
import 'permission_settings_page.dart';
import 'prompt_pack_page.dart';
import 'settings_controller.dart';
import 'workspace_files_page.dart';

/// 设置页:外观 / Linux 环境 / 终端 / 插件 / 模型供应商 / 数据 / 关于。
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final configs = ref.watch(providerConfigListProvider);
    final activeId = ref.watch(activeConfigIdProvider);
    final themeMode = ref.watch(themeModeProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: OxyColors.brand,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('添加供应商'),
        onPressed: () => _pickTemplate(context, ref),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: [
          _SectionTitle('外观'),
          _ThemeModeCard(mode: themeMode, p: OxyPalette.of(context)),
          const SizedBox(height: 8),
          _SectionTitle('环境'),
          _NavTile(
            icon: Icons.cloud_download_outlined,
            title: 'Linux 环境 (Ubuntu)',
            subtitle: 'proot 安装、运行时管理(Node/Python/Rust/Go/JDK)',
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const LinuxEnvPage()),
            ),
          ),
          _NavTile(
            icon: Icons.terminal,
            title: '终端',
            subtitle: '全屏 Ubuntu 终端',
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const TerminalPage()),
            ),
          ),
          _NavTile(
            icon: Icons.extension,
            title: '插件',
            subtitle: 'GitHub oxy-* 仓库:换肤、加工具、加命令',
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const PluginsPage()),
            ),
          ),
          _NavTile(
            icon: Icons.shield_outlined,
            title: '权限',
            subtitle: '默认权限模式、Bash 放行前缀',
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const PermissionSettingsPage()),
            ),
          ),
          _NavTile(
            icon: Icons.folder_special_outlined,
            title: '工作区',
            subtitle: '浏览全部文件夹与文件;新建/切换工作区',
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const WorkspaceFilesPage()),
            ),
          ),
          const SizedBox(height: 8),
          _SectionTitle('模型供应商'),
          if (configs.isEmpty)
            const _EmptyState()
          else ...[
            for (final c in configs)
              _ConfigCard(config: c, isActive: c.id == activeId),
          ],
          const SizedBox(height: 8),
          _SectionTitle('数据与关于'),
          _NavTile(
            icon: Icons.ios_share,
            title: '导出当前会话',
            subtitle: '保存为 Markdown 到应用导出目录',
            onTap: () async {
              final path = await ref
                  .read(chatControllerProvider.notifier)
                  .exportCurrent();
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(path == null ? '当前会话为空或导出失败' : '已导出到:$path'),
                ),
              );
            },
          ),
          _NavTile(
            icon: Icons.system_update,
            title: '软件更新',
            subtitle: '检查新版本、下载并安装(校验 SHA256)',
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const UpdatePage()),
            ),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.auto_awesome_outlined),
            title: const Text('AI 自动拟标题'),
            subtitle: const Text('首轮对话后自动生成不超过 16 字的会话标题'),
            value: ref.watch(autoTitleEnabledProvider),
            onChanged: (v) =>
                ref.read(autoTitleEnabledProvider.notifier).set(v),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.unfold_more),
            title: const Text('默认展开工具详情'),
            subtitle: const Text('关闭时工具调用行默认折叠,点击可展开'),
            value: ref.watch(toolDetailExpandProvider),
            onChanged: (v) =>
                ref.read(toolDetailExpandProvider.notifier).set(v),
          ),
          _NavTile(
            icon: Icons.tune,
            title: '提示词风格',
            subtitle: '当前:${ref.watch(promptStyleProvider).label} · 查看十类框架',
            onTap: () => _showPromptStyleSheet(context, ref),
          ),
          _NavTile(
            icon: Icons.library_books,
            title: '提示词包',
            subtitle: '导入外部 .md 提示词并勾选注入系统提示',
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const PromptPackPage()),
            ),
          ),
          FutureBuilder<PackageInfo>(
            future: PackageInfo.fromPlatform(),
            builder: (context, snap) {
              final v = snap.data;
              final label = v == null
                  ? '1.2.2(5)'
                  : '${v.version}(${v.buildNumber})';
              return _NavTile(
                icon: Icons.info_outline,
                title: '关于 OxygenCode',
                subtitle: '版本 $label · 开源许可',
                onTap: () => showAboutDialog(
                  context: context,
                  applicationName: 'OxygenCode',
                  applicationVersion: label,
                  applicationLegalese:
                      '手机端 AI 编程智能体客户端。\nDeepSeek 风格 UI 仅作风格参考,无商标关联;\n内置开源组件的许可声明见「查看开源许可」。',
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _pickTemplate(BuildContext context, WidgetRef ref) async {
    final template = await showModalBottomSheet<ProviderTemplate>(
      context: context,
      isScrollControlled: true,
      builder: (context) => const _TemplateSheet(),
    );
    if (template == null || !context.mounted) return;
    await showProviderEditor(
      context,
      ref,
      initial: ProviderConfig(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        name: template.name,
        protocol: template.protocol,
        baseUrl: template.baseUrl,
        apiKey: '',
        model: '',
      ),
      isNew: true,
    );
  }
}

/// 供应商配置编辑表单(新增与编辑共用)。
Future<void> showProviderEditor(
  BuildContext context,
  WidgetRef ref, {
  required ProviderConfig initial,
  required bool isNew,
}) async {
  final p = OxyPalette.of(context);
  final nameCtrl = TextEditingController(text: initial.name);
  final urlCtrl = TextEditingController(text: initial.baseUrl);
  final keyCtrl = TextEditingController(text: initial.apiKey);
  final modelCtrl = TextEditingController(text: initial.model);

  final saved = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: p.canvas,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(
        isNew ? '配置供应商' : '编辑配置',
        style: TextStyle(color: p.textPrimary, fontSize: 18),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '协议:${initial.protocol.label}',
              style: TextStyle(fontSize: 12, color: p.textSecondary),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(hintText: '名称'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: urlCtrl,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(hintText: 'BaseURL'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: keyCtrl,
              obscureText: true,
              decoration: const InputDecoration(hintText: 'API Key(本地加密存储)'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: modelCtrl,
              decoration: const InputDecoration(hintText: '模型,如 deepseek-chat'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('取消'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: OxyColors.brand),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('保存'),
        ),
      ],
    ),
  );

  if (saved == true) {
    final updated = initial.copyWith(
      name: nameCtrl.text.trim(),
      baseUrl: urlCtrl.text.trim(),
      apiKey: keyCtrl.text.trim(),
      model: modelCtrl.text.trim(),
    );
    if (isNew) {
      await ref.read(providerConfigListProvider.notifier).add(updated);
    } else {
      await ref.read(providerConfigListProvider.notifier).update(updated);
    }
  }
}

/// 主题模式选择卡(纵排 + Wrap,避免小屏溢出)。
class _ThemeModeCard extends StatelessWidget {
  const _ThemeModeCard({required this.mode, required this.p});

  final ThemeMode mode;
  final OxyPalette p;

  @override
  Widget build(BuildContext context) {
    Widget chip(ThemeMode value, String label) {
      final selected = mode == value;
      return ChoiceChip(
        label: Text(label),
        selected: selected,
        showCheckmark: false,
        selectedColor: p.brand,
        backgroundColor: p.surface2,
        labelStyle: TextStyle(
          fontSize: 12,
          color: selected ? Colors.white : p.textSecondary,
        ),
        onSelected: (_) {
          ProviderScope.containerOf(
            context,
            listen: false,
          ).read(themeModeProvider.notifier).set(value);
        },
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: p.surface1,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.palette_outlined, size: 16, color: p.brand),
              const SizedBox(width: 8),
              Text('主题', style: TextStyle(fontSize: 13, color: p.textPrimary)),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              chip(ThemeMode.system, '跟随系统'),
              chip(ThemeMode.light, '浅色'),
              chip(ThemeMode.dark, '深色'),
            ],
          ),
        ],
      ),
    );
  }
}

/// 分区标题。
class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final p = OxyPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      child: Text(text, style: TextStyle(fontSize: 12, color: p.textTertiary)),
    );
  }
}

/// 通用导航项。
/// 提示词风格选择弹层(十类框架预览)。
void _showPromptStyleSheet(BuildContext context, WidgetRef ref) {
  final p = OxyPalette.of(context);
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '提示词风格',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Claude 风格为按公开分类框架自研的等价实现,非原版提示词原文。',
                style: TextStyle(fontSize: 11, color: p.textTertiary),
              ),
              const SizedBox(height: 12),
              RadioGroup<PromptStyle>(
                groupValue: ref.watch(promptStyleProvider),
                onChanged: (v) {
                  if (v != null) {
                    ref.read(promptStyleProvider.notifier).set(v);
                  }
                },
                child: Column(
                  children: [
                    for (final style in PromptStyle.values)
                      RadioListTile<PromptStyle>(
                        value: style,
                        title: Text(
                          style.label,
                          style: TextStyle(fontSize: 14, color: p.textPrimary),
                        ),
                        subtitle: Text(
                          style.description,
                          style: TextStyle(
                            fontSize: 11,
                            color: p.textSecondary,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              ExpansionTile(
                title: Text(
                  '查看当前风格的十类框架',
                  style: TextStyle(fontSize: 13, color: p.textPrimary),
                ),
                children: [
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(
                      ref.watch(promptStyleProvider) == PromptStyle.claudeLike
                          ? PromptSections.claudeLike()
                          : kBaseSystemPrompt,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.5,
                        color: p.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _NavTile extends StatelessWidget {
  const _NavTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = OxyPalette.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: p.surface1,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.divider),
      ),
      child: ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        leading: Icon(icon, color: OxyColors.brand),
        title: Text(
          title,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: p.textPrimary,
          ),
        ),
        subtitle: Text(
          subtitle,
          style: TextStyle(fontSize: 11, color: p.textTertiary),
        ),
        trailing: Icon(Icons.chevron_right, size: 18, color: p.textTertiary),
        onTap: onTap,
      ),
    );
  }
}

/// 空状态。
class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    final p = OxyPalette.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.cloud_off_outlined, size: 44, color: p.textTertiary),
          const SizedBox(height: 12),
          Text('还没有供应商配置', style: TextStyle(color: p.textSecondary)),
          const SizedBox(height: 4),
          Text(
            '从内置模板创建,支持 28+ 国内外供应商',
            style: TextStyle(fontSize: 12, color: p.textTertiary),
          ),
        ],
      ),
    );
  }
}

/// 单个配置卡片。
class _ConfigCard extends ConsumerStatefulWidget {
  const _ConfigCard({required this.config, required this.isActive});

  final ProviderConfig config;
  final bool isActive;

  @override
  ConsumerState<_ConfigCard> createState() => _ConfigCardState();
}

class _ConfigCardState extends ConsumerState<_ConfigCard> {
  bool _testing = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.config;
    final p = OxyPalette.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: p.surface1,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: widget.isActive ? OxyColors.brand : p.divider,
          width: widget.isActive ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
            onTap: () => ref.read(activeConfigIdProvider.notifier).set(c.id),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Icon(
                    widget.isActive
                        ? Icons.check_circle
                        : Icons.radio_button_unchecked,
                    color: widget.isActive ? OxyColors.brand : p.textTertiary,
                    size: 22,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                c.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: p.textPrimary,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: p.surface2,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                c.protocol.label,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: p.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          c.model.isEmpty ? '未设置模型' : c.model,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: c.model.isEmpty ? p.danger : p.textSecondary,
                          ),
                        ),
                        if (c.baseUrl.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            c.baseUrl,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: p.textTertiary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (_testing)
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    PopupMenuButton<String>(
                      icon: Icon(
                        Icons.more_vert,
                        size: 20,
                        color: p.textTertiary,
                      ),
                      color: p.surface3,
                      itemBuilder: (context) => const [
                        PopupMenuItem(value: 'test', child: Text('测试连接')),
                        PopupMenuItem(value: 'edit', child: Text('编辑')),
                        PopupMenuItem(value: 'delete', child: Text('删除')),
                      ],
                      onSelected: (action) => _onAction(action, context),
                    ),
                ],
              ),
            ),
          ),
          Divider(height: 1, color: p.divider),
          SwitchListTile(
            dense: true,
            value: c.enableImageInput,
            title: Text(
              '图片输入',
              style: TextStyle(fontSize: 12, color: p.textPrimary),
            ),
            subtitle: Text(
              c.enableImageInput
                  ? '该模型支持多模态,上传图片将作为原生内容发送'
                  : '已关闭:该模型只接收文本,图片不会随消息发送',
              style: TextStyle(fontSize: 10, color: p.textTertiary),
            ),
            onChanged: (value) async {
              await ref
                  .read(providerConfigListProvider.notifier)
                  .update(c.copyWith(enableImageInput: value));
            },
          ),
        ],
      ),
    );
  }

  Future<void> _onAction(String action, BuildContext context) async {
    final c = widget.config;
    final messenger = ScaffoldMessenger.of(context);
    switch (action) {
      case 'test':
        setState(() => _testing = true);
        String message;
        try {
          final elapsed = await LlmGateway(config: c).ping();
          message = '连接成功,耗时 ${elapsed.inMilliseconds} ms';
        } on LlmException catch (e) {
          message = '连接失败:${e.message}';
        } catch (e) {
          message = '连接失败:$e';
        }
        if (!mounted) return;
        setState(() => _testing = false);
        messenger.showSnackBar(
          SnackBar(
            content: Text(message),
            backgroundColor: message.startsWith('连接成功')
                ? OxyColors.success
                : OxyColors.danger,
          ),
        );
      case 'edit':
        await showProviderEditor(context, ref, initial: c, isNew: false);
      case 'delete':
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('删除配置'),
            content: Text('确定删除「${c.name}」吗?'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text('删除', style: TextStyle(color: OxyColors.danger)),
              ),
            ],
          ),
        );
        if (confirmed == true && mounted) {
          ref.read(providerConfigListProvider.notifier).remove(c.id);
        }
    }
  }
}

/// 供应商模板选择底部弹层。
class _TemplateSheet extends StatelessWidget {
  const _TemplateSheet();

  @override
  Widget build(BuildContext context) {
    final p = OxyPalette.of(context);
    final international = kProviderTemplates
        .where((t) => t.region == ProviderRegion.international)
        .toList();
    final domestic = kProviderTemplates
        .where((t) => t.region == ProviderRegion.domestic)
        .toList();

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.72,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '选择供应商模板',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: p.textPrimary,
                  ),
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  _section(context, p, '国内', domestic),
                  _section(context, p, '国际', international),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _section(
    BuildContext context,
    OxyPalette p,
    String title,
    List<ProviderTemplate> list,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            title,
            style: TextStyle(fontSize: 12, color: p.textTertiary),
          ),
        ),
        ...list.map(
          (t) => ListTile(
            dense: true,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            title: Text(
              t.name,
              style: TextStyle(fontSize: 14, color: p.textPrimary),
            ),
            subtitle: t.note.isEmpty
                ? null
                : Text(
                    t.note,
                    style: TextStyle(fontSize: 11, color: p.textTertiary),
                  ),
            trailing: Text(
              t.protocol.label,
              style: TextStyle(fontSize: 10, color: p.textTertiary),
            ),
            onTap: () => Navigator.pop(context, t),
          ),
        ),
      ],
    );
  }
}
