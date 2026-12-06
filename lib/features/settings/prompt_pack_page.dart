/// 提示词包管理页:导入外部 .md 提示词文件,选择注入方式。
///
/// 注入模型(对齐 Claude Code 动态加载):
/// - 固定:全文进入每轮系统提示(受「固定注入上限」约束);
/// - 按需:仅索引(文件名+描述),模型经 PromptPack 工具按需加载全文。
library;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../agent/prompt_pack.dart';
import '../../design/tokens.dart';

class PromptPackPage extends ConsumerStatefulWidget {
  const PromptPackPage({super.key});

  @override
  ConsumerState<PromptPackPage> createState() => _PromptPackPageState();
}

class _PromptPackPageState extends ConsumerState<PromptPackPage> {
  List<PromptPackFile> _files = [];
  Set<String> _selected = {};
  Map<String, String> _modes = {};
  String _query = '';
  int _cap = 24000;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final svc = PromptPackService.instance;
    final files = await svc.list();
    final sel = await svc.selectedNames();
    final cap = await svc.fixedCap();
    // 模式默认值:推荐文件固定,其余按需。
    final modes = <String, String>{
      for (final f in files)
        f.name: kRecommendedPromptFiles.contains(f.name)
            ? 'fixed'
            : 'ondemand',
    };
    if (!mounted) return;
    setState(() {
      _files = files;
      _selected = sel.toSet();
      _cap = cap;
      _modes = modes;
      _loading = false;
    });
  }

  String _modeOf(String name) => _modes[name] ?? 'ondemand';

  Future<void> _toggleMode(String name) async {
    final next = _modeOf(name) == 'fixed' ? 'ondemand' : 'fixed';
    setState(() => _modes[name] = next);
    await PromptPackService.instance.setMode(name, next);
  }

  /// 类别:文件名前两段(如 system-prompt / agent-prompt / data-sdk)。
  String _categoryOf(String name) {
    final stem = name.toLowerCase().replaceAll(RegExp(r'\.md$'), '');
    final parts = stem.split('-');
    if (parts.length <= 2) return stem;
    return '${parts[0]}-${parts[1]}';
  }

  Map<String, List<PromptPackFile>> get _categories {
    final map = <String, List<PromptPackFile>>{};
    for (final f in _files) {
      map.putIfAbsent(_categoryOf(f.name), () => []).add(f);
    }
    return map;
  }

  Future<void> _toggleCategory(String cat) async {
    final files = _categories[cat] ?? const <PromptPackFile>[];
    final names = files.map((f) => f.name).toSet();
    final allIn = names.every(_selected.contains);
    setState(() {
      if (allIn) {
        _selected.removeAll(names);
      } else {
        _selected.addAll(names);
      }
    });
    await PromptPackService.instance.setSelected(_selected.toList());
  }

  Future<void> _toggle(String name) async {
    setState(() {
      if (!_selected.remove(name)) _selected.add(name);
    });
    await PromptPackService.instance.setSelected(_selected.toList());
    _toast(_selected.isEmpty ? '未选择任何提示词' : '已选 ${_selected.length} 个,下轮对话生效');
  }

  Future<void> _setCap(int v) async {
    setState(() => _cap = v);
    await PromptPackService.instance.setFixedCap(v);
  }

  Future<void> _import({required bool fromDir}) async {
    try {
      var count = 0;
      if (fromDir) {
        final dirUri = await FilePicker.pickDirectory();
        if (dirUri == null) return;
        final dirPath = dirUri.scheme == 'file'
            ? dirUri.toFilePath()
            : dirUri.path;
        count =
            await PromptPackService.instance.importFromDirectory(dirPath);
      } else {
        final picked = await FilePicker.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['md', 'zip'],
        );
        final paths = picked
            .map((f) => f.path)
            .whereType<String>()
            .toList();
        if (paths.isEmpty) return;
        count =
            await PromptPackService.instance.importFromFiles(paths);
      }
      if (!mounted) return;
      // 首次导入且尚未选择时,自动勾选推荐项(固定注入)。
      if (_selected.isEmpty) {
        final names = (await PromptPackService.instance.list())
            .map((f) => f.name)
            .toSet();
        final auto = kRecommendedPromptFiles.where(names.contains).toSet();
        if (auto.isNotEmpty) {
          _selected = auto;
          await PromptPackService.instance.setSelected(_selected.toList());
        }
      }
      await _reload();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(count > 0
              ? '已导入 $count 个提示词文件'
              : '未发现 .md 提示词(Android 无法直读目录时,可把目录打包成 zip 后用「选择文件导入」)')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('导入失败:$e')));
    }
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(msg), duration: const Duration(seconds: 1)));
  }

  @override
  Widget build(BuildContext context) {
    final p = OxyPalette.of(context);
    final files = _files
        .where((f) =>
            _query.isEmpty ||
            f.name.toLowerCase().contains(_query.toLowerCase()))
        .toList();
    final selectedFiles =
        _files.where((f) => _selected.contains(f.name)).toList();
    final fixedFiles = selectedFiles
        .where((f) => _modeOf(f.name) == 'fixed')
        .toList();
    final fixedChars =
        fixedFiles.fold<int>(0, (s, f) => s + f.size);
    final estTokens = (fixedChars / 4).round();
    final overCap = _cap > 0 && fixedChars > _cap;

    return Scaffold(
      backgroundColor: p.canvas,
      appBar: AppBar(
        title: Text('提示词包',
            style: TextStyle(fontSize: 17, color: p.textPrimary)),
        backgroundColor: p.canvas,
        elevation: 0,
      ),
      body: Column(
        children: [
          // 说明与统计卡。
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: p.surface1,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: p.divider),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '固定注入 = 全文进入每轮系统提示;按需注入 = 只进索引,'
                    '模型需要时经 PromptPack 工具加载全文(不占常驻上下文)。',
                    style: TextStyle(
                        fontSize: 11.5, height: 1.4, color: p.textSecondary),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _selected.isEmpty
                        ? '未选择任何提示词'
                        : '固定 ${fixedFiles.length} 个 ≈$estTokens tokens'
                            ' · 按需 ${selectedFiles.length - fixedFiles.length} 个(仅索引)',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: overCap ? Colors.red : OxyColors.brand),
                  ),
                  if (overCap)
                    Text('超出固定注入上限,末尾文件将被截断',
                        style:
                            TextStyle(fontSize: 10, color: Colors.red)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Text('固定注入上限:',
                          style: TextStyle(
                              fontSize: 11.5, color: p.textSecondary)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            for (final (label, v) in const [
                              ('2.4万', 24000),
                              ('6万', 60000),
                              ('12万', 120000),
                              ('不限', 0),
                            ])
                              ChoiceChip(
                                label: Text(label,
                                    style: TextStyle(fontSize: 11)),
                                selected: _cap == v,
                                visualDensity: VisualDensity.compact,
                                onSelected: (_) => _setCap(v),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.folder_open, size: 16),
                          label: const Text('从文件夹导入',
                              style: TextStyle(fontSize: 12)),
                          onPressed: () => _import(fromDir: true),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.upload_file, size: 16),
                          label: const Text('选 .md/.zip 导入',
                              style: TextStyle(fontSize: 12)),
                          onPressed: () => _import(fromDir: false),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          // 搜索 + 全选/清空。
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    onChanged: (v) => setState(() => _query = v),
                    style: TextStyle(fontSize: 13, color: p.textPrimary),
                    decoration: InputDecoration(
                      hintText: '搜索文件名…',
                      prefixIcon: const Icon(Icons.search, size: 18),
                      isDense: true,
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                    onPressed: _files.isEmpty
                        ? null
                        : () async {
                            setState(() => _selected =
                                _files.map((f) => f.name).toSet());
                            await PromptPackService.instance
                                .setSelected(_selected.toList());
                            _toast('已全选 ${_selected.length} 个');
                          },
                    child: const Text('全选')),
                TextButton(
                    onPressed: _selected.isEmpty
                        ? null
                        : () async {
                            setState(() => _selected = {});
                            await PromptPackService.instance
                                .setSelected(const []);
                          },
                    child: const Text('清空')),
              ],
            ),
          ),
          // 类别一键全选。
          if (_files.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 4),
              child: SizedBox(
                height: 34,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final e in _categories.entries)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: _categoryChip(e.key, e.value, p),
                      ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : files.isEmpty
                    ? Center(
                        child: Text(
                          _query.isEmpty
                              ? '尚未导入提示词文件。\n在电脑上把提示词目录打包为 zip,'
                                  '拷到手机后用「选 .md/.zip 导入」。'
                              : '无匹配文件',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 12.5, color: p.textSecondary),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(14, 4, 14, 16),
                        itemCount: files.length,
                        itemBuilder: (context, i) {
                          final f = files[i];
                          final checked = _selected.contains(f.name);
                          final fixed = _modeOf(f.name) == 'fixed';
                          return Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            decoration: BoxDecoration(
                              color: p.surface1,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                  color: checked
                                      ? OxyColors.brand
                                          .withValues(alpha: 0.5)
                                      : p.divider),
                            ),
                            child: ListTile(
                              dense: true,
                              leading: Checkbox(
                                value: checked,
                                onChanged: (_) => _toggle(f.name),
                              ),
                              title: Text(
                                f.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 12.5, color: p.textPrimary),
                              ),
                              subtitle: Row(
                                children: [
                                  Text('${f.sizeKb.toStringAsFixed(1)} KB',
                                      style: TextStyle(
                                          fontSize: 10.5,
                                          color: p.textSecondary)),
                                  const SizedBox(width: 6),
                                  // 注入模式切换芯片。
                                  GestureDetector(
                                    onTap: () => _toggleMode(f.name),
                                    child: Container(
                                      padding:
                                          const EdgeInsets.symmetric(
                                              horizontal: 6, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: fixed
                                            ? OxyColors.brand
                                                .withValues(alpha: 0.12)
                                            : p.surface2,
                                        borderRadius:
                                            BorderRadius.circular(999),
                                        border: Border.all(
                                            color: fixed
                                                ? OxyColors.brand
                                                : p.divider),
                                      ),
                                      child: Text(fixed ? '固定' : '按需',
                                          style: TextStyle(
                                              fontSize: 9.5,
                                              color: fixed
                                                  ? OxyColors.brand
                                                  : p.textSecondary)),
                                    ),
                                  ),
                                ],
                              ),
                              onTap: () => _toggle(f.name),
                              trailing: IconButton(
                                icon: Icon(Icons.delete_outline,
                                    size: 18, color: p.textSecondary),
                                onPressed: () async {
                                  await PromptPackService.instance
                                      .remove(f.name);
                                  _selected.remove(f.name);
                                  await PromptPackService.instance
                                      .setSelected(_selected.toList());
                                  _reload();
                                },
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  Widget _categoryChip(
      String cat, List<PromptPackFile> files, OxyPalette p) {
    final names = files.map((f) => f.name).toSet();
    final selectedCount = names.where(_selected.contains).length;
    final allIn = selectedCount == names.length;
    return GestureDetector(
      onTap: () => _toggleCategory(cat),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: allIn
              ? OxyColors.brand.withValues(alpha: 0.15)
              : p.surface2,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
              color: allIn ? OxyColors.brand : Colors.transparent),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(cat,
                style: TextStyle(fontSize: 11, color: p.textPrimary)),
            const SizedBox(width: 4),
            Text('$selectedCount/${files.length}',
                style: TextStyle(
                    fontSize: 10,
                    color:
                        allIn ? OxyColors.brand : p.textSecondary)),
          ],
        ),
      ),
    );
  }
}
