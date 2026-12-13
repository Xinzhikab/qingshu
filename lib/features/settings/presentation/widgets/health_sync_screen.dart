import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:logging/logging.dart';
import 'package:opennutritracker/core/data/data_source/health/health_connect_workout_reader.dart';
import 'package:opennutritracker/core/data/data_source/health/health_sync_preferences.dart';
import 'package:opennutritracker/core/data/repository/health_import_repository.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/health_full_sync_service.dart';
import 'package:opennutritracker/core/domain/usecase/import_workouts_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/section_group.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/reload_diary_and_trends.dart';
import 'package:opennutritracker/core/utils/safe_url_launcher.dart';
import 'package:opennutritracker/core/utils/url_const.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/health_disclosure_dialog.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// Product name of the platform health store.
String get healthPlatformName =>
    Platform.isIOS ? 'Apple Health' : 'Health Connect';

/// Whether the platform health store reads body fat.
bool get healthStoreReadsBodyFat => true;

/// Full Health Connect / Apple Health bi-directional sync center built with
/// 轻数's static frosted-glass `AppCard` system.
class HealthSyncScreen extends StatefulWidget {
  const HealthSyncScreen({super.key});

  @override
  State<HealthSyncScreen> createState() => _HealthSyncScreenState();
}

class _HealthSyncScreenState extends State<HealthSyncScreen> {
  final _log = Logger('HealthSyncScreen');

  bool _loading = true;
  bool _isAvailable = false;
  bool _busy = false;
  bool _importEnabled = false;
  DateTime? _lastImportAt;

  HealthSyncPreferences _prefs = const HealthSyncPreferences();
  HealthPermissionStatus _permStatus = HealthPermissionStatus.empty;
  HealthFullSyncResult? _lastResult;
  HealthTodaySnapshot _snapshot = HealthTodaySnapshot.empty;

  HealthFullSyncService? get _fullSync =>
      locator.isRegistered<HealthFullSyncService>()
      ? locator<HealthFullSyncService>()
      : null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = locator<HealthImportRepository>();
    final isAvailable = await repo.isAvailable();
    final config = await locator<GetConfigUsecase>().getConfig();

    HealthSyncPreferences prefs = const HealthSyncPreferences();
    try {
      prefs = await HealthSyncPreferences.load();
    } catch (_) {}

    var permStatus = HealthPermissionStatus.empty;
    var snapshot = HealthTodaySnapshot.empty;
    final fullSync = _fullSync;
    if (isAvailable && Platform.isAndroid && fullSync != null) {
      permStatus = await fullSync.getPermissionStatus();
      if (permStatus.anyGranted) {
        snapshot = await fullSync.readTodaySnapshot();
      }
    }

    if (!mounted) return;
    setState(() {
      _isAvailable = isAvailable;
      _importEnabled = config.healthImportEnabled;
      _lastImportAt = config.healthLastImportAt;
      _prefs = prefs;
      _permStatus = permStatus;
      _snapshot = snapshot;
      _loading = false;
    });
  }

  Future<void> _updatePrefs(HealthSyncPreferences next) async {
    HapticFeedback.selectionClick();
    final previous = _prefs;
    setState(() {
      _busy = true;
      _prefs = next;
      _lastResult = null;
    });
    try {
      await next.save();
      final snapshot = await _fullSync?.readTodaySnapshot();
      if (mounted && snapshot != null) setState(() => _snapshot = snapshot);
    } catch (e) {
      _log.warning('Failed to persist HealthSyncPreferences: $e');
      if (mounted) {
        setState(() => _prefs = previous);
        _showMessage('同步设置保存失败，请重试');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _onAutoImportChanged(bool enabled) async {
    HapticFeedback.lightImpact();
    if (!enabled) {
      setState(() => _importEnabled = false);
      await locator<SettingsBloc>().setHealthImportEnabled(false);
      return;
    }

    if (!await _confirmDisclosure()) return;

    setState(() => _busy = true);
    try {
      bool granted;
      HealthPermissionStatus permStatus = _permStatus;
      final fullSync = _fullSync;
      if (Platform.isAndroid && fullSync != null) {
        permStatus = await fullSync.requestAllPermissions();
        granted = permStatus.anyGranted;
      } else {
        granted = await locator<HealthImportRepository>().requestPermissions();
      }

      if (!mounted) return;
      if (!granted) {
        setState(() {
          _importEnabled = false;
          _permStatus = permStatus;
        });
        _showMessage(
          S.of(context).healthSyncPermissionDeniedLabel(healthPlatformName),
        );
        return;
      }

      await locator<SettingsBloc>().setHealthImportEnabled(true);
      if (!mounted) return;
      setState(() {
        _importEnabled = true;
        _permStatus = permStatus;
      });
      await _runFullSync(reportResult: true);
    } catch (error, stackTrace) {
      _log.warning('Enabling Health Connect sync failed', error, stackTrace);
      if (!mounted) return;
      setState(() => _importEnabled = false);
      _showMessage(
        S.of(context).healthSyncPermissionDeniedLabel(healthPlatformName),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _onRequestAllPermissionsPressed() async {
    HapticFeedback.lightImpact();
    final fullSync = _fullSync;
    if (fullSync == null) return;
    setState(() => _busy = true);
    try {
      final status = await fullSync.requestAllPermissions();
      final snapshot = status.anyGranted
          ? await fullSync.readTodaySnapshot()
          : HealthTodaySnapshot.empty;
      if (!mounted) return;
      setState(() {
        _permStatus = status;
        _snapshot = snapshot;
      });
      if (status.anyGranted) {
        if (!_importEnabled) {
          await locator<SettingsBloc>().setHealthImportEnabled(true);
          if (mounted) setState(() => _importEnabled = true);
        }
        _showMessage(
          '已授权 ${status.grantedCount}/${status.totalCount} 项 Health Connect 权限',
        );
        await _runFullSync(reportResult: false);
      } else {
        _showMessage('未获得 Health Connect 权限，请在系统健康连接中勾选允许');
      }
    } catch (e, st) {
      _log.warning('Requesting Health Connect permissions failed', e, st);
      if (mounted) {
        _showMessage('无法拉起 Health Connect 权限页，请确认系统已安装健康连接');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _onSyncNowPressed() async {
    HapticFeedback.lightImpact();
    setState(() => _busy = true);
    try {
      await _runFullSync(reportResult: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runFullSync({bool reportResult = true}) async {
    try {
      final fullSync = _fullSync;
      if (Platform.isAndroid && fullSync != null) {
        final result = await fullSync.syncNow();
        await _reloadConfigFields();
        if (!mounted) return;
        setState(() {
          _lastResult = result;
          _snapshot = result.snapshot;
          _permStatus = result.permissionStatus;
        });
        if (reportResult) {
          _showMessage(result.toSummaryMessage());
        }
        if (result.hasLocalChanges) {
          _notifyAppDataChanged();
        }
      } else {
        final imported = await locator<ImportWorkoutsUsecase>().importNow();
        await _reloadConfigFields();
        if (!mounted) return;
        if (reportResult) {
          _showMessage(S.of(context).healthSyncImportedCountLabel(imported));
        }
        if (imported > 0) {
          _notifyAppDataChanged();
        }
      }
    } catch (error, stackTrace) {
      _log.warning('Health Connect sync failed', error, stackTrace);
      if (!mounted) return;
      setState(() {
        _lastResult = null;
        _snapshot = const HealthTodaySnapshot(failed: true);
      });
      _showMessage('同步失败，请检查健康连接后重试');
    }
  }

  void _notifyAppDataChanged() {
    locator<HomeBloc>().add(const LoadItemsEvent());
    locator<DiaryBloc>().add(const LoadDiaryYearEvent());
    locator<CalendarDayBloc>().add(RefreshCalendarDayEvent());
    reloadDiaryAndTrends();
  }

  Future<void> _reloadConfigFields() async {
    final config = await locator<GetConfigUsecase>().getConfig();
    if (!mounted) return;
    setState(() {
      _lastImportAt = config.healthLastImportAt;
    });
  }

  Future<bool> _confirmDisclosure() async {
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const HealthDisclosureDialog(),
    );
    return accepted ?? false;
  }

  Future<void> _openPrivacyPolicy() async {
    final url = URLConst.privacyPolicyFor(
      Localizations.localeOf(context).languageCode,
    );
    if (await tryLaunchExternalUrl(url)) return;
    if (mounted) {
      _showMessage(S.of(context).errorOpeningBrowser);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  String _formatLastSync(BuildContext context, DateTime dt) {
    return DateFormat('MM-dd HH:mm').format(dt);
  }

  Widget _iconBadge(IconData icon, Color color) => Container(
    width: 36,
    height: 36,
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(11),
    ),
    child: Icon(icon, size: 19, color: color),
  );

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final s = S.of(context);
    final canEdit = _isAvailable && _importEnabled && !_busy;

    return Scaffold(
      appBar: AppBar(title: Text(healthPlatformName)),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(
                Dimens.spacing16,
                Dimens.spacing12,
                Dimens.spacing16,
                40,
              ),
              children: [
                if (!_isAvailable)
                  AppCard(
                    borderRadius: Dimens.radiusL,
                    padding: const EdgeInsets.all(Dimens.spacing16),
                    child: Row(
                      children: [
                        _iconBadge(Icons.info_outline_rounded, scheme.error),
                        const SizedBox(width: Dimens.spacing12),
                        Expanded(
                          child: Text(
                            s.healthSyncUnavailableLabel,
                            style: text.bodyMedium?.copyWith(
                              color: palette.textStrong,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (!_isAvailable) const SizedBox(height: Dimens.spacing16),

                // 1. 顶部连接状态与今日实时看板（毛玻璃卡片）
                _buildDashboardCard(context, palette, scheme, text, canEdit),
                const SizedBox(height: Dimens.spacing20),

                // 2. 总开关与读取模块
                SectionHeader(label: '从 Health Connect 自动读取', palette: palette),
                const SizedBox(height: Dimens.spacing8),
                SectionGroup(
                  palette: palette,
                  borderRadius: Dimens.radiusL,
                  tiles: [
                    Semantics(
                      identifier: 'health-sync-auto-import',
                      child: SwitchListTile.adaptive(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 4,
                        ),
                        secondary: _iconBadge(
                          Icons.sync_rounded,
                          scheme.primary,
                        ),
                        title: Text(
                          '开启自动双向同步',
                          style: text.titleSmall?.copyWith(
                            color: palette.textStrong,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          '打开或切回轻数时自动同步手表/手环数据并更新今日进度',
                          style: text.bodySmall?.copyWith(
                            color: palette.textMuted,
                            fontSize: 12,
                          ),
                        ),
                        value: _importEnabled,
                        onChanged: _isAvailable && !_busy
                            ? _onAutoImportChanged
                            : null,
                      ),
                    ),
                    _buildToggleTile(
                      palette: palette,
                      text: text,
                      icon: Icons.local_fire_department_rounded,
                      color: palette.proteinColor,
                      title: '每日活动消耗热量',
                      subtitle: '读取全天活动消耗（不含基础代谢），按日原地覆盖更新',
                      value: _prefs.readActiveCalories,
                      enabled: canEdit,
                      onChanged: (v) =>
                          _updatePrefs(_prefs.copyWith(readActiveCalories: v)),
                    ),
                    _buildToggleTile(
                      palette: palette,
                      text: text,
                      icon: Icons.directions_run_rounded,
                      color: scheme.primary,
                      title: '单次运动训练记录',
                      subtitle: '无全天活动热量时自动导入跑步/力量等单次训练，防重复计算',
                      value: _prefs.readWorkouts,
                      enabled: canEdit,
                      onChanged: (v) =>
                          _updatePrefs(_prefs.copyWith(readWorkouts: v)),
                    ),
                    _buildToggleTile(
                      palette: palette,
                      text: text,
                      icon: Icons.directions_walk_rounded,
                      color: palette.carbsColor,
                      title: '今日步数',
                      subtitle: '在看板实时读取今日去重步数',
                      value: _prefs.readSteps,
                      enabled: canEdit,
                      onChanged: (v) =>
                          _updatePrefs(_prefs.copyWith(readSteps: v)),
                    ),
                    _buildToggleTile(
                      palette: palette,
                      text: text,
                      icon: Icons.monitor_weight_rounded,
                      color: palette.fatColor,
                      title: '体重与体脂率',
                      subtitle: '自动同步体脂秤记录到「体重历史记录」与档案体重',
                      value: _prefs.readWeight,
                      enabled: canEdit,
                      onChanged: (v) =>
                          _updatePrefs(_prefs.copyWith(readWeight: v)),
                    ),
                    _buildToggleTile(
                      palette: palette,
                      text: text,
                      icon: Icons.water_drop_rounded,
                      color: palette.carbsColor,
                      title: '饮水量',
                      subtitle: '自动读取外部 App 饮水记录并同步到今日喝水进度',
                      value: _prefs.readHydration,
                      enabled: canEdit,
                      onChanged: (v) =>
                          _updatePrefs(_prefs.copyWith(readHydration: v)),
                    ),
                  ],
                ),
                const SizedBox(height: Dimens.spacing20),

                // 3. 从轻数写入 Health Connect
                SectionHeader(label: '从轻数写入 Health Connect', palette: palette),
                const SizedBox(height: Dimens.spacing8),
                SectionGroup(
                  palette: palette,
                  borderRadius: Dimens.radiusL,
                  tiles: [
                    _buildToggleTile(
                      palette: palette,
                      text: text,
                      icon: Icons.restaurant_rounded,
                      color: palette.fatColor,
                      title: '饮食热量与三大营养素',
                      subtitle: '将轻数近 7 天餐食的千卡、碳水、蛋白、脂肪回写系统健康',
                      value: _prefs.writeNutrition,
                      enabled: canEdit,
                      onChanged: (v) =>
                          _updatePrefs(_prefs.copyWith(writeNutrition: v)),
                    ),
                    _buildToggleTile(
                      palette: palette,
                      text: text,
                      icon: Icons.fitness_center_rounded,
                      color: palette.proteinColor,
                      title: '手动运动记录',
                      subtitle: '仅回写轻数内手动记录的运动，不回写已导入的外部运动',
                      value: _prefs.writeExercise,
                      enabled: canEdit,
                      onChanged: (v) =>
                          _updatePrefs(_prefs.copyWith(writeExercise: v)),
                    ),
                    _buildToggleTile(
                      palette: palette,
                      text: text,
                      icon: Icons.scale_rounded,
                      color: scheme.primary,
                      title: '体重记录',
                      subtitle: '将轻数内记录的体重历史同步回写到 Health Connect',
                      value: _prefs.writeWeight,
                      enabled: canEdit,
                      onChanged: (v) =>
                          _updatePrefs(_prefs.copyWith(writeWeight: v)),
                    ),
                    _buildToggleTile(
                      palette: palette,
                      text: text,
                      icon: Icons.local_drink_rounded,
                      color: palette.carbsColor,
                      title: '饮水记录',
                      subtitle: '将轻数每日记录的饮水量汇总回写到 Health Connect',
                      value: _prefs.writeHydration,
                      enabled: canEdit,
                      onChanged: (v) =>
                          _updatePrefs(_prefs.copyWith(writeHydration: v)),
                    ),
                  ],
                ),
                const SizedBox(height: Dimens.spacing20),

                // 4. 隐私说明
                SectionHeader(label: '隐私说明', palette: palette),
                const SizedBox(height: Dimens.spacing8),
                SectionGroup(
                  palette: palette,
                  borderRadius: Dimens.radiusL,
                  tiles: [
                    Semantics(
                      identifier: 'health-sync-privacy-policy',
                      child: ListTile(
                        leading: _iconBadge(
                          Icons.privacy_tip_outlined,
                          palette.textMuted,
                        ),
                        title: Text(
                          s.privacyPolicyLabel,
                          style: text.titleSmall?.copyWith(
                            color: palette.textStrong,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          '所有健康数据仅保存在手机本地，不上传第三方服务器',
                          style: text.bodySmall?.copyWith(
                            color: palette.textMuted,
                            fontSize: 12,
                          ),
                        ),
                        trailing: Icon(
                          Icons.chevron_right_rounded,
                          color: palette.textMuted,
                        ),
                        onTap: _openPrivacyPolicy,
                      ),
                    ),
                  ],
                ),
              ],
            ),
    );
  }

  Widget _buildDashboardCard(
    BuildContext context,
    AppPalette palette,
    ColorScheme scheme,
    TextTheme text,
    bool canEdit,
  ) {
    final activeKcal = _snapshot.activeCaloriesKcal;
    final totalKcal = _snapshot.totalCaloriesKcal;
    final steps = _snapshot.steps;
    final weight = _snapshot.latestWeightKg;
    final result = _lastResult;
    String metric(
      bool enabled,
      String permission,
      String? value, {
      bool alternate = false,
    }) {
      if (!enabled) return '已关闭';
      if (_snapshot.failed) return '同步失败';
      if (Platform.isAndroid && !_permStatus.has(permission) && !alternate) {
        return '未授权';
      }
      return value ?? '暂无数据';
    }

    final weightStatus = !_prefs.writeWeight
        ? '已关闭'
        : result?.failures.contains('体重写回') == true
        ? '同步失败'
        : !_permStatus.has('WRITE_WEIGHT')
        ? '未授权'
        : result == null
        ? '待同步'
        : result.weightsExported == 0
        ? '暂无数据'
        : '已向 Health Connect 提交 ${result.weightsExported} 条';
    final water = _snapshot.hydrationMl;

    final permBadgeColor = _permStatus.allGranted
        ? scheme.primary
        : (_permStatus.anyGranted ? palette.fatColor : scheme.error);
    final permLabel = Platform.isAndroid
        ? (_permStatus.totalCount == 0
              ? '权限状态未知'
              : !_permStatus.anyGranted
              ? '未授权'
              : _permStatus.allGranted
              ? '已授权'
              : '部分授权 ${_permStatus.grantedCount}/${_permStatus.totalCount}')
        : (_importEnabled ? '已连接' : '未连接');

    return AppCard(
      borderRadius: Dimens.radiusL,
      padding: const EdgeInsets.all(Dimens.spacing16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _iconBadge(Icons.favorite_rounded, palette.proteinColor),
              const SizedBox(width: Dimens.spacing12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '今日健康连接看板',
                      style: text.titleMedium?.copyWith(
                        color: palette.textStrong,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _lastImportAt == null
                          ? '尚未执行同步'
                          : '上次同步：${_formatLastSync(context, _lastImportAt!)}',
                      style: text.bodySmall?.copyWith(
                        color: palette.textMuted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: permBadgeColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  permLabel,
                  style: text.labelSmall?.copyWith(
                    color: permBadgeColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: Dimens.spacing12),
          if (Platform.isAndroid)
            Text('体重写回：$weightStatus', style: text.bodySmall),
          if (result != null && result.failures.isNotEmpty)
            Text(
              '同步失败：${result.failures.join('、')}',
              style: text.bodySmall?.copyWith(color: scheme.error),
            ),
          // 2x2 统一等高今日实时指标网格
          Row(
            children: [
              Expanded(
                child: _metricTile(
                  scheme: scheme,
                  palette: palette,
                  text: text,
                  label: '今日活动消耗',
                  value: metric(
                    _prefs.readActiveCalories,
                    'READ_ACTIVE_CALORIES_BURNED',
                    activeKcal == null || activeKcal == 0
                        ? null
                        : '${activeKcal.round()} kcal',
                    alternate: _permStatus.has('READ_TOTAL_CALORIES_BURNED'),
                  ),
                  hint: !_prefs.readActiveCalories
                      ? '已停止读取'
                      : (totalKcal ?? 0) > 0
                      ? (activeKcal ?? 0) > 0
                            ? '按短时总消耗估算'
                            : '全天总消耗未计入'
                      : '不含基础代谢',
                  accent: palette.proteinColor,
                ),
              ),
              const SizedBox(width: Dimens.spacing8),
              Expanded(
                child: _metricTile(
                  scheme: scheme,
                  palette: palette,
                  text: text,
                  label: '今日步数',
                  value: metric(
                    _prefs.readSteps,
                    'READ_STEPS',
                    steps == null || steps == 0 ? null : '$steps 步',
                  ),
                  hint: !_prefs.readSteps
                      ? '已停止读取'
                      : steps == 0
                      ? '手表/系统暂未写入步数'
                      : 'Health Connect 聚合',
                  accent: palette.carbsColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: Dimens.spacing8),
          Row(
            children: [
              Expanded(
                child: _metricTile(
                  scheme: scheme,
                  palette: palette,
                  text: text,
                  label: '最新体重',
                  value: metric(
                    _prefs.readWeight,
                    'READ_WEIGHT',
                    weight == null ? null : '${weight.toStringAsFixed(1)} kg',
                  ),
                  hint: !_prefs.readWeight
                      ? '已停止读取'
                      : _snapshot.latestWeightSource ?? 'Health Connect',
                  accent: palette.fatColor,
                ),
              ),
              const SizedBox(width: Dimens.spacing8),
              Expanded(
                child: _metricTile(
                  scheme: scheme,
                  palette: palette,
                  text: text,
                  label: '今日饮水',
                  value: metric(
                    _prefs.readHydration,
                    'READ_HYDRATION',
                    water == null || water == 0 ? null : '${water.round()} ml',
                  ),
                  hint: _prefs.readHydration ? 'Health Connect 聚合' : '已停止读取',
                  accent: scheme.primary,
                ),
              ),
            ],
          ),
          const SizedBox(height: Dimens.spacing16),
          Row(
            children: [
              if (Platform.isAndroid) ...[
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _isAvailable && !_busy
                        ? _onRequestAllPermissionsPressed
                        : null,
                    icon: const Icon(Icons.verified_user_outlined, size: 18),
                    label: Text(_permStatus.allGranted ? '检查权限' : '一键全部授权'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(46),
                    ),
                  ),
                ),
                const SizedBox(width: Dimens.spacing8),
              ],
              Expanded(
                child: Semantics(
                  identifier: 'health-sync-import-now',
                  child: FilledButton.icon(
                    onPressed: canEdit ? _onSyncNowPressed : null,
                    icon: _busy
                        ? SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: scheme.onPrimary,
                            ),
                          )
                        : const Icon(Icons.sync_rounded, size: 18),
                    label: Text(_busy ? '同步中...' : '立即全量同步'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(46),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _metricTile({
    required ColorScheme scheme,
    required AppPalette palette,
    required TextTheme text,
    required String label,
    required String value,
    required Color accent,
    required String hint,
  }) {
    return AppCard(
      color: scheme.surfaceContainer,
      borderRadius: Dimens.radiusS,
      height: 84,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: text.labelSmall?.copyWith(color: palette.textMuted),
          ),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: text.titleMedium?.copyWith(
              color: palette.textStrong,
              fontWeight: FontWeight.w700,
            ),
          ),
          Text(
            hint,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: text.labelSmall?.copyWith(
              color: accent,
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildToggleTile({
    required AppPalette palette,
    required TextTheme text,
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required bool value,
    required bool enabled,
    required ValueChanged<bool> onChanged,
  }) {
    return SwitchListTile.adaptive(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      secondary: _iconBadge(icon, color),
      title: Text(
        title,
        style: text.titleSmall?.copyWith(
          color: palette.textStrong,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: text.bodySmall?.copyWith(color: palette.textMuted),
      ),
      value: value,
      onChanged: enabled ? onChanged : null,
    );
  }
}
