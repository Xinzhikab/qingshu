import 'package:flutter/material.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/wallpaper_provider.dart';
import 'package:provider/provider.dart';

/// 静态高性能毛玻璃高光卡片：完全不使用逐帧 GPU 回读的 BackdropFilter，
/// 配合底层静态缓存模糊壁纸 + 半透明磨砂渐变 + 1px 玻璃高光棱边，保证 120Hz 滚动绝对丝滑零掉帧。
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

    // 静态磨砂质感系数 (0.0 ~ 1.0)：控制玻璃表面的柔白雾面层次与棱边高光强度
    final frostFactor = hasWallpaper ? (wpConfig!.glassBlur / 24.0).clamp(0.0, 1.0) : 0.0;
    final topAlpha = hasWallpaper
        ? (wpConfig!.cardOpacity + frostFactor * 0.06).clamp(0.25, 0.96)
        : (isDark ? 0.88 : 0.92);
    final bottomAlpha = hasWallpaper
        ? (wpConfig!.cardOpacity - 0.14 + frostFactor * 0.04).clamp(0.16, 0.92)
        : (isDark ? 0.80 : 0.76);

    final baseColor = color ?? palette.surface;
    final glassGradient = color != null
        ? null
        : LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isDark
                ? [
                    Color.lerp(
                      const Color(0xFF232A2A),
                      const Color(0xFF344040),
                      frostFactor * 0.35,
                    )!
                        .withValues(alpha: topAlpha),
                    const Color(0xFF171C1C).withValues(alpha: bottomAlpha),
                  ]
                : [
                    Colors.white.withValues(alpha: topAlpha),
                    Color.lerp(
                      Colors.white,
                      const Color(0xFFF3F8F6),
                      frostFactor * 0.5,
                    )!
                        .withValues(alpha: bottomAlpha),
                  ],
          );

    final tile = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: glassGradient == null
            ? (hasWallpaper
                ? baseColor.withValues(alpha: wpConfig!.cardOpacity)
                : baseColor)
            : null,
        gradient: glassGradient,
        borderRadius: radius,
        boxShadow: isDark
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: hasWallpaper ? 0.22 : 0.32),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ]
            : [
                BoxShadow(
                  color: const Color(0xFF153432)
                      .withValues(alpha: hasWallpaper ? 0.07 : 0.05),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
      ),
      child: CustomPaint(
        foregroundPainter: bordered
            ? _GlassRimPainter(
                radius: borderRadius,
                highlightColor: isDark
                    ? Colors.white.withValues(
                        alpha: hasWallpaper ? (0.18 + frostFactor * 0.18) : 0.16,
                      )
                    : Colors.white.withValues(
                        alpha: hasWallpaper ? (0.72 + frostFactor * 0.24) : 0.95,
                      ),
                edgeColor: isDark
                    ? Colors.white.withValues(
                        alpha: hasWallpaper ? (0.06 + frostFactor * 0.06) : 0.04,
                      )
                    : (hasWallpaper
                        ? Colors.white.withValues(alpha: 0.28 + frostFactor * 0.16)
                        : palette.border.withValues(alpha: 0.55)),
              )
            : null,
        child: child == null
            ? null
            : Material(
                color: Colors.transparent,
                borderRadius: radius,
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: padding ?? EdgeInsets.zero,
                  child: child,
                ),
              ),
      ),
    );

    if (onTap == null) return tile;
    return Material(
      color: Colors.transparent,
      borderRadius: radius,
      child: InkWell(borderRadius: radius, onTap: onTap, child: tile),
    );
  }
}

/// 左上亮白高光 → 右下柔和过渡的 1px 玻璃棱边反光。
class _GlassRimPainter extends CustomPainter {
  final double radius;
  final Color highlightColor;
  final Color edgeColor;

  const _GlassRimPainter({
    required this.radius,
    required this.highlightColor,
    required this.edgeColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(0.5),
      Radius.circular(radius),
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [highlightColor, edgeColor],
      ).createShader(rect);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(covariant _GlassRimPainter oldDelegate) =>
      oldDelegate.radius != radius ||
      oldDelegate.highlightColor != highlightColor ||
      oldDelegate.edgeColor != edgeColor;
}
