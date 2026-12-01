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
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/utils/calc/calendar_day_calc.dart';
import 'package:opennutritracker/core/utils/calc/unit_calc.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/reload_diary_and_trends.dart';
import 'package:opennutritracker/features/profile/presentation/utils/profile_display_format.dart';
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

    return AppCard(
      borderRadius: 22,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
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
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.monitor_weight_outlined,
                  color: scheme.primary,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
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
                    color: (deltaKg <= 0
                            ? const Color(0xFF2EA97A)
                            : const Color(0xFFE06D53))
                        .withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    '较上次 ${_formatDelta(deltaKg)}',
                    style: text.labelSmall?.copyWith(
                      color: deltaKg <= 0
                          ? const Color(0xFF238A62)
                          : const Color(0xFFD0553B),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
          if (_targetWeightKg != null && toGoalKg != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: palette.surfaceMuted.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  Icon(Icons.flag_rounded, size: 16, color: scheme.primary),
                  const SizedBox(width: 8),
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
        ],
      ),
    );
  }

  Widget _buildRangePills(AppPalette palette, ColorScheme scheme) {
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
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: palette.surfaceMuted.withValues(alpha: 0.8),
          borderRadius: BorderRadius.circular(14),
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
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    decoration: BoxDecoration(
                      color: _selectedRange == range
                          ? palette.surface
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                      boxShadow: _selectedRange == range
                          ? [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.06),
                                blurRadius: 4,
                                offset: const Offset(0, 1),
                              ),
                            ]
                          : null,
                    ),
                    child: Text(
                      label,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            color: _selectedRange == range
                                ? scheme.primary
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

    return Scaffold(
      backgroundColor: palette.canvas,
      appBar: AppBar(
        backgroundColor: palette.canvas,
        surfaceTintColor: Colors.transparent,
        title: Text(
          S.of(context).profileWeightHistoryTitle,
          style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700),
        ),
      ),
      floatingActionButton: Semantics(
        identifier: 'weight-history-add',
        child: FloatingActionButton.extended(
          onPressed: _onAddEntry,
          backgroundColor: scheme.primary,
          foregroundColor: scheme.onPrimary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          icon: const Icon(Icons.add_rounded),
          label: Text(S.of(context).weightHistoryAddEntry),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _entries.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: AppCard(
                      borderRadius: 22,
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 56,
                            height: 56,
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(18),
                            ),
                            child: Icon(
                              Icons.monitor_weight_outlined,
                              color: scheme.primary,
                              size: 28,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            S.of(context).weightHistoryNoEntries,
                            textAlign: TextAlign.center,
                            style: text.bodyMedium?.copyWith(
                              color: palette.textMuted,
                              height: 1.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                  children: [
                    _buildHeroCard(palette, scheme),
                    const SizedBox(height: 12),
                    AppCard(
                      borderRadius: 22,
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
                    const SizedBox(height: 18),
                    Padding(
                      padding: const EdgeInsets.only(left: 4, bottom: 8),
                      child: Text(
                        '历史记录（${_entries.length}）',
                        style: text.titleSmall?.copyWith(
                          color: palette.textMuted,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    AppCard(
                      borderRadius: 22,
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        children: [
                          for (var i = 0; i < _entries.length; i++) ...[
                            if (i > 0)
                              Divider(
                                height: 1,
                                indent: 16,
                                endIndent: 16,
                                color: palette.border.withValues(alpha: 0.45),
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

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 11, 8, 11),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: palette.surfaceMuted,
              borderRadius: BorderRadius.circular(12),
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
          const SizedBox(width: 12),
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
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: (deltaKg < 0
                                  ? const Color(0xFF2EA97A)
                                  : const Color(0xFFE06D53))
                              .withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          _formatDelta(deltaKg),
                          style: text.labelSmall?.copyWith(
                            fontSize: 10.5,
                            color: deltaKg < 0
                                ? const Color(0xFF238A62)
                                : const Color(0xFFD0553B),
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

    await _addUsecase.addEntry(
      WeightLogEntity(
        date: DateTime(result.date.year, result.date.month, result.date.day),
        weightKg: result.weightKg,
        note: result.note,
      ),
    );
    await _load();
    reloadDiaryAndTrends();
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
      backgroundColor: palette.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.monitor_weight_outlined,
                      color: scheme.primary,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    S.of(context).weightHistoryAddEntry,
                    style: text.titleMedium?.copyWith(
                      color: palette.textStrong,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: _pickDate,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: palette.surfaceMuted.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(14),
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
                      const SizedBox(width: 4),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: palette.textMuted,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              BodyWeightInput(
                initialKg: widget.initialWeightKg,
                unit: widget.bodyWeightUnit,
                identifierPrefix: 'weight-history',
                autofocus: true,
                onChangedKg: (kg) => setState(() => _weightKg = kg),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _noteController,
                decoration: InputDecoration(
                  labelText: S.of(context).weightHistoryNoteLabel,
                  filled: true,
                  fillColor: palette.surfaceMuted.withValues(alpha: 0.55),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(44),
                        side: BorderSide(color: palette.border),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(
                        S.of(context).dialogCancelLabel,
                        style: TextStyle(color: palette.textStrong),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: _weightKg != null && _weightKg! > 0
                          ? _submit
                          : null,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(44),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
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
