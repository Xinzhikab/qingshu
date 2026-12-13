import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:opennutritracker/core/data/repository/config_repository.dart';
import 'package:opennutritracker/core/domain/entity/body_weight_unit_entity.dart';
import 'package:opennutritracker/core/domain/entity/weight_log_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_weight_log_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/delete_weight_log_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_weight_log_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/delete_dialog.dart';
import 'package:opennutritracker/core/presentation/widgets/section_group.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/calc/calendar_day_calc.dart';
import 'package:opennutritracker/core/utils/calc/unit_calc.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/reload_diary_and_trends.dart';
import 'package:opennutritracker/features/profile/presentation/utils/profile_display_format.dart';
import 'package:opennutritracker/features/profile/presentation/utils/save_profile_weight.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/body_weight_input.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/weight_trend_chart.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// MD3 × iOS 风格体重记录页：
/// - 顶部汇总卡（最新体重 / 较上次变化 / 距目标差距）
/// - 趋势折线图卡片 + 胶囊时间范围切换
/// - 卡片化历史记录列表 + 现代新增弹窗
class WeightHistoryScreen extends StatefulWidget {
  final GetWeightLogUsecase? getUsecase;
  final AddWeightLogUsecase? addUsecase;
  final DeleteWeightLogUsecase? deleteUsecase;
  final ConfigRepository? configRepository;
  final GetUserUsecase? getUserUsecase;

  const WeightHistoryScreen({
    super.key,
    this.getUsecase,
    this.addUsecase,
    this.deleteUsecase,
    this.configRepository,
    this.getUserUsecase,
  });

  @override
  State<WeightHistoryScreen> createState() => _WeightHistoryScreenState();
}

class _WeightHistoryScreenState extends State<WeightHistoryScreen> {
  late final GetWeightLogUsecase _getUsecase =
      widget.getUsecase ?? locator<GetWeightLogUsecase>();
  late final AddWeightLogUsecase _addUsecase =
      widget.addUsecase ?? locator<AddWeightLogUsecase>();
  late final DeleteWeightLogUsecase _deleteUsecase =
      widget.deleteUsecase ?? locator<DeleteWeightLogUsecase>();
  late final ConfigRepository _configRepository =
      widget.configRepository ?? locator<ConfigRepository>();
  late final GetUserUsecase? _getUserUsecase =
      widget.getUserUsecase ??
      (locator.isRegistered<GetUserUsecase>()
          ? locator<GetUserUsecase>()
          : null);

  bool _loading = true;
  BodyWeightUnit _bodyWeightUnit = BodyWeightUnit.kg;
  List<WeightLogEntity> _entries = const [];
  double? _targetWeightKg;
  double? _profileWeightKg;
  _ChartRange _selectedRange = _ChartRange.days30;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final config = await _configRepository.getConfig();
    final unit = config.bodyWeightUnit;
    final entries = await _getUsecase.getAllEntries();
    entries.sort((a, b) => b.date.compareTo(a.date));
    final user = await _getUserUsecase?.getUserData();
    if (!mounted) return;
    setState(() {
      _bodyWeightUnit = unit;
      _entries = entries;
      _targetWeightKg = user?.targetWeightKg;
      _profileWeightKg = user?.weightKG;
      _loading = false;
    });
  }

  int _calculateWindowDays() {
    switch (_selectedRange) {
      case _ChartRange.days30:
        return 30;
      case _ChartRange.days60:
        return 60;
      case _ChartRange.days180:
        return 180;
      case _ChartRange.days365:
        return 365;
      case _ChartRange.all:
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        final nonFutureEntries = _entries
            .where((e) => !e.date.isAfter(today))
            .toList();
        if (nonFutureEntries.isEmpty) return 30;
        final oldestDate = nonFutureEntries
            .map((e) => e.date)
            .reduce((a, b) => a.isBefore(b) ? a : b);
        final diffDays = CalendarDayCalc.daysBetween(oldestDate, today) + 1;
        return diffDays < 30 ? 30 : diffDays;
    }
  }

  String _formatWeight(double kg) {
    return formatBodyWeight(
      kg,
      _bodyWeightUnit,
      kgLabel: S.of(context).kgLabel,
      lbLabel: S.of(context).lbsLabel,
      stLabel: S.of(context).stLabel,
    );
  }

  String _formatDelta(double deltaKg) {
    final sign = deltaKg > 0 ? '+' : '';
    final absVal = deltaKg.abs();
    return switch (_bodyWeightUnit) {
      BodyWeightUnit.kg => '$sign${deltaKg.toStringAsFixed(1)} ${S.of(context).kgLabel}',
      BodyWeightUnit.jin => '$sign${(deltaKg * 2).toStringAsFixed(1)} 斤',
      BodyWeightUnit.lb =>
        '$sign${(deltaKg >= 0 ? 1 : -1) * UnitCalc.kgToLbs(absVal)} ${S.of(context).lbsLabel}',
      BodyWeightUnit.st =>
        '$sign${(deltaKg >= 0 ? 1 : -1) * UnitCalc.kgToLbs(absVal)} ${S.of(context).lbsLabel}',
    };
  }

  Widget _buildHeroCard(AppPalette palette, ColorScheme scheme) {
    final text = Theme.of(context).textTheme;
    final latest = _entries.isNotEmpty ? _entries.first.weightKg : _profileWeightKg;
    final prev = _entries.length >= 2 ? _entries[1].weightKg : null;
    final deltaKg = (latest != null && prev != null) ? latest - prev : null;
    final toGoalKg =
        (latest != null && _targetWeightKg != null) ? latest - _targetWeightKg! : null;

    final mutedFill =
        Theme.of(context).inputDecorationTheme.fillColor ?? palette.surfaceMuted;
    final dividerColor = Theme.of(context).dividerColor;

    return AppCard(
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
                  Icons.monitor_weight_outlined,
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
                      '最新体重',
                      style: text.labelMedium?.copyWith(color: palette.textMuted),
                    ),
                    Text(
                      latest != null ? _formatWeight(latest) : '--',
                      style: text.headlineSmall?.copyWith(
                        color: palette.textStrong,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              if (deltaKg != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: (deltaKg <= 0 ? scheme.primary : palette.proteinColor)
                        .withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    '较上次 ${_formatDelta(deltaKg)}',
                    style: text.labelSmall?.copyWith(
                      color:
                          deltaKg <= 0 ? scheme.primary : palette.proteinColor,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
          if (_targetWeightKg != null && toGoalKg != null) ...[
            const SizedBox(height: Dimens.spacing12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: mutedFill,
                borderRadius: Dimens.borderRadiusS,
                border: Border.all(
                  color: dividerColor,
                  width: Dimens.hairline,
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.flag_rounded, size: 16, color: scheme.primary),
                  const SizedBox(width: Dimens.spacing8),
                  Expanded(
                    child: Text(
                      '目标 ${_formatWeight(_targetWeightKg!)}',
                      style: text.bodySmall?.copyWith(
                        color: palette.textStrong,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    toGoalKg.abs() < 0.05
                        ? '已达标'
                        : '还差 ${_formatWeight(toGoalKg.abs())}',
                    style: text.labelMedium?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: Dimens.spacing16),
          SizedBox(
            width: double.infinity,
            child: Semantics(
              identifier: 'weight-history-add',
              child: FilledButton.icon(
                onPressed: _onAddEntry,
                icon: const Icon(Icons.add_rounded, size: 19),
                label: Text(S.of(context).weightHistoryAddEntry),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(46),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRangePills(AppPalette palette, ColorScheme scheme) {
    final trackFill =
        Theme.of(context).inputDecorationTheme.fillColor ?? palette.surfaceMuted;
    final ranges = [
      (_ChartRange.days30, '30天'),
      (_ChartRange.days60, '60天'),
      (_ChartRange.days180, '180天'),
      (_ChartRange.days365, '1年'),
      (_ChartRange.all, S.of(context).allItemsLabel),
    ];

    return Semantics(
      identifier: 'weight-history-range-selector',
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: trackFill,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: Theme.of(context).dividerColor,
            width: Dimens.hairline,
          ),
        ),
        child: Row(
          children: [
            for (final (range, label) in ranges)
              Expanded(
                child: GestureDetector(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _selectedRange = range);
                  },
                  behavior: HitTestBehavior.opaque,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    decoration: BoxDecoration(
                      color: _selectedRange == range
                          ? scheme.primary
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      label,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            color: _selectedRange == range
                                ? scheme.onPrimary
                                : palette.textMuted,
                            fontWeight: _selectedRange == range
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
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
    final dividerColor = Theme.of(context).dividerColor;

    return Scaffold(
      appBar: AppBar(title: Text(S.of(context).profileWeightHistoryTitle)),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _entries.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(Dimens.spacing24),
                    child: AppCard(
                      borderRadius: Dimens.radiusL,
                      padding: const EdgeInsets.all(Dimens.spacing24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 56,
                            height: 56,
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: 0.14),
                              borderRadius: Dimens.borderRadiusS,
                            ),
                            child: Icon(
                              Icons.monitor_weight_outlined,
                              color: scheme.primary,
                              size: 28,
                            ),
                          ),
                          const SizedBox(height: Dimens.spacing12),
                          Text(
                            S.of(context).weightHistoryNoEntries,
                            textAlign: TextAlign.center,
                            style: text.bodyMedium?.copyWith(
                              color: palette.textMuted,
                              height: 1.5,
                            ),
                          ),
                          const SizedBox(height: Dimens.spacing16),
                          SizedBox(
                            width: double.infinity,
                            child: Semantics(
                              identifier: 'weight-history-add',
                              child: FilledButton.icon(
                                onPressed: _onAddEntry,
                                icon: const Icon(Icons.add_rounded, size: 19),
                                label: Text(S.of(context).weightHistoryAddEntry),
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size.fromHeight(46),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(
                    Dimens.spacing16,
                    Dimens.spacing12,
                    Dimens.spacing16,
                    40,
                  ),
                  children: [
                    _buildHeroCard(palette, scheme),
                    const SizedBox(height: Dimens.spacing12),
                    AppCard(
                      borderRadius: Dimens.radiusL,
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                      child: Column(
                        children: [
                          _buildRangePills(palette, scheme),
                          const SizedBox(height: 6),
                          WeightTrendChart(
                            entries: _entries,
                            bodyWeightUnit: _bodyWeightUnit,
                            targetWeightKg: _targetWeightKg,
                            windowDays: _calculateWindowDays(),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: Dimens.spacing20),
                    SectionHeader(
                      label: '历史记录（${_entries.length}）',
                      palette: palette,
                    ),
                    const SizedBox(height: Dimens.spacing8),
                    AppCard(
                      borderRadius: Dimens.radiusL,
                      padding: const EdgeInsets.symmetric(
                        vertical: Dimens.spacing4,
                      ),
                      child: Column(
                        children: [
                          for (var i = 0; i < _entries.length; i++) ...[
                            if (i > 0)
                              Divider(
                                height: Dimens.hairline,
                                thickness: Dimens.hairline,
                                indent: 16,
                                endIndent: 16,
                                color: dividerColor,
                              ),
                            _buildEntryTile(
                              _entries[i],
                              i + 1 < _entries.length ? _entries[i + 1] : null,
                              palette,
                              scheme,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
    );
  }

  Widget _buildEntryTile(
    WeightLogEntity entry,
    WeightLogEntity? previousEntry,
    AppPalette palette,
    ColorScheme scheme,
  ) {
    final text = Theme.of(context).textTheme;
    final displayStr = _formatWeight(entry.weightKg);
    final dateLabel = DateFormat.yMMMd(
      Localizations.localeOf(context).toLanguageTag(),
    ).format(entry.date);
    final deltaKg =
        previousEntry != null ? entry.weightKg - previousEntry.weightKg : null;

    final mutedFill =
        Theme.of(context).inputDecorationTheme.fillColor ?? palette.surfaceMuted;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 11, 8, 11),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: mutedFill,
              borderRadius: BorderRadius.circular(11),
              border: Border.all(
                color: Theme.of(context).dividerColor,
                width: Dimens.hairline,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '${entry.date.month}月',
                  style: text.labelSmall?.copyWith(
                    fontSize: 9,
                    color: palette.textMuted,
                    height: 1.0,
                  ),
                ),
                Text(
                  '${entry.date.day}',
                  style: text.labelLarge?.copyWith(
                    color: palette.textStrong,
                    fontWeight: FontWeight.w800,
                    height: 1.15,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: Dimens.spacing12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      displayStr,
                      style: text.titleSmall?.copyWith(
                        color: palette.textStrong,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (deltaKg != null && deltaKg.abs() >= 0.05) ...[
                      const SizedBox(width: Dimens.spacing8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: (deltaKg < 0
                                  ? scheme.primary
                                  : palette.proteinColor)
                              .withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          _formatDelta(deltaKg),
                          style: text.labelSmall?.copyWith(
                            fontSize: 10.5,
                            color: deltaKg < 0
                                ? scheme.primary
                                : palette.proteinColor,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  entry.note?.isNotEmpty == true
                      ? '$dateLabel · ${entry.note}'
                      : dateLabel,
                  style: text.bodySmall?.copyWith(color: palette.textMuted),
                ),
              ],
            ),
          ),
          IconButton(
            icon: Icon(
              Icons.delete_outline_rounded,
              color: palette.textMuted,
              size: 20,
            ),
            onPressed: () => _onDelete(entry),
          ),
        ],
      ),
    );
  }

  Future<void> _onAddEntry() async {
    HapticFeedback.lightImpact();
    final initialWeightKg =
        _profileWeightKg ??
        (_entries.isNotEmpty ? _entries.first.weightKg : 70.0);
    final result = await showDialog<_NewWeightEntry>(
      context: context,
      builder: (context) => _AddWeightEntryDialog(
        initialDate: DateTime.now(),
        initialWeightKg: initialWeightKg,
        bodyWeightUnit: _bodyWeightUnit,
      ),
    );
    if (result == null) return;

    await saveProfileWeight(
      _addUsecase,
      WeightLogEntity(
        date: DateTime(result.date.year, result.date.month, result.date.day),
        weightKg: result.weightKg,
        note: result.note,
      ),
    );
    await _load();
  }

  Future<void> _onDelete(WeightLogEntity entry) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => const DeleteDialog(),
    );
    if (ok != true) return;
    await _deleteUsecase.deleteEntry(entry);
    await _load();
    reloadDiaryAndTrends();
  }
}

class _NewWeightEntry {
  final DateTime date;
  final double weightKg;
  final String? note;

  _NewWeightEntry({required this.date, required this.weightKg, this.note});
}

class _AddWeightEntryDialog extends StatefulWidget {
  final DateTime initialDate;
  final double initialWeightKg;
  final BodyWeightUnit bodyWeightUnit;

  const _AddWeightEntryDialog({
    required this.initialDate,
    required this.initialWeightKg,
    required this.bodyWeightUnit,
  });

  @override
  State<_AddWeightEntryDialog> createState() => _AddWeightEntryDialogState();
}

class _AddWeightEntryDialogState extends State<_AddWeightEntryDialog> {
  late DateTime _date;
  late TextEditingController _noteController;
  double? _weightKg;

  @override
  void initState() {
    super.initState();
    _date = widget.initialDate;
    _weightKg = widget.initialWeightKg;
    _noteController = TextEditingController();
  }

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(1900),
      lastDate: DateTime.now(),
    );
    if (picked != null) {
      setState(() => _date = picked);
    }
  }

  void _submit() {
    final kg = _weightKg;
    if (kg == null || kg <= 0) {
      Navigator.of(context).pop();
      return;
    }
    final note = _noteController.text.trim();
    HapticFeedback.lightImpact();
    Navigator.of(context).pop(
      _NewWeightEntry(
        date: _date,
        weightKg: kg,
        note: note.isEmpty ? null : note,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final dateLabel = DateFormat.yMMMd(
      Localizations.localeOf(context).toLanguageTag(),
    ).format(_date);

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: Dimens.spacing24),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          Dimens.spacing20,
          Dimens.spacing20,
          Dimens.spacing20,
          Dimens.spacing16,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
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
                      Icons.monitor_weight_outlined,
                      color: scheme.primary,
                      size: 19,
                    ),
                  ),
                  const SizedBox(width: Dimens.spacing12),
                  Text(
                    S.of(context).weightHistoryAddEntry,
                    style: text.titleMedium?.copyWith(
                      color: palette.textStrong,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Dimens.spacing16),
              AppCard(
                color: scheme.surfaceContainer,
                borderRadius: Dimens.radiusS,
                onTap: _pickDate,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.calendar_today_rounded,
                      size: 18,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      S.of(context).weightHistoryDateLabel,
                      style: text.bodyMedium?.copyWith(
                        color: palette.textMuted,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      dateLabel,
                      style: text.bodyMedium?.copyWith(
                        color: palette.textStrong,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: Dimens.spacing4),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: palette.textMuted,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: Dimens.spacing12),
              BodyWeightInput(
                initialKg: widget.initialWeightKg,
                unit: widget.bodyWeightUnit,
                identifierPrefix: 'weight-history',
                autofocus: true,
                onChangedKg: (kg) => setState(() => _weightKg = kg),
              ),
              const SizedBox(height: Dimens.spacing12),
              TextField(
                controller: _noteController,
                decoration: InputDecoration(
                  labelText: S.of(context).weightHistoryNoteLabel,
                ),
              ),
              const SizedBox(height: Dimens.spacing16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(44),
                      ),
                      child: Text(S.of(context).dialogCancelLabel),
                    ),
                  ),
                  const SizedBox(width: Dimens.spacing8),
                  Expanded(
                    child: FilledButton(
                      onPressed: _weightKg != null && _weightKg! > 0
                          ? _submit
                          : null,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(44),
                      ),
                      child: Text(S.of(context).dialogOKLabel),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _ChartRange { days30, days60, days180, days365, all }
