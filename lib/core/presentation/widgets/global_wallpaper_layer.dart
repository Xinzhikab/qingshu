import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:opennutritracker/core/utils/wallpaper_provider.dart';
import 'package:provider/provider.dart';

/// 真正静态的全局固定壁纸层（0 实时模糊着色器开销）：
/// 当用户调整模糊度或更换壁纸时，仅离屏烘焙一次低分辨率高斯模糊位图 [ui.Image]；
/// 平时滑动、切页、动画期间只绘制一张普通静态贴图 [RawImage]，彻底消除 GPU 逐帧模糊掉帧。
class GlobalWallpaperLayer extends StatefulWidget {
  const GlobalWallpaperLayer({super.key});

  @override
  State<GlobalWallpaperLayer> createState() => _GlobalWallpaperLayerState();
}

class _GlobalWallpaperLayerState extends State<GlobalWallpaperLayer> {
  String _lastBakeKey = '';
  ui.Image? _bakedBlurredImage;
  int _bakeGeneration = 0;

  @override
  void dispose() {
    _bakedBlurredImage?.dispose();
    super.dispose();
  }

  void _scheduleBakeIfNeeded(WallpaperConfig config, bool isDark) {
    final needsBlur = config.hasCustomImage && config.wallpaperBlur > 0.1;
    final key = needsBlur
        ? '${config.imagePath}|${config.imageVersion}|${config.wallpaperBlur.toStringAsFixed(1)}'
        : '';

    if (key == _lastBakeKey) return;
    _lastBakeKey = key;

    if (!needsBlur) {
      _bakeGeneration++;
      if (_bakedBlurredImage != null) {
        final old = _bakedBlurredImage;
        _bakedBlurredImage = null;
        WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
      }
      return;
    }

    final gen = ++_bakeGeneration;
    _bakeBlurredPhoto(
      path: config.imagePath!,
      sigma: config.wallpaperBlur,
      generation: gen,
    );
  }

  /// 离屏烘焙一次模糊后的静态位图：
  /// 模糊图本身不含高频细节，先按 480px 宽解码再一次性高斯模糊烘焙，GPU 带宽直降 8 倍且肉眼无差。
  Future<void> _bakeBlurredPhoto({
    required String path,
    required double sigma,
    required int generation,
  }) async {
    try {
      final file = File(path);
      if (!await file.exists()) return;
      final bytes = await file.readAsBytes();
      if (!mounted || generation != _bakeGeneration) return;

      const targetWidth = 480;
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: targetWidth,
      );
      final frame = await codec.getNextFrame();
      final decoded = frame.image;
      codec.dispose();

      if (!mounted || generation != _bakeGeneration) {
        decoded.dispose();
        return;
      }

      final w = decoded.width;
      final h = decoded.height;
      // 480px 宽相对 1080px 屏幕缩放约 0.45，按比例折算 sigma 使视觉模糊强度一致
      final scaledSigma = (sigma * 0.45).clamp(0.5, 18.0);

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final paint = Paint()
        ..filterQuality = FilterQuality.low
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: scaledSigma,
          sigmaY: scaledSigma,
          tileMode: TileMode.clamp,
        );
      canvas.drawImage(decoded, Offset.zero, paint);
      final picture = recorder.endRecording();
      final baked = await picture.toImage(w, h);
      picture.dispose();
      decoded.dispose();

      if (!mounted || generation != _bakeGeneration) {
        baked.dispose();
        return;
      }

      final previous = _bakedBlurredImage;
      setState(() => _bakedBlurredImage = baked);
      if (previous != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final config = context.watch<WallpaperProvider>().config;
    if (!config.hasWallpaper) return const SizedBox.shrink();

    final isDark = Theme.of(context).brightness == Brightness.dark;
    _scheduleBakeIfNeeded(config, isDark);

    Widget baseLayer;
    if (config.hasCustomImage) {
      if (config.wallpaperBlur > 0.1 && _bakedBlurredImage != null) {
        baseLayer = RawImage(
          key: ValueKey(
            'baked_${config.imagePath}_${config.imageVersion}_${config.wallpaperBlur.toStringAsFixed(1)}',
          ),
          image: _bakedBlurredImage,
          fit: BoxFit.cover,
          width: double.infinity,
          height: double.infinity,
          filterQuality: FilterQuality.low,
        );
      } else {
        baseLayer = Image.file(
          File(config.imagePath!),
          key: ValueKey('wp_${config.imageVersion}_${config.imagePath}'),
          fit: BoxFit.cover,
          width: double.infinity,
          height: double.infinity,
          cacheWidth: 1080,
          gaplessPlayback: true,
          filterQuality: FilterQuality.low,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        );
      }
    } else {
      final preset = WallpaperPreset.byId(config.presetId)!;
      final colors = isDark ? preset.darkColors : preset.lightColors;
      // 渐变壁纸本身已极其柔和，直接单层线性渐变绘制（零模糊着色器、零多层叠加）
      baseLayer = DecoratedBox(
        key: ValueKey('preset_${config.presetId}_$isDark'),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: colors,
          ),
        ),
      );
    }

    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final overlayColor = config.overlayOpacity > 0.005
        ? (isDark ? Colors.black : Colors.white)
            .withValues(alpha: config.overlayOpacity)
        : Colors.transparent;

    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedSwitcher(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 220),
            switchInCurve: Curves.easeOut,
            switchOutCurve: Curves.easeIn,
            layoutBuilder: (currentChild, previousChildren) => Stack(
              fit: StackFit.expand,
              children: [
                ...previousChildren,
                ?currentChild,
              ],
            ),
            child: baseLayer,
          ),
          AnimatedContainer(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            color: overlayColor,
          ),
        ],
      ),
    );
  }
}
