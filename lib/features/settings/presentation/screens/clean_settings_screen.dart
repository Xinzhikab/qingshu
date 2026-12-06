import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:opennutritracker/core/domain/entity/app_theme_entity.dart';
import 'package:opennutritracker/core/domain/entity/body_weight_unit_entity.dart';
import 'package:opennutritracker/core/domain/usecase/delete_all_user_data_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/section_group.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/energy_unit_provider.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/reload_diary_and_trends.dart';
import 'package:opennutritracker/core/utils/theme_mode_provider.dart';
import 'package:opennutritracker/core/utils/wallpaper_provider.dart';
import 'package:opennutritracker/features/home/data/pending_meal_photo_store.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/profile/presentation/bloc/profile_bloc.dart';
import 'package:opennutritracker/features/settings/data/app_update_service.dart';
import 'package:opennutritracker/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:opennutritracker/features/settings/presentation/screens/wallpaper_settings_screen.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/app_update_dialog.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/export_import_dialog.dart';
import 'package:opennutritracker/features/cloud_sync/presentation/cloud_sync_page.dart';
import 'package:opennutritracker/features/webdav/presentation/webdav_sync_page.dart';
import 'package:url_launcher/url_launcher.dart';

/// 精简纯系统设置页（零功能重复，MD3 × iOS 分组风格）：
/// 1. 外观主题：三栏图标卡片（跟随系统 / 深色 / 浅色），舒展不拥挤
/// 2. 计量单位：独立双胶囊切换（体重 kg/lb、热量 千卡/千焦）
/// 3. 本地数据与备份、清空数据、专属「关于 轻数（Xinzhikab）」
class CleanSettingsScreen extends StatefulWidget {
  const CleanSettingsScreen({super.key});

  @override
  State<CleanSettingsScreen> createState() => _CleanSettingsScreenState();
}

class _CleanSettingsScreenState extends State<CleanSettingsScreen> {
  static const _githubUrl = AppUpdateService.repoUrl;

  late final SettingsBloc _settingsBloc;
  bool _snapLaterEnabled = true;
  bool _checkingUpdate = false;
  String _currentVersionLabel = '';

  @override
  void initState() {
    super.initState();
    _settingsBloc = locator<SettingsBloc>()..add(LoadSettingsEvent());
    _loadSnapLaterFlag();
    _loadCurrentVersion();
  }

  Future<void> _loadCurrentVersion() async {
    final ver = await AppUpdateService.getCurrentVersionLabel();
    if (!mounted) return;
    setState(() => _currentVersionLabel = ver);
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
                width: 46,
                height: 46,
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
                  size: 24,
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
                    minimumSize: const Size.fromHeight(42),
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

  Future<void> _loadSnapLaterFlag() async {
    final enabled = await PendingMealPhotoStore.isEnabled();
    if (!mounted) return;
    setState(() => _snapLaterEnabled = enabled);
  }

  Future<void> _openGithub() async {
    HapticFeedback.lightImpact();
    final uri = Uri.parse(_githubUrl);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _confirmClearAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空全部本地数据'),
        content: const Text('将删除所有饮食、运动、体重和设置记录且无法恢复，建议先导出备份。确定继续吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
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
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [scheme.primary, const Color(0xFF124B47)],
                ),
              ),
              child: const Icon(Icons.eco_rounded, color: Colors.white, size: 34),
            ),
            const SizedBox(height: 12),
            Text('轻数',
                style: text.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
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
                  Row(
                    children: [
                      Text('作者 / 定制维护',
                          style: text.labelMedium
                              ?.copyWith(color: palette.textMuted)),
                      const Spacer(),
                      Text('Xinzhikab',
                          style: text.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Text('数据存储',
                          style: text.labelMedium
                              ?.copyWith(color: palette.textMuted)),
                      const Spacer(),
                      Text('100% 手机本地离线',
                          style: text.labelLarge?.copyWith(color: scheme.primary)),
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

    return Scaffold(
      appBar: AppBar(title: const Text('应用设置')),
      body: BlocBuilder<SettingsBloc, SettingsState>(
        bloc: _settingsBloc,
        builder: (context, state) {
          if (state is! SettingsLoadedState) {
            return const Center(child: CircularProgressIndicator());
          }

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
            children: [
              // 1. 外观主题（三栏舒展卡片）
              SectionHeader(label: '外观主题', palette: palette),
              const SizedBox(height: 10),
              AppCard(
                borderRadius: 20,
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Expanded(
                      child: _ThemeTile(
                        label: '跟随系统',
                        icon: Icons.brightness_auto_rounded,
                        selected: state.appTheme == AppThemeEntity.system,
                        palette: palette,
                        scheme: scheme,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          _settingsBloc.setAppTheme(AppThemeEntity.system);
                          context
                              .read<ThemeModeProvider>()
                              .updateTheme(AppThemeEntity.system);
                          _settingsBloc.add(LoadSettingsEvent());
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _ThemeTile(
                        label: '深色模式',
                        icon: Icons.dark_mode_rounded,
                        selected: state.appTheme == AppThemeEntity.dark,
                        palette: palette,
                        scheme: scheme,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          _settingsBloc.setAppTheme(AppThemeEntity.dark);
                          context
                              .read<ThemeModeProvider>()
                              .updateTheme(AppThemeEntity.dark);
                          _settingsBloc.add(LoadSettingsEvent());
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _ThemeTile(
                        label: '浅色模式',
                        icon: Icons.light_mode_rounded,
                        selected: state.appTheme == AppThemeEntity.light,
                        palette: palette,
                        scheme: scheme,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          _settingsBloc.setAppTheme(AppThemeEntity.light);
                          context
                              .read<ThemeModeProvider>()
                              .updateTheme(AppThemeEntity.light);
                          _settingsBloc.add(LoadSettingsEvent());
                        },
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              // 个性化固定壁纸与毛玻璃入口
              Builder(
                builder: (context) {
                  final wp = context.watch<WallpaperProvider>();
                  final cfg = wp.config;
                  final statusText = cfg.hasWallpaper
                      ? '已开启 · 背景模糊 ${cfg.wallpaperBlur.round()} · 毛玻璃 ${cfg.glassBlur.round()}'
                      : '自定义相册壁纸、背景模糊与卡片毛玻璃';
                  return AppCard(
                    borderRadius: 20,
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
                        _badge(
                          Icons.wallpaper_rounded,
                          const Color(0xFF8E6CEF),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '个性化壁纸与毛玻璃',
                                style: text.titleSmall?.copyWith(
                                  color: palette.textStrong,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                statusText,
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
                  );
                },
              ),
              const SizedBox(height: 20),

              // 2. 计量单位（独立双胶囊，零拥挤）
              SectionHeader(label: '计量单位', palette: palette),
              const SizedBox(height: 10),
              AppCard(
                borderRadius: 20,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Row(
                        children: [
                          _badge(
                            Icons.monitor_weight_outlined,
                            const Color(0xFF45B889),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              '体重单位',
                              style: text.titleSmall?.copyWith(
                                color: palette.textStrong,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              color: palette.surfaceMuted,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (final (unit, label) in [
                                  (BodyWeightUnit.kg, '公斤'),
                                  (BodyWeightUnit.jin, '斤'),
                                  (BodyWeightUnit.lb, '磅'),
                                ])
                                  GestureDetector(
                                    onTap: () {
                                      HapticFeedback.selectionClick();
                                      _settingsBloc.setBodyWeightUnit(unit);
                                      locator<ProfileBloc>()
                                          .add(LoadProfileEvent());
                                      locator<HomeBloc>()
                                          .add(const LoadItemsEvent());
                                      reloadDiaryAndTrends();
                                      _settingsBloc.add(LoadSettingsEvent());
                                    },
                                    child: AnimatedContainer(
                                      duration:
                                          const Duration(milliseconds: 160),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 11,
                                        vertical: 6,
                                      ),
                                      decoration: BoxDecoration(
                                        color: state.bodyWeightUnit == unit
                                            ? palette.surface
                                            : Colors.transparent,
                                        borderRadius: BorderRadius.circular(9),
                                        boxShadow: state.bodyWeightUnit == unit
                                            ? [
                                                BoxShadow(
                                                  color: Colors.black
                                                      .withValues(alpha: 0.06),
                                                  blurRadius: 4,
                                                  offset: const Offset(0, 1),
                                                ),
                                              ]
                                            : null,
                                      ),
                                      child: Text(
                                        label,
                                        style: text.labelMedium?.copyWith(
                                          color: state.bodyWeightUnit == unit
                                              ? scheme.primary
                                              : palette.textMuted,
                                          fontWeight:
                                              state.bodyWeightUnit == unit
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
                    ),
                    Divider(
                      height: 1,
                      color: palette.border.withValues(alpha: 0.45),
                    ),
                    _UnitRow(
                      icon: Icons.bolt_rounded,
                      iconColor: const Color(0xFFE5A93B),
                      title: '热量单位',
                      leftLabel: '千卡 kcal',
                      rightLabel: '千焦 kJ',
                      rightSelected: state.usesKilojoules,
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
                    Divider(
                      height: 1,
                      color: palette.border.withValues(alpha: 0.45),
                    ),
                    SwitchListTile.adaptive(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 4,
                      ),
                      secondary: _badge(
                        Icons.view_agenda_outlined,
                        const Color(0xFF45B889),
                      ),
                      title: Text('餐食卡片显示营养条', style: text.titleSmall),
                      subtitle: Text(
                        '在首页早/午/晚/加餐卡片下方显示三色宏量条形图',
                        style:
                            text.bodySmall?.copyWith(color: palette.textMuted),
                      ),
                      value: state.showMealMacros,
                      onChanged: (v) async {
                        HapticFeedback.selectionClick();
                        await _settingsBloc.setShowMealMacros(v);
                        _settingsBloc.add(LoadSettingsEvent());
                        locator<HomeBloc>().add(const LoadItemsEvent());
                      },
                    ),
                    Divider(
                      height: 1,
                      color: palette.border.withValues(alpha: 0.45),
                    ),
                    SwitchListTile.adaptive(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 4,
                      ),
                      secondary: _badge(
                        Icons.photo_camera_back_outlined,
                        const Color(0xFF5B8DEF),
                      ),
                      title: Text('先拍后记（稍后补记）', style: text.titleSmall),
                      subtitle: Text(
                        '外出先拍照暂存，有空在首页待补记队列一键补录',
                        style:
                            text.bodySmall?.copyWith(color: palette.textMuted),
                      ),
                      value: _snapLaterEnabled,
                      onChanged: (v) async {
                        HapticFeedback.selectionClick();
                        setState(() => _snapLaterEnabled = v);
                        await PendingMealPhotoStore.setEnabled(v);
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // 3. 本地数据与备份
              SectionHeader(label: '云端同步与数据备份', palette: palette),
              const SizedBox(height: 10),
              SectionGroup(
                palette: palette,
                tiles: [
                  ListTile(
                    leading: _badge(
                      Icons.favorite_rounded,
                      const Color(0xFFE95D6F),
                    ),
                    title: Text('Health Connect 热量同步', style: text.titleSmall),
                    subtitle: Text(
                      '自动读取手表/手环每日活动消耗，按日覆盖更新',
                      style: text.bodySmall?.copyWith(color: palette.textMuted),
                    ),
                    trailing: Icon(
                      Icons.chevron_right_rounded,
                      color: palette.textMuted,
                    ),
                    onTap: () {
                      HapticFeedback.lightImpact();
                      Navigator.of(context).pushNamed(
                        NavigationOptions.healthSyncRoute,
                      );
                    },
                  ),
                  ListTile(
                    leading: _badge(
                      Icons.cloud_done_rounded,
                      const Color(0xFF1F9D8B),
                    ),
                    title: Text('轻数云同步与快照', style: text.titleSmall),
                    subtitle: Text(
                      '自动全量增量双向合并、历史快照还原与结伴饮食共享',
                      style: text.bodySmall?.copyWith(color: palette.textMuted),
                    ),
                    trailing: Icon(Icons.chevron_right_rounded,
                        color: palette.textMuted),
                    onTap: () {
                      HapticFeedback.lightImpact();
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const CloudSyncPage(),
                        ),
                      );
                    },
                  ),
                  ListTile(
                    leading: _badge(
                      Icons.cloud_sync_rounded,
                      const Color(0xFF2FA97A),
                    ),
                    title: Text('WebDAV 云备份与结伴', style: text.titleSmall),
                    subtitle: Text(
                      '备份数据到坚果云/NAS，并按账户名结伴分析对象饮食',
                      style: text.bodySmall?.copyWith(color: palette.textMuted),
                    ),
                    trailing: Icon(Icons.chevron_right_rounded,
                        color: palette.textMuted),
                    onTap: () {
                      HapticFeedback.lightImpact();
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const WebDavSyncPage(),
                        ),
                      );
                    },
                  ),
                  ListTile(
                    leading: _badge(
                      Icons.import_export_rounded,
                      const Color(0xFF4D8DF6),
                    ),
                    title: Text('导入与导出备份', style: text.titleSmall),
                    subtitle: Text(
                      '将全部饮食与体重数据打包备份到本地文件',
                      style: text.bodySmall?.copyWith(color: palette.textMuted),
                    ),
                    trailing: Icon(Icons.chevron_right_rounded,
                        color: palette.textMuted),
                    onTap: () {
                      HapticFeedback.lightImpact();
                      showDialog<void>(
                        context: context,
                        builder: (_) => const ExportImportDialog(),
                      );
                    },
                  ),
                  ListTile(
                    leading: _badge(
                      Icons.delete_forever_outlined,
                      Theme.of(context).colorScheme.error,
                    ),
                    title: Text(
                      '清空全部本地数据',
                      style: text.titleSmall?.copyWith(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                    onTap: _confirmClearAll,
                  ),
                ],
              ),
              const SizedBox(height: 20),

              // 4. 关于 轻数
              SectionHeader(label: '关于', palette: palette),
              const SizedBox(height: 10),
              SectionGroup(
                palette: palette,
                tiles: [
                  ValueListenableBuilder<AppUpdateCheckResult?>(
                    valueListenable: AppUpdateService.latestAvailable,
                    builder: (context, updateInfo, _) {
                      final hasNew =
                          updateInfo?.hasUpdate == true && updateInfo?.latest != null;
                      return ListTile(
                        leading: _badge(
                          Icons.system_update_rounded,
                          const Color(0xFF45B889),
                        ),
                        title: Row(
                          children: [
                            Text('检查更新', style: text.titleSmall),
                            if (hasNew) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 7, vertical: 2),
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
                              ),
                            ],
                          ],
                        ),
                        subtitle: Text(
                          _currentVersionLabel.isEmpty
                              ? '启动自动检测 · 多线路应用内一键更新'
                              : '当前版本 $_currentVersionLabel · 多线路应用内一键更新',
                          style:
                              text.bodySmall?.copyWith(color: palette.textMuted),
                        ),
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
                  ListTile(
                    leading: _badge(
                      Icons.info_outline_rounded,
                      const Color(0xFF2BA89C),
                    ),
                    title: Text('关于 轻数', style: text.titleSmall),
                    subtitle: Text(
                      'Xinzhikab/qingshu · GitHub 开源主页',
                      style: text.bodySmall?.copyWith(color: palette.textMuted),
                    ),
                    trailing: Icon(Icons.chevron_right_rounded,
                        color: palette.textMuted),
                    onTap: () => _showAboutSheet(palette),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _badge(IconData icon, Color color) {
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: Dimens.borderRadiusS,
      ),
      child: Icon(icon, color: color, size: 20),
    );
  }
}

class _ThemeTile extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final AppPalette palette;
  final ColorScheme scheme;
  final VoidCallback onTap;

  const _ThemeTile({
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
          ? scheme.primary.withValues(alpha: 0.16)
          : palette.surfaceMuted,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? scheme.primary.withValues(alpha: 0.7)
                  : Colors.transparent,
              width: 1.2,
            ),
          ),
          child: Column(
            children: [
              Icon(
                icon,
                size: 22,
                color: selected ? scheme.primary : palette.textMuted,
              ),
              const SizedBox(height: 6),
              Text(
                label,
                style: text.labelMedium?.copyWith(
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

class _UnitRow extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String leftLabel;
  final String rightLabel;
  final bool rightSelected;
  final AppPalette palette;
  final ColorScheme scheme;
  final ValueChanged<bool> onChanged;

  const _UnitRow({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.leftLabel,
    required this.rightLabel,
    required this.rightSelected,
    required this.palette,
    required this.scheme,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: iconColor.withValues(alpha: 0.14),
              borderRadius: Dimens.borderRadiusS,
            ),
            child: Icon(icon, color: iconColor, size: 19),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              style: text.titleSmall?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: palette.surfaceMuted,
              borderRadius: BorderRadius.circular(11),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _pill(leftLabel, !rightSelected, () => onChanged(false), text),
                _pill(rightLabel, rightSelected, () => onChanged(true), text),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _pill(
    String label,
    bool active,
    VoidCallback onTap,
    TextTheme text,
  ) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: active
              ? scheme.primary.withValues(alpha: 0.20)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: text.labelSmall?.copyWith(
            color: active ? scheme.primary : palette.textMuted,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
