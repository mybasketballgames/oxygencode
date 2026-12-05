import 'package:flutter/material.dart';

import '../../design/tokens.dart';

/// 首页占位 —— DeepSeek 风格的空态聊天壳。
/// 完整会话界面(消息流 / 思考面板 / 工具折叠行)将在需求评审通过后的
/// M1 里程碑实现,详见 docs/REQUIREMENTS.md。
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final p = OxyPalette.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.menu),
          onPressed: () {},
          tooltip: '会话列表',
        ),
        title: const Text('oxygencode'),
        actions: [
          IconButton(
            icon: const Icon(Icons.add_comment_outlined),
            onPressed: () {},
            tooltip: '新对话',
          ),
        ],
      ),
      body: Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const _BrandMark(),
              const SizedBox(height: 22),
              Text(
                '你好,我是 OxygenCode',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Text(
                  '手机上的 AI 编程智能体\nDeepSeek 风格 · Claude Code 工作逻辑',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, height: 1.6, color: p.textSecondary),
                ),
              ),
              const SizedBox(height: 24),
              _PhaseCard(p: p),
            ],
          ),
        ),
      ),
      bottomNavigationBar: _ComposerPlaceholder(p: p),
    );
  }
}

/// 品牌标记:品牌蓝圆环 + "O" 字母(自绘,不含第三方素材)。
class _BrandMark extends StatelessWidget {
  const _BrandMark();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 76,
      height: 76,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: OxyColors.brand, width: 6),
      ),
      alignment: Alignment.center,
      child: const Text(
        'O',
        style: TextStyle(
          fontSize: 32,
          fontWeight: FontWeight.w800,
          color: OxyColors.brand,
        ),
      ),
    );
  }
}

/// 当前阶段提示卡。
class _PhaseCard extends StatelessWidget {
  const _PhaseCard({required this.p});

  final OxyPalette p;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 32),
      padding: const EdgeInsets.all(16),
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
              Icon(Icons.flag_outlined, size: 16, color: p.brand),
              const SizedBox(width: 8),
              Text(
                '阶段 M0 · 项目骨架已就绪',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: p.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '请查看 docs/REQUIREMENTS.md 需求文档;评审确认后进入 M1(LLM 网关 + 聊天界面)开发。',
            style: TextStyle(fontSize: 12, height: 1.5, color: p.textSecondary),
          ),
        ],
      ),
    );
  }
}

/// 底部输入条占位。
class _ComposerPlaceholder extends StatelessWidget {
  const _ComposerPlaceholder({required this.p});

  final OxyPalette p;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: TextField(
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _notify(context),
              decoration: const InputDecoration(hintText: '给 OxygenCode 发消息…'),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '回答由 AI 生成,仅供参考',
            style: TextStyle(fontSize: 11, color: p.textTertiary),
          ),
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  void _notify(BuildContext context) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: const Text('AI 功能将在需求评审确认后的里程碑中实现')),
    );
  }
}
