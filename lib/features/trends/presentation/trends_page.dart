import 'dart:math' as math;

import 'package:auto_size_text/auto_size_text.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:opennutritracker/core/domain/entity/body_weight_unit_entity.dart';
import 'package:opennutritracker/core/domain/entity/tracked_day_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_gender_entity.dart';
import 'package:opennutritracker/core/domain/entity/weight_log_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_weight_log_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/calc/unit_calc.dart';
import 'package:opennutritracker/core/utils/energy_display.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/profile/presentation/bloc/profile_bloc.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/set_weight_dialog.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/weight_trend_chart.dart';
import 'package:opennutritracker/features/trends/presentation/bloc/trends_bloc.dart';
import 'package:opennutritracker/features/trends/presentation/trends_calc.dart';
import 'package:opennutritracker/generated/l10n.dart';

class TrendsPage extends StatefulWidget {
  const TrendsPage({super.key});

  @override
  State<TrendsPage> createState() => _TrendsPageState();
}

class _TrendsPageState extends State<TrendsPage> {
  // The bloc is a GetIt singleton, so provide it by value rather than letting
  // BlocProvider close it on dispose. Settings holds the same instance and
  // pokes it with LoadTrendsEvent when the body-weight unit changes.
  final TrendsBloc _trendsBloc = locator<TrendsBloc>();

  @override
  void initState() {
    super.initState();
    _trendsBloc.add(const LoadTrendsEvent());
  }

  @override
  Widget build(BuildContext context) {
    return BlocProvider<TrendsBloc>.value(
      value: _trendsBloc,
      child: const _TrendsView(),
    );
  }
}

class _TrendsView extends StatelessWidget {
  const _TrendsView();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    return BlocBuilder<TrendsBloc, TrendsState>(
      builder: (context, state) {
        if (state is! TrendsLoaded) {
          return const Center(child: CircularProgressIndicator());
        }
        return ListView(
          padding: const EdgeInsets.fromLTRB(
              Dimens.spacing16, Dimens.spacing8, Dimens.spacing16, 116),
          children: [
            _BodyMetricsHeroCard(
              weightEntries: state.weight,
              bodyWeightUnit: state.bodyWeightUnit,
              targetWeightKg: state.targetWeightKg,
              palette: palette,
            ),
            const SizedBox(height: Dimens.spacing12),
            _RangeSelector(rangeDays: state.rangeDays),
            const SizedBox(height: Dimens.spacing12),
            _WeightCard(
              entries: state.weight,
              bodyWeightUnit: state.bodyWeightUnit,
              targetWeightKg: state.targetWeightKg,
              rangeDays: state.windowDays,
              palette: palette,
            ),
            const SizedBox(height: Dimens.spacing12),
            _CaloriesTrendCard(
                days: state.days, rangeDays: state.windowDays, palette: palette),
            const SizedBox(height: Dimens.spacing12),
            _MacrosTrendCard(
                days: state.days, rangeDays: state.windowDays, palette: palette),
            const SizedBox(height: Dimens.spacing12),
            _WaterTrendCard(
              waterByDay: state.waterByDay,
              goalMl: state.waterGoalMl,
              rangeDays: state.windowDays,
              palette: palette,
              usesImperialUnits: state.usesImperialFoodUnits,
            ),
            const SizedBox(height: Dimens.spacing12),
            _StreakCard(
              days: state.days,
              priorWeek: state.priorWeek,
              rangeDays: state.windowDays,
              palette: palette,
            ),
          ],
        );
      },
    );
  }
}

class _RangeSelector extends StatelessWidget {
  final int rangeDays;
  const _RangeSelector({required this.rangeDays});

  @override
  Widget build(BuildContext context) {
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    return SizedBox(
      width: double.infinity,
      child: Semantics(
        identifier: 'trends-range-selector',
        child: SegmentedButton<int>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: 7, label: Text(isZh ? '近一周' : '7d', maxLines: 1)),
            ButtonSegment(value: 30, label: Text(isZh ? '近一月' : '30d', maxLines: 1)),
            ButtonSegment(value: 90, label: Text(isZh ? '近90天' : '90d', maxLines: 1)),
            ButtonSegment(
              value: 0,
              label: Text(isZh ? '全部' : S.of(context).allItemsLabel, maxLines: 1),
            ),
          ],
          selected: {rangeDays},
          onSelectionChanged: (s) {
            HapticFeedback.selectionClick();
            context.read<TrendsBloc>().add(LoadTrendsEvent(rangeDays: s.first));
          },
        ),
      ),
    );
  }
}

class _StreakCard extends StatelessWidget {
  final List<TrackedDayEntity> days;
  final List<TrackedDayEntity> priorWeek;
  final int rangeDays;
  final AppPalette palette;
  const _StreakCard({
    required this.days,
    required this.priorWeek,
    required this.rangeDays,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final errorColor = Theme.of(context).colorScheme.error;
    final text = Theme.of(context).textTheme;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final windowStart =
        DateTime(today.year, today.month, today.day - (rangeDays - 1));
    final weekEnd = today;
    final weekStart = weekEnd.subtract(const Duration(days: 6));

    bool onTrack(TrackedDayEntity d) =>
        d.getCalendarDayRatingColor(context) != errorColor;

    final onTrackDays = <DateTime>{
      for (final d in days)
        if (onTrack(d)) DateTime(d.day.year, d.day.month, d.day.day),
    };
    final stats = streakStats(onTrackDays, windowStart, today);

    // Week-over-week on-track delta (this week vs the prior week).
    // Suppress the chip when the prior week is empty — a new user with
    // no baseline would otherwise see a large green delta against 0.
    final priorOnTrack = priorWeek.where(onTrack).toList();
    final thisWeek = onTrackDays
        .where((day) =>
            day.isAfter(weekStart.subtract(const Duration(days: 1))) &&
            day.isBefore(weekEnd.add(const Duration(days: 1))))
        .length;
    final delta = priorOnTrack.isNotEmpty
        ? thisWeek - priorOnTrack.length
        : 0;

    return AppCard(
      padding: const EdgeInsets.all(Dimens.spacing20),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(Dimens.spacing12),
            decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.16), shape: BoxShape.circle),
            child: Icon(Icons.local_fire_department_rounded,
                color: accent, size: 28),
          ),
          const SizedBox(width: Dimens.spacing16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${stats.current}', style: text.headlineSmall),
                Text(S.of(context).trendsDayStreakLabel,
                    style: text.bodyMedium?.copyWith(color: palette.textMuted)),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (delta != 0) ...[
                _WeekDeltaChip(delta: delta, palette: palette),
                const SizedBox(height: 6),
              ],
              Text(
                '${S.of(context).trendsBestStreakLabel} ${stats.longest}',
                style: text.bodySmall?.copyWith(color: palette.textMuted),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Week-over-week change in on-track days, shown as a coloured arrow + number
/// (locale-neutral — no wording needed).
class _WeekDeltaChip extends StatelessWidget {
  final int delta;
  final AppPalette palette;
  const _WeekDeltaChip({required this.delta, required this.palette});

  @override
  Widget build(BuildContext context) {
    final up = delta > 0;
    final color = up ? palette.proteinColor : palette.fatColor;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Dimens.spacing12, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: Dimens.borderRadiusS,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(up ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded, color: color, size: 16),
          const SizedBox(width: 2),
          Text('${delta.abs()}',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(color: color)),
        ],
      ),
    );
  }
}

class _CaloriesTrendCard extends StatelessWidget {
  final List<TrackedDayEntity> days;
  final int rangeDays;
  final AppPalette palette;
  const _CaloriesTrendCard({required this.days, required this.rangeDays, required this.palette});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final accent = Theme.of(context).colorScheme.primary;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final byDay = {for (final d in days) DateTime(d.day.year, d.day.month, d.day.day): d};
    // Full per-day series across the window; missing days contribute 0 tracked.
    // Values are converted to the user's energy unit up front (#1362), so the
    // plotted line, the goal reference and the tooltip all read in kcal or kJ.
    final spots = <FlSpot>[];
    final goals = <double>[];
    for (int i = 0; i < rangeDays; i++) {
      final day = today.subtract(Duration(days: rangeDays - 1 - i));
      final d = byDay[DateTime(day.year, day.month, day.day)];
      final tracked = d?.caloriesTracked ?? 0;
      spots.add(FlSpot(i.toDouble(), EnergyDisplay.convert(context, tracked)));
      if (d != null && d.calorieGoal > 0) {
        goals.add(EnergyDisplay.convert(context, d.calorieGoal));
      }
    }
    final avgGoal = goals.isEmpty ? 0.0 : goals.reduce((a, b) => a + b) / goals.length;
    final maxTracked = spots.fold<double>(0, (m, s) => s.y > m ? s.y : m);
    final maxY = [maxTracked, avgGoal].reduce((a, b) => a > b ? a : b) * 1.15 + 1;

    return AppCard(
      padding: const EdgeInsets.all(Dimens.spacing20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(S.of(context).trendsCaloriesLabel, style: text.titleMedium),
          const SizedBox(height: Dimens.spacing20),
          Semantics(
            label: S.of(context).trendsCaloriesLabel,
            child: SizedBox(
            height: 140,
            child: LineChart(
              LineChartData(
                minX: 0,
                maxX: (rangeDays - 1).toDouble(),
                minY: 0,
                maxY: maxY,
                gridData: const FlGridData(show: false),
                borderData: FlBorderData(show: false),
                titlesData: const FlTitlesData(show: false),
                lineTouchData: LineTouchData(
                  touchTooltipData: LineTouchTooltipData(
                    getTooltipItems: (spots) => [
                      for (final s in spots)
                        LineTooltipItem(
                          s.y.toInt().toString(),
                          text.labelMedium ?? const TextStyle(),
                        ),
                    ],
                  ),
                ),
                // Dashed average-goal reference: the line above/below it reads
                // as days over / under goal at a glance.
                extraLinesData: avgGoal <= 0
                    ? const ExtraLinesData()
                    : ExtraLinesData(horizontalLines: [
                        HorizontalLine(
                          y: avgGoal,
                          color: palette.textMuted,
                          strokeWidth: 1.2,
                          dashArray: const [6, 4],
                        ),
                      ]),
                lineBarsData: [
                  LineChartBarData(
                    spots: spots,
                    isCurved: true,
                    preventCurveOverShooting: true,
                    color: accent,
                    barWidth: 3,
                    dotData: FlDotData(show: rangeDays <= 7),
                    belowBarData: BarAreaData(show: true, color: accent.withValues(alpha: 0.12)),
                  ),
                ],
              ),
            ),
          ),
          ),
        ],
      ),
    );
  }
}

class _WaterTrendCard extends StatelessWidget {
  final Map<DateTime, int> waterByDay;
  final int goalMl;
  final int rangeDays;
  final AppPalette palette;
  final bool usesImperialUnits;
  const _WaterTrendCard({
    required this.waterByDay,
    required this.goalMl,
    required this.rangeDays,
    required this.palette,
    this.usesImperialUnits = false,
  });

  // #1306: plot, label and tooltip in fl oz with imperial food units, the way
  // the calorie card follows the energy unit (#1362).
  double _toUnit(num ml) =>
      usesImperialUnits ? UnitCalc.mlToFlOz(ml.toDouble()) : ml.toDouble();

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final color = palette.proteinColor;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final spots = <FlSpot>[];
    var sum = 0;
    var loggedDays = 0;
    for (int i = 0; i < rangeDays; i++) {
      final day = today.subtract(Duration(days: rangeDays - 1 - i));
      final ml = waterByDay[DateTime(day.year, day.month, day.day)] ?? 0;
      spots.add(FlSpot(i.toDouble(), _toUnit(ml)));
      if (ml > 0) {
        sum += ml;
        loggedDays++;
      }
    }
    final avgMl = loggedDays == 0 ? 0 : (sum / rangeDays).round();
    final goal = _toUnit(goalMl);
    final maxWater = spots.fold<double>(0, (m, s) => s.y > m ? s.y : m);
    final maxY = [maxWater, goal].reduce((a, b) => a > b ? a : b) * 1.15 + 1;

    return AppCard(
      padding: const EdgeInsets.all(Dimens.spacing20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: AutoSizeText(S.of(context).trendsWaterLabel,
                    style: text.titleMedium,
                    maxLines: 1,
                    minFontSize: 12,
                    overflow: TextOverflow.ellipsis),
              ),
              Text(
                usesImperialUnits
                    ? S.of(context).waterChipLabelFlOz(
                        _toUnit(avgMl).round(), goal.round())
                    : S.of(context).waterChipLabel(avgMl, goalMl),
                style: text.bodySmall?.copyWith(
                    color: palette.textMuted, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: Dimens.spacing20),
          Semantics(
            label: S.of(context).trendsWaterLabel,
            child: SizedBox(
              height: 140,
              child: LineChart(
                LineChartData(
                  minX: 0,
                  maxX: (rangeDays - 1).toDouble(),
                  minY: 0,
                  maxY: maxY,
                  gridData: const FlGridData(show: false),
                  borderData: FlBorderData(show: false),
                  titlesData: const FlTitlesData(show: false),
                  lineTouchData: LineTouchData(
                    touchTooltipData: LineTouchTooltipData(
                      getTooltipItems: (spots) => [
                        for (final s in spots)
                          LineTooltipItem(
                            s.y.round().toString(),
                            text.labelMedium ?? const TextStyle(),
                          ),
                      ],
                    ),
                  ),
                  extraLinesData: goalMl <= 0
                      ? const ExtraLinesData()
                      : ExtraLinesData(horizontalLines: [
                          HorizontalLine(
                            y: goal,
                            color: palette.textMuted,
                            strokeWidth: 1.2,
                            dashArray: const [6, 4],
                          ),
                        ]),
                  lineBarsData: [
                    LineChartBarData(
                      spots: spots,
                      isCurved: true,
                      preventCurveOverShooting: true,
                      color: color,
                      barWidth: 3,
                      dotData: FlDotData(show: rangeDays <= 7),
                      belowBarData: BarAreaData(
                          show: true, color: color.withValues(alpha: 0.12)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MacrosTrendCard extends StatelessWidget {
  final List<TrackedDayEntity> days;
  final AppPalette palette;
  final int rangeDays;
  const _MacrosTrendCard({
    required this.days,
    required this.palette,
    required this.rangeDays,
  });

  double _avg(Iterable<double?> values) {
    final present = values.whereType<double>().toList();
    if (present.isEmpty) return 0;
    return present.reduce((a, b) => a + b) / rangeDays;
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final rows = [
      (S.of(context).carbsLabel, _avg(days.map((d) => d.carbsTracked)),
          _avg(days.map((d) => d.carbsGoal)), palette.carbs),
      (S.of(context).fatLabel, _avg(days.map((d) => d.fatTracked)),
          _avg(days.map((d) => d.fatGoal)), palette.fat),
      (S.of(context).proteinLabel, _avg(days.map((d) => d.proteinTracked)),
          _avg(days.map((d) => d.proteinGoal)), palette.protein),
    ];
    return AppCard(
      padding: const EdgeInsets.all(Dimens.spacing20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Average intake vs goal over the window — daily-average macros.
          Text(S.of(context).trendsDailyAverageLabel, style: text.titleMedium),
          const SizedBox(height: Dimens.spacing16),
          for (final (label, intake, goal, color) in rows) ...[
            Row(
              children: [
                Expanded(
                  child: Text(label,
                      style: text.labelMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ),
                const SizedBox(width: Dimens.spacing8),
                Text('${intake.toInt()} / ${goal.toInt()} g',
                    style: text.bodySmall?.copyWith(color: palette.textStrong, fontWeight: FontWeight.w700)),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: goal <= 0 ? 0 : (intake / goal).clamp(0.0, 1.0),
                minHeight: 8,
                backgroundColor: palette.surfaceMuted,
                valueColor: AlwaysStoppedAnimation(color),
              ),
            ),
            const SizedBox(height: Dimens.spacing16),
          ],
        ],
      ),
    );
  }
}

class _WeightCard extends StatelessWidget {
  final List<WeightLogEntity> entries;
  final BodyWeightUnit bodyWeightUnit;
  final double? targetWeightKg;
  final int rangeDays;
  final AppPalette palette;
  const _WeightCard({
    required this.entries,
    required this.bodyWeightUnit,
    required this.targetWeightKg,
    required this.rangeDays,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final projection = weightProjection(
      [for (final e in entries) (date: e.date, kg: e.weightKg)],
      targetWeightKg,
    );
    return AppCard(
      padding: const EdgeInsets.all(Dimens.spacing20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: AutoSizeText(S.of(context).weightHistoryWeightLabel,
                    style: text.titleMedium,
                    maxLines: 1,
                    minFontSize: 12,
                    overflow: TextOverflow.ellipsis),
              ),
              Semantics(
                identifier: 'trends-log-weight',
                // Tight bounds: without this the node inherits the whole
                // card's box (the container gotcha) and coordinate taps miss.
                container: true,
                child: IconButton(
                  tooltip: S.of(context).weightHistoryAddEntry,
                  icon: const Icon(Icons.add_rounded),
                  onPressed: () => _logWeight(context),
                ),
              ),
            ],
          ),
          if (projection != null)
            Text(
              _projectionLabel(context, projection),
              style: text.bodySmall?.copyWith(color: palette.textMuted),
            ),
          const SizedBox(height: Dimens.spacing12),
          WeightTrendChart(
            entries: entries,
            bodyWeightUnit: bodyWeightUnit,
            targetWeightKg: targetWeightKg,
            windowDays: rangeDays,
          ),
          if (entries.isNotEmpty) ...[
            const SizedBox(height: Dimens.spacing12),
            _buildSummaryPill(context),
          ],
        ],
      ),
    );
  }

  Widget _buildSummaryPill(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final isLb = bodyWeightUnit == BodyWeightUnit.lb;
    final isJin = bodyWeightUnit == BodyWeightUnit.jin;
    final unit = isJin ? '斤' : (isLb ? 'lb' : 'kg');
    final latest = entries.last;
    final first = entries.first;
    final latestVal = isJin
        ? UnitCalc.kgToJin(latest.weightKg)
        : (isLb ? UnitCalc.kgToLbs(latest.weightKg) : latest.weightKg);
    final rawDiff = latest.weightKg - first.weightKg;
    final diffVal = isJin
        ? rawDiff * 2.0
        : (isLb ? rawDiff * 2.20462 : rawDiff);
    final diffStr = diffVal == 0
        ? '0.0'
        : '${diffVal > 0 ? '+' : ''}${diffVal.toStringAsFixed(1)}';
    final dateStr = '${latest.date.month}/${latest.date.day}';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text.rich(
            TextSpan(
              style: text.labelSmall?.copyWith(color: palette.textMuted),
              children: [
                const TextSpan(text: '最新 '),
                TextSpan(
                  text: '${latestVal.toStringAsFixed(1)} $unit',
                  style: TextStyle(
                    color: scheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          Text.rich(
            TextSpan(
              style: text.labelSmall?.copyWith(color: palette.textMuted),
              children: [
                const TextSpan(text: '区间 '),
                TextSpan(
                  text: '$diffStr $unit',
                  style: TextStyle(
                    color: diffVal <= 0 ? scheme.primary : palette.fatColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          Text(
            dateStr,
            style: text.labelSmall?.copyWith(color: palette.textMuted),
          ),
        ],
      ),
    );
  }

  /// One-line weight outlook: the weekly rate of change (in the user's unit),
  /// plus a rough number of weeks to the target when one is set and the trend
  /// is heading toward it.
  String _projectionLabel(
    BuildContext context,
    ({double ratePerWeek, int? weeksToTarget}) projection,
  ) {
    final String rateStr;
    switch (bodyWeightUnit) {
      case BodyWeightUnit.kg:
        final rate = projection.ratePerWeek;
        final sign = rate >= 0 ? '+' : '';
        rateStr = '$sign${rate.toStringAsFixed(1)} ${S.of(context).kgLabel}';
      case BodyWeightUnit.jin:
        final rate = projection.ratePerWeek * 2.0;
        final sign = rate >= 0 ? '+' : '';
        rateStr = '$sign${rate.toStringAsFixed(1)} 斤';
      case BodyWeightUnit.lb:
        final rate = projection.ratePerWeek * 2.20462;
        final sign = rate >= 0 ? '+' : '';
        rateStr = '$sign${rate.toStringAsFixed(1)} ${S.of(context).lbsLabel}';
      case BodyWeightUnit.st:
        // Decimal stones for rate display.
        final rate = projection.ratePerWeek * 2.20462 / 14;
        final sign = rate >= 0 ? '+' : '';
        rateStr = '$sign${rate.toStringAsFixed(2)} ${S.of(context).stLabel}';
    }
    var label = '$rateStr${S.of(context).trendsPerWeekSuffix}';
    if (projection.weeksToTarget != null) {
      label += ' · ~${projection.weeksToTarget} '
          '${S.of(context).trendsWeeksToGoalLabel}';
    }
    return label;
  }

  /// Logs a weight entry from the trends view, reusing the same dialog and
  /// persistence path as the home weight chip, then reloads the trend so the
  /// chart reflects the new point. Keeping weight editable here means it no
  /// longer lives only behind the home widget.
  Future<void> _logWeight(BuildContext context) async {
    final trendsBloc = context.read<TrendsBloc>();
    final rangeDays = trendsBloc.state is TrendsLoaded
        ? (trendsBloc.state as TrendsLoaded).rangeDays
        : 7;
    final user = await locator<GetUserUsecase>().getUserData();
    if (!context.mounted) return;
    final entered = await showDialog<({double weight, DateTime date})>(
      context: context,
      builder: (_) => SetWeightDialog(
        initialKg: user.weightKG,
        unit: bodyWeightUnit,
        allowDateSelection: true,
      ),
    );
    if (entered == null) return;
    // The dialog now always returns kg in the weight slot.
    final kg = entered.weight;
    final d = entered.date;
    await locator<AddWeightLogUsecase>().addEntry(
      WeightLogEntity(
        date: DateTime(d.year, d.month, d.day),
        weightKg: kg,
      ),
    );
    final updated = await locator<GetUserUsecase>().getUserData();
    await locator<ProfileBloc>().updateUser(updated);
    if (context.mounted) {
      trendsBloc.add(LoadTrendsEvent(rangeDays: rangeDays));
    }
  }
}

/// 吃有数风格「身体数据」卡片：体重、目标体重、真实 BMI + 半圆四色指针仪表盘 + 目标进度条。
class _BodyMetricsHeroCard extends StatefulWidget {
  final List<WeightLogEntity> weightEntries;
  final BodyWeightUnit bodyWeightUnit;
  final double? targetWeightKg;
  final AppPalette palette;

  const _BodyMetricsHeroCard({
    required this.weightEntries,
    required this.bodyWeightUnit,
    required this.targetWeightKg,
    required this.palette,
  });

  @override
  State<_BodyMetricsHeroCard> createState() => _BodyMetricsHeroCardState();
}

class _BodyMetricsHeroCardState extends State<_BodyMetricsHeroCard> {
  UserEntity? _user;

  @override
  void initState() {
    super.initState();
    _loadUser();
  }

  Future<void> _loadUser() async {
    final user = await locator<GetUserUsecase>().getUserData();
    if (!mounted) return;
    setState(() => _user = user);
  }

  Future<void> _recordWeight() async {
    HapticFeedback.lightImpact();
    final trendsBloc = context.read<TrendsBloc>();
    final rangeDays = trendsBloc.state is TrendsLoaded
        ? (trendsBloc.state as TrendsLoaded).rangeDays
        : 7;
    final user = _user ?? await locator<GetUserUsecase>().getUserData();
    if (!mounted) return;
    final currentKg = widget.weightEntries.isNotEmpty
        ? widget.weightEntries.last.weightKg
        : user.weightKG;
    final entered = await showDialog<({double weight, DateTime date})>(
      context: context,
      builder: (_) => SetWeightDialog(
        initialKg: currentKg,
        unit: widget.bodyWeightUnit,
        allowDateSelection: true,
      ),
    );
    if (entered == null || !mounted) return;
    final d = entered.date;
    await locator<AddWeightLogUsecase>().addEntry(
      WeightLogEntity(
        date: DateTime(d.year, d.month, d.day),
        weightKg: entered.weight,
      ),
    );
    final updated = await locator<GetUserUsecase>().getUserData();
    await locator<ProfileBloc>().updateUser(updated);
    if (!mounted) return;
    trendsBloc.add(LoadTrendsEvent(rangeDays: rangeDays));
    await _loadUser();
  }

  String _bmiLabel(double bmi) {
    if (bmi < 18.5) return '偏瘦';
    if (bmi < 24.0) return '健康';
    if (bmi < 28.0) return '超重';
    return '肥胖';
  }

  double? _estimateBodyFat(double bmi) {
    if (bmi <= 0 || _user == null) return null;
    final age = _user!.age.clamp(12, 100);
    final sexFactor = switch (_user!.gender) {
      UserGenderEntity.male => 1.0,
      UserGenderEntity.female => 0.0,
      _ => 0.5,
    };
    return (1.20 * bmi + 0.23 * age - 10.8 * sexFactor - 5.4).clamp(4.0, 55.0);
  }

  String _bodyFatLabel(double bf) {
    final isFemale = _user?.gender == UserGenderEntity.female;
    if (isFemale) {
      if (bf < 18) return '偏低';
      if (bf <= 28) return '健康';
      return '偏高';
    }
    if (bf < 10) return '偏低';
    if (bf <= 20) return '健康';
    return '偏高';
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    final currentKg = widget.weightEntries.isNotEmpty
        ? widget.weightEntries.last.weightKg
        : (_user?.weightKG ?? 0.0);
    final heightM = (_user?.heightCM ?? 170.0) / 100.0;
    final bmi = (currentKg > 0 && heightM > 0.5) ? currentKg / (heightM * heightM) : 0.0;

    final isLb = widget.bodyWeightUnit == BodyWeightUnit.lb;
    final isJin = widget.bodyWeightUnit == BodyWeightUnit.jin;
    final unitStr = isJin ? '斤' : (isLb ? 'lb' : 'kg');
    final displayWeight = isJin
        ? UnitCalc.kgToJin(currentKg)
        : (isLb ? UnitCalc.kgToLbs(currentKg) : currentKg);
    final targetKg = widget.targetWeightKg;
    final displayTarget = targetKg == null
        ? null
        : (isJin
            ? UnitCalc.kgToJin(targetKg)
            : (isLb ? UnitCalc.kgToLbs(targetKg) : targetKg));

    double? progress;
    String? progressSub;
    if (targetKg != null && currentKg > 0) {
      final startKg = widget.weightEntries.isNotEmpty ? widget.weightEntries.first.weightKg : currentKg;
      final totalSpan = (startKg - targetKg).abs();
      final diff = (currentKg - targetKg).abs();
      final displayDiff = isJin ? diff * 2.0 : (isLb ? diff * 2.20462 : diff);
      progress = totalSpan <= 0.05 ? 1.0 : (1.0 - (diff / totalSpan)).clamp(0.0, 1.0);
      progressSub = diff <= 0.1 ? '已达成目标' : '还差 ${displayDiff.toStringAsFixed(1)} $unitStr';
    }

    return AppCard(
      borderRadius: 24,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('身体数据', style: text.titleMedium),
              const Spacer(),
              FilledButton.tonalIcon(
                onPressed: _recordWeight,
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text('记体重'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('当前体重', style: text.labelSmall?.copyWith(color: palette.textMuted)),
                    const SizedBox(height: 2),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          currentKg > 0 ? displayWeight.toStringAsFixed(1) : '--',
                          style: text.displaySmall?.copyWith(height: 1.05),
                        ),
                        const SizedBox(width: 4),
                        Text(unitStr, style: text.bodyMedium?.copyWith(color: palette.textMuted)),
                      ],
                    ),
                    if (displayTarget != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        '目标 ${displayTarget.toStringAsFixed(1)} $unitStr',
                        style: text.labelSmall?.copyWith(color: palette.textMuted),
                      ),
                    ],
                    if (_estimateBodyFat(bmi) case final bf?) ...[
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Text(
                            '体脂率(估算) ',
                            style: text.labelSmall?.copyWith(color: palette.textMuted),
                          ),
                          Text(
                            '${bf.toStringAsFixed(1)}%',
                            style: text.labelSmall?.copyWith(
                              color: palette.textStrong,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              _bodyFatLabel(bf),
                              style: text.labelSmall?.copyWith(
                                color: scheme.primary,
                                fontSize: 10,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              if (bmi > 0)
                Row(
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('BMI', style: text.labelSmall?.copyWith(color: palette.textMuted)),
                        Text(bmi.toStringAsFixed(1), style: text.headlineSmall),
                        const SizedBox(height: 3),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: scheme.primary.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            _bmiLabel(bmi),
                            style: text.labelSmall?.copyWith(color: scheme.primary),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 72,
                      height: 46,
                      child: CustomPaint(
                        painter: _BmiGaugePainter(
                          bmi: bmi,
                          primary: scheme.primary,
                          carbs: palette.carbsColor,
                          fat: palette.fatColor,
                          protein: palette.proteinColor,
                          needleColor: palette.textStrong,
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
          if (progress != null && progressSub != null) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Text('目标进展', style: text.labelMedium),
                const Spacer(),
                Text(
                  '${(progress * 100).round()}% · $progressSub',
                  style: text.labelSmall?.copyWith(color: scheme.primary),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 7,
                backgroundColor: palette.surfaceMuted,
                valueColor: AlwaysStoppedAnimation<Color>(scheme.primary),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _BmiGaugePainter extends CustomPainter {
  final double bmi;
  final Color primary;
  final Color carbs;
  final Color fat;
  final Color protein;
  final Color needleColor;

  _BmiGaugePainter({
    required this.bmi,
    required this.primary,
    required this.carbs,
    required this.fat,
    required this.protein,
    required this.needleColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const strokeW = 5.5;
    final diameter = size.width - strokeW;
    final rect = Rect.fromLTWH(strokeW / 2, strokeW / 2, diameter, diameter);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeW
      ..strokeCap = StrokeCap.round;

    double rad(double deg) => deg * math.pi / 180;
    paint.color = carbs;
    canvas.drawArc(rect, rad(180), rad(34), false, paint);
    paint.color = primary;
    canvas.drawArc(rect, rad(220), rad(52), false, paint);
    paint.color = fat;
    canvas.drawArc(rect, rad(278), rad(38), false, paint);
    paint.color = protein;
    canvas.drawArc(rect, rad(322), rad(38), false, paint);

    final norm = ((bmi - 15.0) / 20.0).clamp(0.0, 1.0);
    final angle = rad(180.0 + norm * 180.0);
    final center = Offset(size.width / 2, diameter / 2 + strokeW / 2);
    final len = diameter * 0.36;
    final tip = Offset(center.dx + len * math.cos(angle), center.dy + len * math.sin(angle));

    canvas.drawLine(
      center,
      tip,
      Paint()
        ..color = needleColor
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(center, 3.2, Paint()..color = needleColor);
  }

  @override
  bool shouldRepaint(covariant _BmiGaugePainter oldDelegate) =>
      oldDelegate.bmi != bmi || oldDelegate.primary != primary;
}
