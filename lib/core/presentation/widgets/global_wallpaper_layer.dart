import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:opennutritracker/core/utils/wallpaper_provider.dart';
import 'package:provider/provider.dart';

/// 全局固定壁纸层：位于 Navigator 之外且包裹在 [RepaintBoundary] 中，
/// 永不随列表滚动移动，且背景高斯模糊结果由 GPU 纹理缓存，保证 120Hz 流畅度。
class GlobalWallpaperLayer extends StatelessWidget {
  const GlobalWallpaperLayer({super.key});

  @override
  Widget build(BuildContext context) {
    final config = context.watch<WallpaperProvider>().config;
    if (!config.hasWallpaper) return const SizedBox.shrink();

    final isDark = Theme.of(context).brightness == Brightness.dark;
    Widget baseLayer;

    if (config.hasCustomImage) {
      baseLayer = Image.file(
        File(config.imagePath!),
        key: ValueKey('wp_${config.imageVersion}_${config.imagePath}'),
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        cacheWidth: 1440,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    } else {
      final preset = WallpaperPreset.byId(config.presetId)!;
      final colors = isDark ? preset.darkColors : preset.lightColors;
      baseLayer = Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: colors,
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(-0.75, -0.85),
                radius: 1.15,
                colors: [
                  preset.accentGlow.withValues(alpha: isDark ? 0.34 : 0.28),
                  Colors.transparent,
                ],
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0.85, 0.75),
                radius: 1.1,
                colors: [
                  colors.last.withValues(alpha: isDark ? 0.45 : 0.55),
                  Colors.transparent,
                ],
              ),
            ),
          ),
        ],
      );
    }

    if (config.wallpaperBlur > 0.1) {
      // 使用 TileMode.clamp 防止屏幕四边出现透明/白边伪影
      baseLayer = ImageFiltered(
        imageFilter: ImageFilter.blur(
          sigmaX: config.wallpaperBlur,
          sigmaY: config.wallpaperBlur,
          tileMode: TileMode.clamp,
        ),
        child: baseLayer,
      );
    }

    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          baseLayer,
          if (config.overlayOpacity > 0.005)
            ColoredBox(
              color: (isDark ? Colors.black : Colors.white)
                  .withValues(alpha: config.overlayOpacity),
            ),
        ],
      ),
    );
  }
}
