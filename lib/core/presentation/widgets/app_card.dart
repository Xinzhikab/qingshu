import 'package:flutter/material.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/wallpaper_provider.dart';
import 'package:provider/provider.dart';

/// 极速单通道玻璃卡片：
/// 零 BackdropFilter、零 CustomPaint 逐帧 Shader、开启壁纸时零 BoxShadow 模糊过绘，
/// 仅用单层 BoxDecoration（含轻柔左上角高光渐变）+ 1px 玻璃边框呈现通透磨砂感；
/// 可点击卡片使用利落紧致的按压微缩反馈（无松手抽动与滞后回弹），保证 120Hz 丝滑跟手。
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

    Color? bgColor;
    Gradient? bgGradient;
    if (color != null) {
      bgColor = hasWallpaper ? color!.withValues(alpha: fillAlpha) : color!;
    } else if (hasWallpaper) {
      // 单层线性渐变模拟玻璃左上柔光斜边，不增加额外绘制层或着色器
      final topAlpha = (fillAlpha + 0.05).clamp(0.25, 0.98);
      final bottomAlpha = (fillAlpha - 0.03).clamp(0.22, 0.95);
      bgGradient = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isDark
            ? [
                const Color(0xFF232B2B).withValues(alpha: topAlpha),
                const Color(0xFF171D1D).withValues(alpha: bottomAlpha),
              ]
            : [
                Colors.white.withValues(alpha: topAlpha),
                const Color(0xFFF6FAF9).withValues(alpha: bottomAlpha),
              ],
      );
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
      gradient: bgGradient,
      borderRadius: radius,
      border: bordered
          ? Border.all(color: borderColor, width: Dimens.hairline)
          : null,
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

    return _SpringPressableCard(
      width: width,
      height: height,
      decoration: decoration,
      radius: radius,
      onTap: onTap!,
      child: content,
    );
  }
}

/// 仅对可点击卡片挂载的紧致按压容器：
/// - 依靠 [InkWell.onHighlightChanged] 与滚动手势协同，滑动列表零误触；
/// - 紧致无过冲缩放（70ms 压下 → 130ms 利落复位），杜绝松手后滞后抽动。
class _SpringPressableCard extends StatefulWidget {
  final double? width;
  final double? height;
  final BoxDecoration decoration;
  final BorderRadius radius;
  final VoidCallback onTap;
  final Widget? child;

  const _SpringPressableCard({
    required this.width,
    required this.height,
    required this.decoration,
    required this.radius,
    required this.onTap,
    required this.child,
  });

  @override
  State<_SpringPressableCard> createState() => _SpringPressableCardState();
}

class _SpringPressableCardState extends State<_SpringPressableCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return AnimatedScale(
      scale: _pressed ? 0.982 : 1.0,
      duration: reduceMotion
          ? Duration.zero
          : Duration(milliseconds: _pressed ? 65 : 130),
      curve: const Cubic(0.16, 1.0, 0.3, 1.0),
      child: Container(
        width: widget.width,
        height: widget.height,
        decoration: widget.decoration,
        child: Material(
          color: Colors.transparent,
          borderRadius: widget.radius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            borderRadius: widget.radius,
            onHighlightChanged: (v) {
              if (_pressed != v) setState(() => _pressed = v);
            },
            onTap: widget.onTap,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
