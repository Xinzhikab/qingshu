import 'package:flutter/material.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/wallpaper_provider.dart';
import 'package:provider/provider.dart';

/// 极速单通道玻璃卡片：
/// 零 BackdropFilter、零 CustomPaint 逐帧 Shader、开启壁纸时零 BoxShadow 模糊过绘，
/// 仅用单层 BoxDecoration + 1px 玻璃边框呈现通透磨砂感，保证 120Hz 丝滑流畅。
class AppCard extends StatelessWidget {
  final Widget? child;
  final Color? color;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final double? width;
  final double? height;
  final VoidCallback? onTap;
  final bool bordered;

  const AppCard({
    super.key,
    this.child,
    this.color,
    this.borderRadius = Dimens.radiusL,
    this.padding,
    this.width,
    this.height,
    this.onTap,
    this.bordered = true,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final radius = BorderRadius.circular(borderRadius);
    final wallpaper = context.watch<WallpaperProvider?>();
    final hasWallpaper = wallpaper != null && wallpaper.hasWallpaper;
    final wpConfig = wallpaper?.config;

    final frostFactor =
        hasWallpaper ? (wpConfig!.glassBlur / 24.0).clamp(0.0, 1.0) : 0.0;
    final fillAlpha = hasWallpaper
        ? (wpConfig!.cardOpacity + frostFactor * 0.04).clamp(0.25, 0.96)
        : 1.0;

    final Color bgColor;
    if (color != null) {
      bgColor = hasWallpaper ? color!.withValues(alpha: fillAlpha) : color!;
    } else if (hasWallpaper) {
      bgColor = (isDark ? const Color(0xFF1A2020) : Colors.white)
          .withValues(alpha: fillAlpha);
    } else {
      bgColor = palette.surface;
    }

    final borderColor = isDark
        ? Colors.white.withValues(
            alpha: hasWallpaper ? (0.14 + frostFactor * 0.14) : 0.08,
          )
        : (hasWallpaper
            ? Colors.white.withValues(alpha: 0.55 + frostFactor * 0.30)
            : palette.border.withValues(alpha: 0.65));

    final content = padding == null
        ? child
        : Padding(padding: padding!, child: child);

    final decoration = BoxDecoration(
      color: bgColor,
      borderRadius: radius,
      border: bordered ? Border.all(color: borderColor, width: 0.9) : null,
      // 仅在无壁纸纯色画布上叠加轻阴影；有壁纸时关闭 BoxShadow 避免全屏叠加模糊过绘
      boxShadow: (!hasWallpaper && !isDark)
          ? [
              BoxShadow(
                color: const Color(0xFF153432).withValues(alpha: 0.04),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ]
          : null,
    );

    if (onTap == null) {
      return Container(
        width: width,
        height: height,
        decoration: decoration,
        child: Material(
          type: MaterialType.transparency,
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: content,
        ),
      );
    }

    return Container(
      width: width,
      height: height,
      decoration: decoration,
      child: Material(
        color: Colors.transparent,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: content,
        ),
      ),
    );
  }
}
