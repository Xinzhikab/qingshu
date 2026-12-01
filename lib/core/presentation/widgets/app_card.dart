import 'package:flutter/material.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';

/// 轻量级玻璃高光卡片：半透明微渐变表面 + 左上至右下衰减的 1px 玻璃高光边 + 双层柔影。
/// 刻意不在列表卡片里叠 BackdropFilter，保证 120Hz 滚动零掉帧。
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

    final baseColor = color ?? palette.surface;
    final glassGradient = color != null
        ? null
        : LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isDark
                ? [
                    const Color(0xFF232A2A).withValues(alpha: 0.88),
                    const Color(0xFF171C1C).withValues(alpha: 0.80),
                  ]
                : [
                    Colors.white.withValues(alpha: 0.92),
                    Colors.white.withValues(alpha: 0.76),
                  ],
          );

    final tile = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: glassGradient == null ? baseColor : null,
        gradient: glassGradient,
        borderRadius: radius,
        boxShadow: isDark
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.32),
                  blurRadius: 22,
                  offset: const Offset(0, 8),
                ),
              ]
            : [
                BoxShadow(
                  color: const Color(0xFF153432).withValues(alpha: 0.05),
                  blurRadius: 22,
                  offset: const Offset(0, 8),
                ),
                BoxShadow(
                  color: const Color(0xFF153432).withValues(alpha: 0.03),
                  blurRadius: 4,
                  offset: const Offset(0, 1),
                ),
              ],
      ),
      child: CustomPaint(
        foregroundPainter: bordered
            ? _GlassRimPainter(
                radius: borderRadius,
                highlightColor: isDark
                    ? Colors.white.withValues(alpha: 0.16)
                    : Colors.white.withValues(alpha: 0.95),
                edgeColor: isDark
                    ? Colors.white.withValues(alpha: 0.04)
                    : palette.border.withValues(alpha: 0.55),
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
