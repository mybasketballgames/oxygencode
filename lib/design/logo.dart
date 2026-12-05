/// 应用 Logo:按当前主题自动切换亮/深两版 SVG 图标(项目原创素材)。
library;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// 应用 Logo(默认亮色版;深色主题下自动切换为深色版)。
class OxyLogo extends StatelessWidget {
  const OxyLogo({super.key, this.size = 64});

  /// 直径。
  final double size;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final asset = isDark
        ? 'assets/icons/icon_dark.svg'
        : 'assets/icons/icon_light.svg';
    return SvgPicture.asset(
      asset,
      width: size,
      height: size,
      placeholderBuilder: (_) => SizedBox(
        width: size,
        height: size,
        child: const CircularProgressIndicator(strokeWidth: 2),
      ),
    );
  }
}
