import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/section_group.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/theme_mode_provider.dart';
import 'package:opennutritracker/core/utils/wallpaper_provider.dart';
import 'package:opennutritracker/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:provider/provider.dart';

/// 个性化壁纸与毛玻璃设置页：
/// 页面本身复用全局透明 Scaffold，拖动滑块时直接在本页实时预览固定壁纸与毛玻璃效果。
class WallpaperSettingsScreen extends StatefulWidget {
  const WallpaperSettingsScreen({super.key});

  @override
  State<WallpaperSettingsScreen> createState() =>
      _WallpaperSettingsScreenState();
}

class _WallpaperSettingsScreenState extends State<WallpaperSettingsScreen> {
  bool _picking = false;
  bool _syncAccentWithPreset = true;

  void _applyPresetAccent(Color accent) {
    final argb = accent.toARGB32();
    final settingsBloc = locator<SettingsBloc>();
    settingsBloc.setAccentColor(argb);
    settingsBloc.setUseMaterialYou(false);
    final themeProvider = context.read<ThemeModeProvider>();
    themeProvider.updateAccentColor(argb);
    themeProvider.updateUseMaterialYou(false);
    settingsBloc.add(LoadSettingsEvent());
  }

  Future<void> _pickFromGallery() async {
    if (_picking) return;
    HapticFeedback.lightImpact();
    setState(() => _picking = true);
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 92,
        maxWidth: 2160,
      );
      if (!mounted || picked == null) return;
      await context.read<WallpaperProvider>().setCustomImage(picked.path);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('打开相册失败，请检查相册权限')),
      );
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final wp = context.watch<WallpaperProvider>();
    final cfg = wp.config;
    final hasWallpaper = cfg.hasWallpaper;
    final dividerColor = Theme.of(context).dividerColor;

    return Scaffold(
      appBar: AppBar(
        title: const Text('壁纸与毛玻璃'),
        actions: [
          if (hasWallpaper)
            Padding(
              padding: const EdgeInsets.only(right: Dimens.spacing8),
              child: TextButton(
                onPressed: () {
                  HapticFeedback.lightImpact();
                  wp.clearWallpaper();
                },
                style: TextButton.styleFrom(
                  foregroundColor: scheme.error,
                  backgroundColor: scheme.error.withValues(alpha: 0.12),
                  padding: const EdgeInsets.symmetric(
                    horizontal: Dimens.spacing12,
                    vertical: 6,
                  ),
                ),
                child: const Text('关闭壁纸'),
              ),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          Dimens.spacing16,
          Dimens.spacing12,
          Dimens.spacing16,
          40,
        ),
        children: [
          // 实时玻璃效果示例卡片
          AppCard(
            borderRadius: Dimens.radiusL,
            padding: const EdgeInsets.all(Dimens.spacing16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: scheme.primary.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Icon(
                        Icons.auto_awesome_rounded,
                        color: scheme.primary,
                        size: 19,
                      ),
                    ),
                    const SizedBox(width: Dimens.spacing12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '实时毛玻璃预览',
                            style: text.titleSmall?.copyWith(
                              color: palette.textStrong,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            cfg.hasWallpaper
                                ? '壁纸固定不动 · 向上滑动页面即可体验沉浸视差'
                                : '选择相册照片或下方氛围壁纸即可开启毛玻璃效果',
                            style: text.bodySmall?.copyWith(
                              color: palette.textMuted,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Dimens.spacing12),
                Row(
                  children: [
                    _PreviewMetric(
                      label: '还可摄入',
                      value: '1,280',
                      unit: '千卡',
                      color: scheme.primary,
                      palette: palette,
                    ),
                    const SizedBox(width: Dimens.spacing8),
                    _PreviewMetric(
                      label: '蛋白质',
                      value: '86g',
                      unit: '/ 120g',
                      color: palette.proteinColor,
                      palette: palette,
                    ),
                    const SizedBox(width: Dimens.spacing8),
                    _PreviewMetric(
                      label: '碳水',
                      value: '142g',
                      unit: '/ 210g',
                      color: palette.carbsColor,
                      palette: palette,
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: Dimens.spacing20),
          SectionHeader(label: '壁纸来源', palette: palette),
          const SizedBox(height: Dimens.spacing8),
          AppCard(
            borderRadius: Dimens.radiusL,
            padding: const EdgeInsets.all(Dimens.spacing16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _picking ? null : _pickFromGallery,
                    icon: _picking
                        ? SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: scheme.onPrimary,
                            ),
                          )
                        : const Icon(Icons.photo_library_rounded, size: 19),
                    label: Text(
                      cfg.hasCustomImage ? '更换相册壁纸' : '从相册选择壁纸',
                    ),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(46),
                    ),
                  ),
                ),
                const SizedBox(height: Dimens.spacing16),
                Row(
                  children: [
                    Text(
                      '内置氛围渐变壁纸',
                      style: text.labelMedium?.copyWith(
                        color: palette.textMuted,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    InkWell(
                      borderRadius: BorderRadius.circular(99),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(
                          () => _syncAccentWithPreset = !_syncAccentWithPreset,
                        );
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _syncAccentWithPreset
                                  ? Icons.check_circle_rounded
                                  : Icons.circle_outlined,
                              size: 16,
                              color: _syncAccentWithPreset
                                  ? scheme.primary
                                  : palette.textMuted,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '联动推荐主题色',
                              style: text.labelSmall?.copyWith(
                                color: _syncAccentWithPreset
                                    ? scheme.primary
                                    : palette.textMuted,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Dimens.spacing12),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: WallpaperPreset.all.length,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 10,
                    childAspectRatio: 1.08,
                  ),
                  itemBuilder: (context, i) {
                    final preset = WallpaperPreset.all[i];
                    return _PresetTile(
                      preset: preset,
                      isDark: isDark,
                      selected: !cfg.hasCustomImage &&
                          cfg.presetId == preset.id,
                      scheme: scheme,
                      palette: palette,
                      onTap: () async {
                        HapticFeedback.selectionClick();
                        await wp.setPreset(preset.id);
                        if (_syncAccentWithPreset && mounted) {
                          _applyPresetAccent(preset.recommendedAccent);
                        }
                      },
                    );
                  },
                ),
              ],
            ),
          ),

          const SizedBox(height: Dimens.spacing20),
          SectionHeader(label: '快捷风格预设', palette: palette),
          const SizedBox(height: Dimens.spacing8),
          AppCard(
            borderRadius: Dimens.radiusL,
            padding: const EdgeInsets.all(Dimens.spacing12),
            child: Row(
              children: [
                Expanded(
                  child: _StyleChip(
                    label: '清透通透',
                    subtitle: '轻模糊 · 高透',
                    active: cfg.hasWallpaper &&
                        (cfg.cardOpacity - 0.56).abs() < 0.05 &&
                        cfg.wallpaperBlur <= 4,
                    scheme: scheme,
                    palette: palette,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      wp.updateEffects(
                        wallpaperBlur: 2.0,
                        glassBlur: 10.0,
                        cardOpacity: 0.56,
                        overlayOpacity: 0.10,
                      );
                    },
                  ),
                ),
                const SizedBox(width: Dimens.spacing8),
                Expanded(
                  child: _StyleChip(
                    label: '经典磨砂',
                    subtitle: '均衡质感',
                    active: cfg.hasWallpaper &&
                        (cfg.cardOpacity - 0.72).abs() < 0.05 &&
                        (cfg.glassBlur - 14).abs() < 3,
                    scheme: scheme,
                    palette: palette,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      wp.updateEffects(
                        wallpaperBlur: 6.0,
                        glassBlur: 14.0,
                        cardOpacity: 0.72,
                        overlayOpacity: 0.16,
                      );
                    },
                  ),
                ),
                const SizedBox(width: Dimens.spacing8),
                Expanded(
                  child: _StyleChip(
                    label: '柔和护眼',
                    subtitle: '强虚化 · 易读',
                    active: cfg.hasWallpaper &&
                        (cfg.cardOpacity - 0.84).abs() < 0.05 &&
                        cfg.wallpaperBlur >= 12,
                    scheme: scheme,
                    palette: palette,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      wp.updateEffects(
                        wallpaperBlur: 16.0,
                        glassBlur: 10.0,
                        cardOpacity: 0.84,
                        overlayOpacity: 0.28,
                      );
                    },
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: Dimens.spacing20),
          SectionHeader(label: '自定义模糊与毛玻璃参数', palette: palette),
          const SizedBox(height: Dimens.spacing8),
          AppCard(
            borderRadius: Dimens.radiusL,
            padding: const EdgeInsets.fromLTRB(
              Dimens.spacing16,
              Dimens.spacing16,
              Dimens.spacing16,
              Dimens.spacing12,
            ),
            child: Column(
              children: [
                _EffectSlider(
                  icon: Icons.blur_on_rounded,
                  iconColor: scheme.primary,
                  title: '背景模糊度',
                  subtitle: '虚化固定壁纸本身（离屏纹理缓存，滑动零掉帧）',
                  valueLabel: cfg.wallpaperBlur.round().toString(),
                  value: cfg.wallpaperBlur,
                  min: 0,
                  max: 30,
                  palette: palette,
                  scheme: scheme,
                  onChanged: (v) => wp.updateEffects(
                    wallpaperBlur: v,
                    persist: false,
                  ),
                  onChangeEnd: (v) => wp.updateEffects(
                    wallpaperBlur: v,
                    persist: true,
                  ),
                ),
                Divider(
                  height: Dimens.spacing16,
                  thickness: Dimens.hairline,
                  color: dividerColor,
                ),
                _EffectSlider(
                  icon: Icons.lens_blur_rounded,
                  iconColor: palette.carbsColor,
                  title: '卡片磨砂质感',
                  subtitle: '静态雾面柔光与玻璃高光棱边强度（零性能损耗）',
                  valueLabel: cfg.glassBlur.round().toString(),
                  value: cfg.glassBlur,
                  min: 0,
                  max: 24,
                  palette: palette,
                  scheme: scheme,
                  onChanged: (v) => wp.updateEffects(
                    glassBlur: v,
                    persist: false,
                  ),
                  onChangeEnd: (v) => wp.updateEffects(
                    glassBlur: v,
                    persist: true,
                  ),
                ),
                Divider(
                  height: Dimens.spacing16,
                  thickness: Dimens.hairline,
                  color: dividerColor,
                ),
                _EffectSlider(
                  icon: Icons.opacity_rounded,
                  iconColor: palette.fatColor,
                  title: '卡片不透明度',
                  subtitle: '越低越通透，越高文字对比度越强',
                  valueLabel: '${(cfg.cardOpacity * 100).round()}%',
                  value: cfg.cardOpacity,
                  min: 0.25,
                  max: 0.95,
                  palette: palette,
                  scheme: scheme,
                  onChanged: (v) => wp.updateEffects(
                    cardOpacity: v,
                    persist: false,
                  ),
                  onChangeEnd: (v) => wp.updateEffects(
                    cardOpacity: v,
                    persist: true,
                  ),
                ),
                Divider(
                  height: Dimens.spacing16,
                  thickness: Dimens.hairline,
                  color: dividerColor,
                ),
                _EffectSlider(
                  icon: Icons.dock_rounded,
                  iconColor: palette.proteinColor,
                  title: '底栏不透明度',
                  subtitle: '单独控制底部导航栏透明度，调到 100% 即完全不透',
                  valueLabel: '${(cfg.navOpacity * 100).round()}%',
                  value: cfg.navOpacity,
                  min: 0.40,
                  max: 1.00,
                  palette: palette,
                  scheme: scheme,
                  onChanged: (v) => wp.updateEffects(
                    navOpacity: v,
                    persist: false,
                  ),
                  onChangeEnd: (v) => wp.updateEffects(
                    navOpacity: v,
                    persist: true,
                  ),
                ),
                Divider(
                  height: Dimens.spacing16,
                  thickness: Dimens.hairline,
                  color: dividerColor,
                ),
                _EffectSlider(
                  icon: Icons.tonality_rounded,
                  iconColor: palette.textMuted,
                  title: '背景遮罩深浅',
                  subtitle: '在壁纸上叠加柔和半透明遮罩，避免花哨图片干扰阅读',
                  valueLabel: '${(cfg.overlayOpacity * 100).round()}%',
                  value: cfg.overlayOpacity,
                  min: 0.0,
                  max: 0.70,
                  palette: palette,
                  scheme: scheme,
                  onChanged: (v) => wp.updateEffects(
                    overlayOpacity: v,
                    persist: false,
                  ),
                  onChangeEnd: (v) => wp.updateEffects(
                    overlayOpacity: v,
                    persist: true,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PreviewMetric extends StatelessWidget {
  final String label;
  final String value;
  final String unit;
  final Color color;
  final AppPalette palette;

  const _PreviewMetric({
    required this.label,
    required this.value,
    required this.unit,
    required this.color,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final fill =
        Theme.of(context).inputDecorationTheme.fillColor ?? palette.surfaceMuted;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: Dimens.borderRadiusS,
          border: Border.all(
            color: Theme.of(context).dividerColor,
            width: Dimens.hairline,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: text.labelSmall?.copyWith(
                color: palette.textMuted,
                fontSize: 11,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              value,
              style: text.titleMedium?.copyWith(
                color: color,
                fontWeight: FontWeight.w800,
              ),
            ),
            Text(
              unit,
              style: text.bodySmall?.copyWith(
                color: palette.textMuted,
                fontSize: 10.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PresetTile extends StatelessWidget {
  final WallpaperPreset preset;
  final bool isDark;
  final bool selected;
  final ColorScheme scheme;
  final AppPalette palette;
  final VoidCallback onTap;

  const _PresetTile({
    required this.preset,
    required this.isDark,
    required this.selected,
    required this.scheme,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = isDark ? preset.darkColors : preset.lightColors;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Column(
        children: [
          Expanded(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: colors,
                ),
                border: Border.all(
                  color: selected
                      ? scheme.primary
                      : palette.border.withValues(alpha: 0.7),
                  width: selected ? 2.2 : 1.0,
                ),
              ),
              child: Stack(
                children: [
                  Positioned(
                    right: 7,
                    bottom: 7,
                    child: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: preset.recommendedAccent,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.85),
                          width: 1.3,
                        ),
                      ),
                    ),
                  ),
                  if (selected)
                    Center(
                      child: Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          color: scheme.primary,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.check_rounded,
                          color: scheme.onPrimary,
                          size: 15,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            preset.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: selected ? scheme.primary : palette.textMuted,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
          ),
        ],
      ),
    );
  }
}

class _StyleChip extends StatelessWidget {
  final String label;
  final String subtitle;
  final bool active;
  final ColorScheme scheme;
  final AppPalette palette;
  final VoidCallback onTap;

  const _StyleChip({
    required this.label,
    required this.subtitle,
    required this.active,
    required this.scheme,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final fill =
        Theme.of(context).inputDecorationTheme.fillColor ?? palette.surfaceMuted;
    return InkWell(
      onTap: onTap,
      borderRadius: Dimens.borderRadiusS,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        decoration: BoxDecoration(
          color: active ? scheme.primary : fill,
          borderRadius: Dimens.borderRadiusS,
          border: Border.all(
            color: active ? scheme.primary : Theme.of(context).dividerColor,
            width: Dimens.hairline,
          ),
        ),
        child: Column(
          children: [
            Text(
              label,
              style: text.labelMedium?.copyWith(
                color: active ? scheme.onPrimary : palette.textStrong,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: text.bodySmall?.copyWith(
                color: active
                    ? scheme.onPrimary.withValues(alpha: 0.84)
                    : palette.textMuted,
                fontSize: 10.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EffectSlider extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final AppPalette palette;
  final ColorScheme scheme;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  const _EffectSlider({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.palette,
    required this.scheme,
    required this.onChanged,
    required this.onChangeEnd,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, color: iconColor, size: 19),
            ),
            const SizedBox(width: Dimens.spacing12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: text.titleSmall?.copyWith(
                      color: palette.textStrong,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: text.bodySmall?.copyWith(
                      color: palette.textMuted,
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                valueLabel,
                style: text.labelMedium?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 4,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
          ),
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: onChanged,
            onChangeEnd: onChangeEnd,
          ),
        ),
      ],
    );
  }
}
