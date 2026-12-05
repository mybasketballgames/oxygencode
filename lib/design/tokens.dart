import 'package:flutter/material.dart';

/// OxygenCode 设计 Token。
///
/// 视觉风格基准:借鉴 DeepSeek 客户端的设计语言 ——
/// 近单色画布 + 单一品牌蓝 + 可折叠"思考面板",克制留白,无多余装饰。
/// 仅作风格参考,不使用 DeepSeek 的商标、Logo 或素材。
class OxyColors {
  OxyColors._();

  // ---------- 品牌色 ----------
  /// 品牌主色(DeepSeek Blue 风格的靛蓝)。
  static const Color brand = Color(0xFF4D6BFE);

  /// 品牌色按下态。
  static const Color brandPressed = Color(0xFF3B57E0);

  /// 聊天界面主交互蓝(按钮、链接、登录框等)。
  static const Color brandChat = Color(0xFF3964FE);

  /// 辅助强调蓝(链接、信息按钮、焦点环、侧边栏选中项)。
  static const Color brandAccent = Color(0xFF4176E6);

  /// 开发者平台辅助蓝(API 文档、平台 UI)。
  static const Color brandPlatform = Color(0xFF3B82F6);

  /// 深色模式下选中胶囊/用户气泡底色(品牌蓝的暗色柔和变体)。
  static const Color brandSoftDark = Color(0xFF1E2240);

  /// 浅色模式下用户气泡底色。
  static const Color brandSoftLight = Color(0xFFEDF3FE);

  // ---------- 深色主题 ----------
  static const Color darkCanvas = Color(0xFF0E0E10);
  static const Color darkSurface1 = Color(0xFF1A1B1E);
  static const Color darkSurface2 = Color(0xFF232428);
  static const Color darkSurface3 = Color(0xFF2C2D31);
  static const Color darkReasoningBg = Color(0xFF16171A);
  static const Color darkDivider = Color(0xFF2E2F33);
  static const Color darkTextPrimary = Color(0xFFECECEC);
  static const Color darkTextSecondary = Color(0xFF9A9BA0);
  static const Color darkTextTertiary = Color(0xFF8A8B90);

  // ---------- 浅色主题 ----------
  static const Color lightCanvas = Color(0xFFFFFFFF);
  static const Color lightSurface1 = Color(0xFFF5F6F8);
  static const Color lightSurface2 = Color(0xFFECEEF2);
  static const Color lightReasoningBg = Color(0xFFF7F8FA);
  static const Color lightDivider = Color(0xFFE4E6EB);
  static const Color lightTextPrimary = Color(0xFF0F1115);
  static const Color lightTextSecondary = Color(0xFF61666B);
  static const Color lightTextTertiary = Color(0xFF81858C);

  // ---------- 语义色(评审确认版) ----------
  static const Color success = Color(0xFF22C55E);
  static const Color danger = Color(0xFFEF4444);
  static const Color warning = Color(0xFFF97316);
}

/// 运行时主题覆盖(插件系统写入;UI 层读取)。
class OxyThemeOverrides {
  OxyThemeOverrides._();

  /// 插件覆盖的品牌色(ARGB),null 表示使用默认。
  static int? brandColor;

  /// 插件覆盖的首页问候语。
  static String? greeting;

  /// 插件附加的系统提示词段。
  static final StringBuffer promptAdditions = StringBuffer();

  /// 生效的品牌色。
  static Color get brand => brandColor == null
      ? OxyColors.brand
      : Color(brandColor!);
}

/// 语义化配色面板:UI 层只通过 [OxyPalette] 取色,禁止直接裸写颜色。
class OxyPalette {
  const OxyPalette({
    required this.canvas,
    required this.surface1,
    required this.surface2,
    required this.surface3,
    required this.reasoningBg,
    required this.divider,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.brand,
    required this.onBrand,
    required this.userBubble,
    required this.userBubbleText,
    required this.success,
    required this.danger,
    required this.warning,
  });

  final Color canvas;
  final Color surface1;
  final Color surface2;
  final Color surface3;
  final Color reasoningBg;
  final Color divider;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color brand;
  final Color onBrand;
  final Color userBubble;
  final Color userBubbleText;
  final Color success;
  final Color danger;
  final Color warning;

  static OxyPalette get light => OxyPalette(
    canvas: OxyColors.lightCanvas,
    surface1: OxyColors.lightSurface1,
    surface2: OxyColors.lightSurface2,
    surface3: OxyColors.lightSurface2,
    reasoningBg: OxyColors.lightReasoningBg,
    divider: OxyColors.lightDivider,
    textPrimary: OxyColors.lightTextPrimary,
    textSecondary: OxyColors.lightTextSecondary,
    textTertiary: OxyColors.lightTextTertiary,
    brand: OxyThemeOverrides.brand,
    onBrand: Colors.white,
    userBubble: OxyColors.brandSoftLight,
    userBubbleText: OxyColors.lightTextPrimary,
    success: OxyColors.success,
    danger: OxyColors.danger,
    warning: OxyColors.warning,
  );

  static OxyPalette get dark => OxyPalette(
    canvas: OxyColors.darkCanvas,
    surface1: OxyColors.darkSurface1,
    surface2: OxyColors.darkSurface2,
    surface3: OxyColors.darkSurface3,
    reasoningBg: OxyColors.darkReasoningBg,
    divider: OxyColors.darkDivider,
    textPrimary: OxyColors.darkTextPrimary,
    textSecondary: OxyColors.darkTextSecondary,
    textTertiary: OxyColors.darkTextTertiary,
    brand: OxyThemeOverrides.brand,
    onBrand: Colors.white,
    userBubble: OxyColors.brandSoftDark,
    userBubbleText: OxyColors.darkTextPrimary,
    success: OxyColors.success,
    danger: OxyColors.danger,
    warning: OxyColors.warning,
  );

  /// 按当前亮度取对应面板。
  static OxyPalette of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;
}
