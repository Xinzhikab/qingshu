import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:opennutritracker/core/domain/entity/app_theme_entity.dart';
import 'package:opennutritracker/core/domain/entity/body_weight_unit_entity.dart';
import 'package:opennutritracker/core/domain/usecase/delete_all_user_data_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/section_group.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/utils/energy_unit_provider.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/core/utils/reload_diary_and_trends.dart';
import 'package:opennutritracker/core/utils/theme_mode_provider.dart';
import 'package:opennutritracker/core/utils/wallpaper_provider.dart';
import 'package:opennutritracker/features/cloud_sync/presentation/cloud_sync_page.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/features/home/data/pending_meal_photo_store.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/profile/presentation/bloc/profile_bloc.dart';
import 'package:opennutritracker/features/settings/data/app_update_service.dart';
import 'package:opennutritracker/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:opennutritracker/features/settings/presentation/screens/wallpaper_settings_screen.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/accent_colour_screen.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/app_update_dialog.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/diary_day_boundary_dialog.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/export_import_dialog.dart';
import 'package:opennutritracker/features/webdav/presentation/webdav_sync_page.dart';
import 'package:url_launcher/url_launcher.dart';

/// 精选强调色快选配置（与 6 套氛围主题色一一呼应，点选仅改主题色不覆盖相册壁纸）。
class _QuickAccentOption {
  final String name;
  final Color color;

  const _QuickAccentOption(this.name, this.color);
}

const List<_QuickAccentOption> _quickAccentOptions = [
  _QuickAccentOption('青岚', Color(0xFF1F7A70)),
  _QuickAccentOption('暖橘', Color(0xFFE06B3E)),
  _QuickAccentOption('靛蓝', Color(0xFF2B74DA)),
  _QuickAccentOption('樱粉', Color(0xFFD14F82)),
  _QuickAccentOption('松绿', Color(0xFF2E8555)),
  _QuickAccentOption('暮紫', Color(0xFF7357D6)),
];

/// 重构版「应用设置」页（MD3 × iOS 分组 × 120Hz 静态毛玻璃体系）：
/// 1. 主题与外观工坊：实时预览 + 外观模式 + 一键主题搭配套装 + 强调色快选 + 壁纸微调入口
/// 2. 计量单位：体重（公斤/斤/磅）+ 热量（千卡/千焦）
/// 3. 记录与显示偏好：餐食宏量营养条 + 先拍后记 + 每日结算时间（日界线）
/// 4. 数据与云同步：Health Connect + 轻数云同步 + WebDAV + 本地导入导出
/// 5. 应用与关于：检查更新（红点提醒）+ 关于轻数（动态跟随主题色）
/// 6. 独立危险操作隔离区：清空全部本地数据
class CleanSettingsScreen extends StatefulWidget {
  const CleanSettingsScreen({super.key});

  @override
  State<CleanSettingsScreen> createState() => _CleanSettingsScreenState();
}

class _CleanSettingsScreenState extends State<CleanSettingsScreen> {
  static const _githubUrl = AppUpdateService.repoUrl;

  late final SettingsBloc _settingsBloc;
  SettingsLoadedState? _cachedState;
  bool _snapLaterEnabled = true;
  bool _checkingUpdate = false;
  String _currentVersionLabel = '';

  @override
  void initState() {
    super.initState();
    _settingsBloc = locator<SettingsBloc>();
    if (_settingsBloc.state is SettingsLoadedState) {
      _cachedState = _settingsBloc.state as SettingsLoadedState;
    }
    _settingsBloc.add(LoadSettingsEvent());
    _loadSnapLaterFlag();
    _loadCurrentVersion();
  }

  Future<void> _loadCurrentVersion() async {
    final ver = await AppUpdateService.getCurrentVersionLabel();
    if (!mounted) return;
    setState(() => _currentVersionLabel = ver);
  }

  Future<void> _loadSnapLaterFlag() async {
    final enabled = await PendingMealPhotoStore.isEnabled();
    if (!mounted) return;
    setState(() => _snapLaterEnabled = enabled);
  }

  void _applyThemeMode(AppThemeEntity theme) {
    HapticFeedback.selectionClick();
    _settingsBloc.setAppTheme(theme);
    context.read<ThemeModeProvider>().updateTheme(theme);
    _settingsBloc.add(LoadSettingsEvent());
  }

  void _applyDefaultAccent() {
    HapticFeedback.selectionClick();
    _settingsBloc.setUseMaterialYou(false);
    _settingsBloc.setAccentColor(null);
    final provider = context.read<ThemeModeProvider>();
    provider.updateUseMaterialYou(false);
    provider.updateAccentColor(null);
    _settingsBloc.add(LoadSettingsEvent());
  }

  void _applyMaterialYou() {
    HapticFeedback.selectionClick();
    _settingsBloc.setUseMaterialYou(true);
    _settingsBloc.setAccentColor(null);
    final provider = context.read<ThemeModeProvider>();
    provider.updateUseMaterialYou(true);
    provider.updateAccentColor(null);
    _settingsBloc.add(LoadSettingsEvent());
  }

  void _applyAccentColor(Color color) {
    HapticFeedback.selectionClick();
    final argb = color.toARGB32();
    _settingsBloc.setAccentColor(argb);
    _settingsBloc.setUseMaterialYou(false);
    final provider = context.read<ThemeModeProvider>();
    provider.updateAccentColor(argb);
    provider.updateUseMaterialYou(false);
    _settingsBloc.add(LoadSettingsEvent());
  }

  Future<void> _applyPureThemePairing() async {
    HapticFeedback.selectionClick();
    await context.read<WallpaperProvider>().clearWallpaper();
    if (!mounted) return;
    _applyDefaultAccent();
  }

  Future<void> _applyPresetThemePairing(WallpaperPreset preset) async {
    HapticFeedback.selectionClick();
    await context.read<WallpaperProvider>().setPreset(preset.id);
    if (!mounted) return;
    _applyAccentColor(preset.recommendedAccent);
  }

  String _resolveAccentLabel(ThemeModeProvider themeProvider, bool isAndroid) {
    final argb = themeProvider.accentColor;
    if (argb != null) {
      for (final opt in _quickAccentOptions) {
        if (opt.color.toARGB32() == argb) return opt.name;
      }
      final hex = (argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();
      return '#$hex';
    }
    if (isAndroid && themeProvider.useMaterialYou) {
      return '随系统取色';
    }
    return '默认青岚';
  }

  String _themeModeLabel(AppThemeEntity mode) => switch (mode) {
    AppThemeEntity.system => '跟随系统',
    AppThemeEntity.dark => '深色模式',
    AppThemeEntity.light => '浅色模式',
  };

  String _formatDayBoundary(int hours, int minutes) {
    final hh = hours.toString().padLeft(2, '0');
    final mm = minutes.toString().padLeft(2, '0');
    if (hours == 0 && minutes == 0) return '$hh:$mm（午夜默认）';
    return '每日 $hh:$mm 结算';
  }

  Future<void> _openDayBoundaryDialog() async {
    HapticFeedback.lightImpact();
    await showDialog<void>(
      context: context,
      builder: (_) => DiaryDayBoundaryDialog(
        settingsBloc: _settingsBloc,
        homeBloc: locator<HomeBloc>(),
        diaryBloc: locator<DiaryBloc>(),
        calendarDayBloc: locator<CalendarDayBloc>(),
      ),
    );
  }

  Future<void> _checkForUpdates() async {
    if (_checkingUpdate) return;
    HapticFeedback.lightImpact();
    setState(() => _checkingUpdate = true);
    final result = await AppUpdateService.checkForUpdate();
    if (!mounted) return;
    setState(() => _checkingUpdate = false);

    if (result.hasUpdate && result.latest != null) {
      await showAppUpdateDialog(context, result);
      return;
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final hasError = result.errorMessage != null;

    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: palette.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 28),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: (hasError ? scheme.error : scheme.primary)
                      .withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Icon(
                  hasError
                      ? Icons.cloud_off_rounded
                      : Icons.check_circle_outline_rounded,
                  color: hasError ? scheme.error : scheme.primary,
                  size: 25,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                hasError ? '检查更新未完成' : '已是最新版本',
                style: text.titleMedium?.copyWith(
                  color: palette.textStrong,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                hasError
                    ? result.errorMessage!
                    : '当前版本 ${result.currentVersionLabel} 已是最新',
                textAlign: TextAlign.center,
                style: text.bodySmall?.copyWith(color: palette.textMuted),
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(44),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: const Text('知道了'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openGithub() async {
    HapticFeedback.lightImpact();
    final uri = Uri.parse(_githubUrl);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _confirmClearAll() async {
    HapticFeedback.mediumImpact();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空全部本地数据'),
        content: const Text(
          '将删除所有饮食、运动、体重和设置记录且无法恢复，建议先导出备份。确定继续吗？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            child: const Text('确认清空'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await locator<DeleteAllUserDataUsecase>().deleteAll();
      locator<HomeBloc>().add(const LoadItemsEvent());
      locator<ProfileBloc>().add(LoadProfileEvent());
      reloadDiaryAndTrends();
    }
  }

  void _showAboutSheet(AppPalette palette) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final accentDeep =
        Color.lerp(scheme.primary, Colors.black, 0.32) ?? scheme.primary;

    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 66,
              height: 66,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [scheme.primary, accentDeep],
                ),
              ),
              child: Icon(
                Icons.eco_rounded,
                color: scheme.onPrimary,
                size: 34,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '轻数',
              style: text.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(
              '本地优先 · 免费无限制的个人饮食、运动与日用管理',
              style: text.bodySmall?.copyWith(color: palette.textMuted),
            ),
            const SizedBox(height: 16),
            AppCard(
              borderRadius: 18,
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  if (_currentVersionLabel.isNotEmpty) ...[
                    Row(
                      children: [
                        Text(
                          '当前版本',
                          style: text.labelMedium
                              ?.copyWith(color: palette.textMuted),
                        ),
                        const Spacer(),
                        Text(
                          _currentVersionLabel,
                          style: text.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                  Row(
                    children: [
                      Text(
                        '作者 / 定制维护',
                        style: text.labelMedium
                            ?.copyWith(color: palette.textMuted),
                      ),
                      const Spacer(),
                      Text(
                        'Xinzhikab',
                        style: text.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Text(
                        '数据存储',
                        style: text.labelMedium
                            ?.copyWith(color: palette.textMuted),
                      ),
                      const Spacer(),
                      Text(
                        '100% 手机本地离线',
                        style: text.labelLarge?.copyWith(color: scheme.primary),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton.icon(
                onPressed: _openGithub,
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: const Text('访问 GitHub 主页 · Xinzhikab'),
                style: FilledButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final isAndroid = Theme.of(context).platform == TargetPlatform.android;
    final themeProvider = context.watch<ThemeModeProvider>();
    final wp = context.watch<WallpaperProvider>();
    final wpCfg = wp.config;
    final hasWallpaper = wpCfg.hasWallpaper;

    final appBarBg = hasWallpaper
        ? (isDark ? const Color(0xFF151A1A) : Colors.white)
            .withValues(alpha: isDark ? 0.72 : 0.80)
        : null;
    final appBarBorderColor = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.white.withValues(alpha: 0.65);

    return Scaffold(
      appBar: AppBar(
        title: const Text('应用设置'),
        backgroundColor: appBarBg,
        bottom: hasWallpaper
            ? PreferredSize(
                preferredSize: const Size.fromHeight(0.8),
                child: Container(height: 0.8, color: appBarBorderColor),
              )
            : null,
      ),
      body: BlocBuilder<SettingsBloc, SettingsState>(
        bloc: _settingsBloc,
        builder: (context, rawState) {
          if (rawState is SettingsLoadedState) {
            _cachedState = rawState;
          }
          final state = _cachedState;
          if (state == null) {
            return const Center(child: CircularProgressIndicator());
          }

          final activePreset = WallpaperPreset.byId(wpCfg.presetId);
          final accentLabel = _resolveAccentLabel(themeProvider, isAndroid);
          final wallpaperSubtitle = wpCfg.hasCustomImage
              ? '相册壁纸 · 卡片 ${(wpCfg.cardOpacity * 100).round()}% · 底栏 ${(wpCfg.navOpacity * 100).round()}%'
              : activePreset != null
                  ? '${activePreset.name} · 卡片 ${(wpCfg.cardOpacity * 100).round()}% · 底栏 ${(wpCfg.navOpacity * 100).round()}%'
                  : '未开启 · 支持相册照片与 120Hz 静态毛玻璃';

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
            children: [
              // 1. 外观与主题搭配工坊
              SectionHeader(label: '外观与主题搭配', palette: palette),
              const SizedBox(height: 10),
              _ThemeStudioCard(
                palette: palette,
                scheme: scheme,
                text: text,
                isDark: isDark,
                isAndroid: isAndroid,
                appTheme: themeProvider.appTheme,
                themeModeLabel: _themeModeLabel(themeProvider.appTheme),
                accentLabel: accentLabel,
                accentArgb: themeProvider.accentColor,
                useMaterialYou: themeProvider.useMaterialYou,
                wallpaperConfig: wpCfg,
                onSelectThemeMode: _applyThemeMode,
                onSelectPurePairing: _applyPureThemePairing,
                onSelectPresetPairing: _applyPresetThemePairing,
                onSelectDefaultAccent: _applyDefaultAccent,
                onSelectMaterialYou: _applyMaterialYou,
                onSelectAccentColor: _applyAccentColor,
                onOpenMoreColors: () {
                  HapticFeedback.lightImpact();
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const AccentColourScreen(),
                    ),
                  );
                },
              ),
              const SizedBox(height: 10),
              AppCard(
                borderRadius: 22,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                onTap: () {
                  HapticFeedback.lightImpact();
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const WallpaperSettingsScreen(),
                    ),
                  );
                },
                child: Row(
                  children: [
                    _WallpaperMiniPreview(
                      config: wpCfg,
                      isDark: isDark,
                      scheme: scheme,
                      palette: palette,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '壁纸与毛玻璃微调',
                            style: text.titleSmall?.copyWith(
                              color: palette.textStrong,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            wallpaperSubtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.bodySmall?.copyWith(
                              color: palette.textMuted,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: palette.textMuted,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),

              // 2. 计量单位
              SectionHeader(label: '计量单位', palette: palette),
              const SizedBox(height: 10),
              SectionGroup(
                palette: palette,
                tiles: [
                  _SegmentedSettingRow<BodyWeightUnit>(
                    icon: Icons.monitor_weight_outlined,
                    iconColor: scheme.primary,
                    title: '体重单位',
                    value: state.bodyWeightUnit,
                    options: const [
                      (BodyWeightUnit.kg, '公斤'),
                      (BodyWeightUnit.jin, '斤'),
                      (BodyWeightUnit.lb, '磅'),
                    ],
                    palette: palette,
                    scheme: scheme,
                    onChanged: (unit) {
                      HapticFeedback.selectionClick();
                      _settingsBloc.setBodyWeightUnit(unit);
                      locator<ProfileBloc>().add(LoadProfileEvent());
                      locator<HomeBloc>().add(const LoadItemsEvent());
                      reloadDiaryAndTrends();
                      _settingsBloc.add(LoadSettingsEvent());
                    },
                  ),
                  _SegmentedSettingRow<bool>(
                    icon: Icons.bolt_rounded,
                    iconColor: palette.fatColor,
                    title: '热量单位',
                    value: state.usesKilojoules,
                    options: const [
                      (false, '千卡'),
                      (true, '千焦'),
                    ],
                    palette: palette,
                    scheme: scheme,
                    onChanged: (toKj) {
                      HapticFeedback.selectionClick();
                      _settingsBloc.setUsesKilojoules(toKj);
                      context
                          .read<EnergyUnitProvider>()
                          .updateUsesKilojoules(toKj);
                      _settingsBloc.add(LoadSettingsEvent());
                    },
                  ),
                ],
              ),
              const SizedBox(height: 22),

              // 3. 记录与显示偏好
              SectionHeader(label: '记录与显示偏好', palette: palette),
              const SizedBox(height: 10),
              SectionGroup(
                palette: palette,
                tiles: [
                  _SettingsSwitchRow(
                    icon: Icons.view_agenda_outlined,
                    iconColor: scheme.primary,
                    title: '餐食卡片显示营养条',
                    subtitle: '在首页早/午/晚/加餐下方显示碳水、蛋白、脂肪条形图',
                    value: state.showMealMacros,
                    palette: palette,
                    onChanged: (v) async {
                      HapticFeedback.selectionClick();
                      await _settingsBloc.setShowMealMacros(v);
                      _settingsBloc.add(LoadSettingsEvent());
                      locator<HomeBloc>().add(const LoadItemsEvent());
                    },
                  ),
                  _SettingsSwitchRow(
                    icon: Icons.photo_camera_back_outlined,
                    iconColor: palette.carbsColor,
                    title: '先拍后记（稍后补记）',
                    subtitle: '外出先拍照暂存，有空在首页待补记队列一键补录',
                    value: _snapLaterEnabled,
                    palette: palette,
                    onChanged: (v) async {
                      HapticFeedback.selectionClick();
                      setState(() => _snapLaterEnabled = v);
                      await PendingMealPhotoStore.setEnabled(v);
                    },
                  ),
                  _SettingsNavRow(
                    icon: Icons.schedule_rounded,
                    iconColor: palette.fatColor,
                    title: '每日结算时间（日界线）',
                    subtitle: _formatDayBoundary(
                      state.dayStartOffsetHours,
                      state.dayStartOffsetMinutes,
                    ),
                    palette: palette,
                    onTap: _openDayBoundaryDialog,
                  ),
                ],
              ),
              const SizedBox(height: 22),

              // 4. 数据与云同步
              SectionHeader(label: '数据与云同步', palette: palette),
              const SizedBox(height: 10),
              SectionGroup(
                palette: palette,
                tiles: [
                  _SettingsNavRow(
                    icon: Icons.favorite_rounded,
                    iconColor: palette.proteinColor,
                    title: 'Health Connect 热量同步',
                    subtitle: '自动读取手表/手环每日活动消耗，按日覆盖更新',
                    palette: palette,
                    onTap: () {
                      HapticFeedback.lightImpact();
                      Navigator.of(context).pushNamed(
                        NavigationOptions.healthSyncRoute,
                      );
                    },
                  ),
                  _SettingsNavRow(
                    icon: Icons.cloud_done_rounded,
                    iconColor: scheme.primary,
                    title: '轻数云同步与快照',
                    subtitle: '自动增量双向合并、历史快照还原与结伴饮食共享',
                    palette: palette,
                    onTap: () {
                      HapticFeedback.lightImpact();
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const CloudSyncPage(),
                        ),
                      );
                    },
                  ),
                  _SettingsNavRow(
                    icon: Icons.cloud_sync_rounded,
                    iconColor: palette.carbsColor,
                    title: 'WebDAV 云备份与结伴',
                    subtitle: '备份数据到坚果云/NAS，并按账户名结伴分析对象饮食',
                    palette: palette,
                    onTap: () {
                      HapticFeedback.lightImpact();
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const WebDavSyncPage(),
                        ),
                      );
                    },
                  ),
                  _SettingsNavRow(
                    icon: Icons.import_export_rounded,
                    iconColor: palette.textMuted,
                    title: '导入与导出本地备份',
                    subtitle: '将全部饮食与体重数据打包备份到本地文件',
                    palette: palette,
                    onTap: () {
                      HapticFeedback.lightImpact();
                      showDialog<void>(
                        context: context,
                        builder: (_) => const ExportImportDialog(),
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 22),

              // 5. 应用与关于
              SectionHeader(label: '应用与关于', palette: palette),
              const SizedBox(height: 10),
              SectionGroup(
                palette: palette,
                tiles: [
                  ValueListenableBuilder<AppUpdateCheckResult?>(
                    valueListenable: AppUpdateService.latestAvailable,
                    builder: (context, updateInfo, _) {
                      final hasNew = updateInfo?.hasUpdate == true &&
                          updateInfo?.latest != null;
                      return _SettingsNavRow(
                        icon: Icons.system_update_rounded,
                        iconColor: scheme.primary,
                        title: '检查更新',
                        titleBadge: hasNew
                            ? Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFE5484D),
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Text(
                                  '新版本 ${updateInfo!.latest!.tagName}',
                                  style: text.labelSmall?.copyWith(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 10.5,
                                  ),
                                ),
                              )
                            : null,
                        subtitle: _currentVersionLabel.isEmpty
                            ? '启动自动检测 · 多线路应用内一键更新'
                            : '当前版本 $_currentVersionLabel · 多线路一键更新',
                        palette: palette,
                        trailing: _checkingUpdate
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (hasNew)
                                    Container(
                                      width: 8,
                                      height: 8,
                                      margin: const EdgeInsets.only(right: 6),
                                      decoration: const BoxDecoration(
                                        color: Color(0xFFE5484D),
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                  Icon(
                                    Icons.chevron_right_rounded,
                                    color: palette.textMuted,
                                  ),
                                ],
                              ),
                        onTap: _checkForUpdates,
                      );
                    },
                  ),
                  _SettingsNavRow(
                    icon: Icons.info_outline_rounded,
                    iconColor: palette.carbsColor,
                    title: '关于 轻数',
                    subtitle: 'Xinzhikab/qingshu · 本地优先开源项目',
                    palette: palette,
                    onTap: () => _showAboutSheet(palette),
                  ),
                ],
              ),
              const SizedBox(height: 22),

              // 6. 独立危险操作隔离区（防止误触）
              AppCard(
                borderRadius: 22,
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: _SettingsNavRow(
                  icon: Icons.delete_forever_outlined,
                  iconColor: scheme.error,
                  title: '清空全部本地数据',
                  titleColor: scheme.error,
                  subtitle: '删除全部饮食、运动与体重记录，建议先导出备份',
                  palette: palette,
                  trailing: Icon(
                    Icons.warning_amber_rounded,
                    size: 19,
                    color: scheme.error.withValues(alpha: 0.78),
                  ),
                  onTap: _confirmClearAll,
                ),
              ),
              const SizedBox(height: 18),
              Center(
                child: Text(
                  _currentVersionLabel.isEmpty
                      ? '轻数 · 100% 本地优先'
                      : '轻数 $_currentVersionLabel · 100% 本地优先',
                  style: text.labelSmall?.copyWith(
                    color: hasWallpaper
                        ? palette.textStrong.withValues(alpha: 0.72)
                        : palette.textMuted.withValues(alpha: 0.75),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 顶部「主题与外观工坊」综合卡片：
/// 集当前风格预览、亮暗模式三段切换、一键成套主题搭配与强调色快选于一体。
class _ThemeStudioCard extends StatelessWidget {
  final AppPalette palette;
  final ColorScheme scheme;
  final TextTheme text;
  final bool isDark;
  final bool isAndroid;
  final AppThemeEntity appTheme;
  final String themeModeLabel;
  final String accentLabel;
  final int? accentArgb;
  final bool useMaterialYou;
  final WallpaperConfig wallpaperConfig;
  final ValueChanged<AppThemeEntity> onSelectThemeMode;
  final VoidCallback onSelectPurePairing;
  final ValueChanged<WallpaperPreset> onSelectPresetPairing;
  final VoidCallback onSelectDefaultAccent;
  final VoidCallback onSelectMaterialYou;
  final ValueChanged<Color> onSelectAccentColor;
  final VoidCallback onOpenMoreColors;

  const _ThemeStudioCard({
    required this.palette,
    required this.scheme,
    required this.text,
    required this.isDark,
    required this.isAndroid,
    required this.appTheme,
    required this.themeModeLabel,
    required this.accentLabel,
    required this.accentArgb,
    required this.useMaterialYou,
    required this.wallpaperConfig,
    required this.onSelectThemeMode,
    required this.onSelectPurePairing,
    required this.onSelectPresetPairing,
    required this.onSelectDefaultAccent,
    required this.onSelectMaterialYou,
    required this.onSelectAccentColor,
    required this.onOpenMoreColors,
  });

  @override
  Widget build(BuildContext context) {
    final activePreset = WallpaperPreset.byId(wallpaperConfig.presetId);
    final isPureActive = !wallpaperConfig.hasWallpaper &&
        accentArgb == null &&
        !(isAndroid && useMaterialYou);
    final isDefaultAccentActive =
        accentArgb == null && !(isAndroid && useMaterialYou);
    final isMaterialYouActive =
        isAndroid && accentArgb == null && useMaterialYou;

    final dividerColor = wallpaperConfig.hasWallpaper
        ? (isDark ? Colors.white : Colors.black)
            .withValues(alpha: isDark ? 0.08 : 0.06)
        : palette.border.withValues(alpha: 0.55);

    final previewGradientColors = activePreset != null
        ? (isDark ? activePreset.darkColors : activePreset.lightColors)
        : [
            scheme.primary.withValues(alpha: isDark ? 0.24 : 0.14),
            palette.carbsColor.withValues(alpha: isDark ? 0.14 : 0.08),
          ];

    return AppCard(
      borderRadius: 22,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ① 当前主题实时状态条
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: previewGradientColors,
              ),
              border: Border.all(
                color: scheme.primary.withValues(alpha: isDark ? 0.34 : 0.24),
                width: 0.9,
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.palette_rounded,
                    color: scheme.onPrimary,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '当前主题搭配',
                        style: text.titleSmall?.copyWith(
                          color: palette.textStrong,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        '$themeModeLabel · $accentLabel${activePreset != null ? ' · ${activePreset.name}' : (wallpaperConfig.hasCustomImage ? ' · 相册壁纸' : ' · 纯净画布')}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodySmall?.copyWith(
                          color: palette.textStrong.withValues(alpha: 0.72),
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: scheme.primary,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        accentLabel,
                        style: text.labelSmall?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w800,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          // ② 亮暗外观三段切换
          Row(
            children: [
              Expanded(
                child: _ThemeModeChip(
                  label: '跟随系统',
                  icon: Icons.brightness_auto_rounded,
                  selected: appTheme == AppThemeEntity.system,
                  palette: palette,
                  scheme: scheme,
                  onTap: () => onSelectThemeMode(AppThemeEntity.system),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _ThemeModeChip(
                  label: '浅色模式',
                  icon: Icons.light_mode_rounded,
                  selected: appTheme == AppThemeEntity.light,
                  palette: palette,
                  scheme: scheme,
                  onTap: () => onSelectThemeMode(AppThemeEntity.light),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _ThemeModeChip(
                  label: '深色模式',
                  icon: Icons.dark_mode_rounded,
                  selected: appTheme == AppThemeEntity.dark,
                  palette: palette,
                  scheme: scheme,
                  onTap: () => onSelectThemeMode(AppThemeEntity.dark),
                ),
              ),
            ],
          ),

          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Divider(height: 1, thickness: 0.8, color: dividerColor),
          ),

          // ③ 一键主题搭配套装（壁纸 + 协调强调色联动）
          Row(
            children: [
              Text(
                '一键主题搭配',
                style: text.labelLarge?.copyWith(
                  color: palette.textStrong,
                  fontWeight: FontWeight.w700,
                  fontSize: 13.5,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '壁纸与主色同步切换',
                style: text.bodySmall?.copyWith(
                  color: palette.textMuted,
                  fontSize: 11.5,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 98,
            child: ListView(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              children: [
                _ThemePairingCard(
                  title: '纯净素雅',
                  subtitle: '无壁纸',
                  colors: isDark
                      ? const [Color(0xFF161C1C), Color(0xFF1F2828)]
                      : const [Color(0xFFF3F7F6), Color(0xFFE4EEEC)],
                  accentDot: isDark
                      ? AppPalette.dark.accent
                      : AppPalette.light.accent,
                  selected: isPureActive,
                  isDark: isDark,
                  scheme: scheme,
                  palette: palette,
                  onTap: onSelectPurePairing,
                ),
                for (final preset in WallpaperPreset.all) ...[
                  const SizedBox(width: 9),
                  _ThemePairingCard(
                    title: preset.name,
                    subtitle: preset.subtitle,
                    colors: isDark ? preset.darkColors : preset.lightColors,
                    accentDot: preset.recommendedAccent,
                    selected: !wallpaperConfig.hasCustomImage &&
                        wallpaperConfig.presetId == preset.id,
                    isDark: isDark,
                    scheme: scheme,
                    palette: palette,
                    onTap: () => onSelectPresetPairing(preset),
                  ),
                ],
              ],
            ),
          ),

          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Divider(height: 1, thickness: 0.8, color: dividerColor),
          ),

          // ④ 强调色自由快选（只换主题色，保留现有壁纸）
          Row(
            children: [
              Text(
                '主题强调色',
                style: text.labelLarge?.copyWith(
                  color: palette.textStrong,
                  fontWeight: FontWeight.w700,
                  fontSize: 13.5,
                ),
              ),
              const Spacer(),
              InkWell(
                onTap: onOpenMoreColors,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '更多配色',
                        style: text.labelMedium?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w700,
                          fontSize: 12.5,
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 16,
                        color: scheme.primary,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              children: [
                _AccentDotButton(
                  tooltip: '默认青岚',
                  color: isDark
                      ? AppPalette.dark.accent
                      : AppPalette.light.accent,
                  selected: isDefaultAccentActive,
                  icon: Icons.eco_rounded,
                  palette: palette,
                  onTap: onSelectDefaultAccent,
                ),
                if (isAndroid) ...[
                  const SizedBox(width: 10),
                  _AccentDotButton(
                    tooltip: '跟随系统取色',
                    color: scheme.primary,
                    selected: isMaterialYouActive,
                    isOutlineStyle: !isMaterialYouActive,
                    icon: Icons.auto_awesome_rounded,
                    palette: palette,
                    onTap: onSelectMaterialYou,
                  ),
                ],
                for (final opt in _quickAccentOptions) ...[
                  const SizedBox(width: 10),
                  _AccentDotButton(
                    tooltip: opt.name,
                    color: opt.color,
                    selected: accentArgb == opt.color.toARGB32(),
                    palette: palette,
                    onTap: () => onSelectAccentColor(opt.color),
                  ),
                ],
                const SizedBox(width: 10),
                _AccentDotButton(
                  tooltip: '自定义配色',
                  color: palette.surfaceMuted,
                  selected: false,
                  isOutlineStyle: true,
                  icon: Icons.add_rounded,
                  iconColorOverride: palette.textStrong,
                  palette: palette,
                  onTap: onOpenMoreColors,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ThemeModeChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final AppPalette palette;
  final ColorScheme scheme;
  final VoidCallback onTap;

  const _ThemeModeChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.palette,
    required this.scheme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Material(
      color: selected
          ? scheme.primary.withValues(alpha: 0.15)
          : palette.surfaceMuted.withValues(alpha: 0.65),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? scheme.primary.withValues(alpha: 0.72)
                  : Colors.transparent,
              width: 1.2,
            ),
          ),
          child: Column(
            children: [
              Icon(
                icon,
                size: 20,
                color: selected ? scheme.primary : palette.textMuted,
              ),
              const SizedBox(height: 5),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.labelMedium?.copyWith(
                  fontSize: 12,
                  color: selected ? scheme.primary : palette.textStrong,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThemePairingCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final List<Color> colors;
  final Color accentDot;
  final bool selected;
  final bool isDark;
  final ColorScheme scheme;
  final AppPalette palette;
  final VoidCallback onTap;

  const _ThemePairingCard({
    required this.title,
    required this.subtitle,
    required this.colors,
    required this.accentDot,
    required this.selected,
    required this.isDark,
    required this.scheme,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 82,
        child: Column(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              height: 58,
              width: 82,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(15),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: colors,
                ),
                border: Border.all(
                  color: selected
                      ? scheme.primary
                      : palette.border.withValues(alpha: 0.75),
                  width: selected ? 2.2 : 1.0,
                ),
              ),
              child: Stack(
                children: [
                  // 微缩毛玻璃小卡装饰，直观表达搭配后的层次感
                  Positioned(
                    left: 8,
                    right: 8,
                    bottom: 8,
                    child: Container(
                      height: 19,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      decoration: BoxDecoration(
                        color: (isDark ? const Color(0xFF1A2020) : Colors.white)
                            .withValues(alpha: isDark ? 0.72 : 0.78),
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(
                          color: Colors.white.withValues(
                            alpha: isDark ? 0.16 : 0.72,
                          ),
                          width: 0.6,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: accentDot,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Container(
                              height: 4,
                              decoration: BoxDecoration(
                                color: accentDot.withValues(alpha: 0.42),
                                borderRadius: BorderRadius.circular(99),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (selected)
                    Positioned(
                      right: 5,
                      top: 5,
                      child: Container(
                        width: 18,
                        height: 18,
                        decoration: BoxDecoration(
                          color: scheme.primary,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.check_rounded,
                          size: 12,
                          color: scheme.onPrimary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 5),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.labelSmall?.copyWith(
                fontSize: 11.5,
                color: selected ? scheme.primary : palette.textStrong,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
              ),
            ),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.bodySmall?.copyWith(
                fontSize: 10,
                color: palette.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AccentDotButton extends StatelessWidget {
  final String tooltip;
  final Color color;
  final bool selected;
  final bool isOutlineStyle;
  final IconData? icon;
  final Color? iconColorOverride;
  final AppPalette palette;
  final VoidCallback onTap;

  const _AccentDotButton({
    required this.tooltip,
    required this.color,
    required this.selected,
    this.isOutlineStyle = false,
    this.icon,
    this.iconColorOverride,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fg = iconColorOverride ??
        (isOutlineStyle ? color : AppPalette.readableOn(color));
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: 40,
          height: 40,
          padding: const EdgeInsets.all(2.5),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: selected ? palette.textStrong : Colors.transparent,
              width: 2.0,
            ),
          ),
          child: Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isOutlineStyle ? palette.surfaceMuted : color,
              border: Border.all(
                color: isOutlineStyle
                    ? palette.border
                    : Colors.black.withValues(alpha: 0.08),
                width: 0.8,
              ),
            ),
            child: selected
                ? Icon(
                    Icons.check_rounded,
                    size: 18,
                    color: AppPalette.readableOn(color),
                  )
                : (icon != null ? Icon(icon, size: 17, color: fg) : null),
          ),
        ),
      ),
    );
  }
}

class _WallpaperMiniPreview extends StatelessWidget {
  final WallpaperConfig config;
  final bool isDark;
  final ColorScheme scheme;
  final AppPalette palette;

  const _WallpaperMiniPreview({
    required this.config,
    required this.isDark,
    required this.scheme,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final preset = WallpaperPreset.byId(config.presetId);
    if (config.hasCustomImage) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(11),
        child: SizedBox(
          width: 38,
          height: 38,
          child: Image.file(
            File(config.imagePath!),
            fit: BoxFit.cover,
            cacheWidth: 120,
            errorBuilder: (_, _, _) => _fallbackIcon(),
          ),
        ),
      );
    }
    if (preset != null) {
      return Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(11),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isDark ? preset.darkColors : preset.lightColors,
          ),
          border: Border.all(
            color: scheme.primary.withValues(alpha: 0.45),
            width: 1,
          ),
        ),
        child: Icon(
          Icons.blur_on_rounded,
          size: 19,
          color: scheme.primary,
        ),
      );
    }
    return _fallbackIcon();
  }

  Widget _fallbackIcon() => Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: scheme.primary.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Icon(
          Icons.wallpaper_rounded,
          color: scheme.primary,
          size: 20,
        ),
      );
}

class _IconBadge extends StatelessWidget {
  final IconData icon;
  final Color color;

  const _IconBadge({required this.icon, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Icon(icon, color: color, size: 19),
    );
  }
}

class _SettingsNavRow extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final Color? titleColor;
  final Widget? titleBadge;
  final String? subtitle;
  final Widget? trailing;
  final AppPalette palette;
  final VoidCallback onTap;

  const _SettingsNavRow({
    required this.icon,
    required this.iconColor,
    required this.title,
    this.titleColor,
    this.titleBadge,
    this.subtitle,
    this.trailing,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            _IconBadge(icon: icon, color: iconColor),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.titleSmall?.copyWith(
                            color: titleColor ?? palette.textStrong,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (titleBadge != null) ...[
                        const SizedBox(width: 8),
                        titleBadge!,
                      ],
                    ],
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(
                        color: palette.textMuted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            trailing ??
                Icon(
                  Icons.chevron_right_rounded,
                  color: palette.textMuted,
                ),
          ],
        ),
      ),
    );
  }
}

class _SettingsSwitchRow extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final bool value;
  final AppPalette palette;
  final ValueChanged<bool> onChanged;

  const _SettingsSwitchRow({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.palette,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            _IconBadge(icon: icon, color: iconColor),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: text.titleSmall?.copyWith(
                      color: palette.textStrong,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: text.bodySmall?.copyWith(
                      color: palette.textMuted,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Switch.adaptive(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}

class _SegmentedSettingRow<T> extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final T value;
  final List<(T, String)> options;
  final AppPalette palette;
  final ColorScheme scheme;
  final ValueChanged<T> onChanged;

  const _SegmentedSettingRow({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.value,
    required this.options,
    required this.palette,
    required this.scheme,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          _IconBadge(icon: icon, color: iconColor),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              style: text.titleSmall?.copyWith(
                color: palette.textStrong,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: palette.surfaceMuted.withValues(alpha: 0.78),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (optionValue, label) in options)
                  GestureDetector(
                    onTap: () => onChanged(optionValue),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: value == optionValue
                            ? scheme.primary
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Text(
                        label,
                        style: text.labelMedium?.copyWith(
                          fontSize: 12.5,
                          color: value == optionValue
                              ? scheme.onPrimary
                              : palette.textMuted,
                          fontWeight: value == optionValue
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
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
