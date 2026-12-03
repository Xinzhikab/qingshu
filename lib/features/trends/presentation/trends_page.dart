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
import 'package:opennutritracker/core/utils/calc/weight_moving_average.dart';
import 'package:opennutritracker/core/utils/energy_display.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/profile/presentation/bloc/profile_bloc.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/set_target_weight_dialog.dart';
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
            _TrendInsightBanner(
              days: state.days,
              weightEntries: state.weight,
              bodyWeightUnit: state.bodyWeightUnit,
              targetWeightKg: state.targetWeightKg,
              rangeDays: state.windowDays,
              palette: palette,
            ),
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final options = <(int, String)>[
      (7, isZh ? '近一周' : '7d'),
      (30, isZh ? '近一月' : '30d'),
      (90, isZh ? '近90天' : '90d'),
      (0, isZh ? '全部' : S.of(context).allItemsLabel),
    ];

    return Semantics(
      identifier: 'trends-range-selector',
      child: AppCard(
        borderRadius: 99,
        padding: const EdgeInsets.all(4),
        child: Row(
          children: [
            for (final (value, label) in options)
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (value == rangeDays) return;
                    HapticFeedback.selectionClick();
                    context
                        .read<TrendsBloc>()
                        .add(LoadTrendsEvent(rangeDays: value));
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: value == rangeDays
                          ? scheme.primary
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.labelLarge?.copyWith(
                        fontSize: 13.5,
                        fontWeight: value == rangeDays
                            ? FontWeight.w800
                            : FontWeight.w600,
                        color: value == rangeDays
                            ? scheme.onPrimary
                            : palette.textStrong,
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
}

/// 阶段趋势暖心小结卡（借鉴 MacroFactor + 薄荷健康：用 7 日平滑趋势与缓冲区间解读数据，减少焦虑）
class _TrendInsightBanner extends StatelessWidget {
  final List<TrackedDayEntity> days;
  final List<WeightLogEntity> weightEntries;
  final BodyWeightUnit bodyWeightUnit;
  final double? targetWeightKg;
  final int rangeDays;
  final AppPalette palette;

  const _TrendInsightBanner({
    required this.days,
    required this.weightEntries,
    required this.bodyWeightUnit,
    required this.targetWeightKg,
    required this.rangeDays,
    required this.palette,
  });

  double _toUnit(double kg) => switch (bodyWeightUnit) {
        BodyWeightUnit.jin => UnitCalc.kgToJin(kg),
        BodyWeightUnit.lb => UnitCalc.kgToLbs(kg),
        BodyWeightUnit.st => kg * 2.20462 / 14,
        BodyWeightUnit.kg => kg,
      };

  String get _unitLabel => switch (bodyWeightUnit) {
        BodyWeightUnit.jin => '斤',
        BodyWeightUnit.lb => 'lb',
        BodyWeightUnit.st => 'st',
        BodyWeightUnit.kg => 'kg',
      };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    // 1. 7 日平滑趋势体重
    final maSeries = WeightMovingAverage(windowDays: 7).compute(weightEntries);
    final latestMaKg = maSeries.isNotEmpty ? maSeries.last.weightKg : null;
    final prevMaKg = maSeries.length >= 2
        ? maSeries[math.max(0, maSeries.length - 8)].weightKg
        : null;
    final maDeltaKg =
        (latestMaKg != null && prevMaKg != null) ? latestMaKg - prevMaKg : null;

    // 2. 饮食记录天数 & 缓冲区间内达标天数（目标 +100 kcal 缓冲，不制造焦虑）
    final loggedDays = days.where((d) => d.caloriesTracked > 0).toList();
    final onBudgetDays = loggedDays.where((d) {
      if (d.calorieGoal <= 0) return true;
      return d.caloriesTracked <= d.calorieGoal + 100;
    }).length;
    final avgProtein = loggedDays.isEmpty
        ? 0.0
        : loggedDays.fold<double>(0, (s, d) => s + (d.proteinTracked ?? 0)) /
            loggedDays.length;

    // 3. 拼装温和、说人话的一句话结论
    final String headline;
    final String detail;
    if (loggedDays.isEmpty && weightEntries.isEmpty) {
      headline = '慢慢来，随时都可以开始记录';
      detail = '记下今天的第一顿饭或体重，这里会自动为你生成平滑趋势和阶段小结。';
    } else if (maDeltaKg != null && targetWeightKg != null && latestMaKg != null) {
      final wantLose = targetWeightKg! < latestMaKg;
      final movingTowardGoal =
          (wantLose && maDeltaKg <= -0.05) || (!wantLose && maDeltaKg >= 0.05);
      final tinyFluctuation = maDeltaKg.abs() < 0.25;
      if (movingTowardGoal) {
        headline = '趋势稳步向目标靠拢';
        detail = loggedDays.isNotEmpty
            ? '7 日平滑趋势正在朝目标方向推进，已记录 ${loggedDays.length} 天饮食（$onBudgetDays 天在舒适预算内），继续保持这个节奏就好。'
            : '7 日平滑趋势正稳步向目标靠近，保持当前作息与节奏即可。';
      } else if (tinyFluctuation) {
        headline = '近期体重平稳，短期小波动很正常';
        detail = '盐分、碳水和水分都会让单日体重起伏 1~2 斤，看 7 日平滑趋势线更准，不用为某一天焦虑。';
      } else {
        headline = '近期趋势略有起伏，微调即可回归节奏';
        detail = loggedDays.isNotEmpty
            ? '已记录 ${loggedDays.length} 天饮食（$onBudgetDays 天在预算内），接下来几天略微控制晚餐碳水或增加一点步行就能平滑拉回。'
            : '可以连续记几天饮食和体重，帮你更准确地找到热量平衡点。';
      }
    } else if (loggedDays.isNotEmpty) {
      final rate = onBudgetDays / loggedDays.length;
      headline = rate >= 0.7 ? '饮食节奏很稳，状态在线' : '保持记录本身就是很大的进步';
      detail =
          '本周期已记录 ${loggedDays.length} 天，其中 $onBudgetDays 天在舒适预算内，日均蛋白质约 ${avgProtein.round()}g。';
    } else {
      headline = '持续记录体重，趋势会越来越清晰';
      detail = '建议每周称重 3~4 次，7 日平滑曲线会自动滤掉日常水分波动。';
    }

    final chips = <(String, Color)>[
      if (latestMaKg != null)
        ('7日趋势 ${_toUnit(latestMaKg).toStringAsFixed(1)} $_unitLabel', scheme.primary),
      if (loggedDays.isNotEmpty)
        ('预算内 $onBudgetDays/${loggedDays.length} 天', palette.proteinColor),
      if (avgProtein >= 10)
        ('日均蛋白 ${avgProtein.round()}g', palette.carbsColor),
    ];

    return AppCard(
      borderRadius: 20,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.auto_awesome_rounded,
                  size: 16,
                  color: scheme.primary,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  headline,
                  style: text.titleSmall?.copyWith(
                    color: palette.textStrong,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            detail,
            style: text.bodySmall?.copyWith(
              color: palette.textMuted,
              height: 1.45,
            ),
          ),
          if (chips.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final (label, color) in chips)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      label,
                      style: text.labelSmall?.copyWith(
                        color: color,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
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

class _CaloriesTrendCard extends StatefulWidget {
  final List<TrackedDayEntity> days;
  final int rangeDays;
  final AppPalette palette;
  const _CaloriesTrendCard({
    required this.days,
    required this.rangeDays,
    required this.palette,
  });

  @override
  State<_CaloriesTrendCard> createState() => _CaloriesTrendCardState();
}

class _CaloriesTrendCardState extends State<_CaloriesTrendCard> {
  int? _selectedX;

  @override
  void didUpdateWidget(covariant _CaloriesTrendCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rangeDays != widget.rangeDays) {
      _selectedX = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final days = widget.days;
    final rangeDays = widget.rangeDays;
    final palette = widget.palette;
    final text = Theme.of(context).textTheme;
    final accent = Theme.of(context).colorScheme.primary;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final byDay = {
      for (final d in days) DateTime(d.day.year, d.day.month, d.day.day): d
    };
    final spots = <FlSpot>[];
    final goals = <double>[];
    final loggedValues = <double>[];
    var onBudgetDays = 0;

    for (int i = 0; i < rangeDays; i++) {
      final day = today.subtract(Duration(days: rangeDays - 1 - i));
      final d = byDay[DateTime(day.year, day.month, day.day)];
      final tracked = d?.caloriesTracked ?? 0;
      final converted = EnergyDisplay.convert(context, tracked);
      spots.add(FlSpot(i.toDouble(), converted));
      if (tracked > 0) {
        loggedValues.add(converted);
        if (d != null &&
            (d.calorieGoal <= 0 || tracked <= d.calorieGoal + 100)) {
          onBudgetDays++;
        }
      }
      if (d != null && d.calorieGoal > 0) {
        goals.add(EnergyDisplay.convert(context, d.calorieGoal));
      }
    }

    final avgGoal =
        goals.isEmpty ? 0.0 : goals.reduce((a, b) => a + b) / goals.length;
    final avgLogged = loggedValues.isEmpty
        ? 0.0
        : loggedValues.reduce((a, b) => a + b) / loggedValues.length;
    final diffVsGoal = avgGoal > 0 && loggedValues.isNotEmpty
        ? (avgLogged - avgGoal).round()
        : null;
    final maxTracked = spots.fold<double>(0, (m, s) => s.y > m ? s.y : m);
    final maxY =
        [maxTracked, avgGoal].reduce((a, b) => a > b ? a : b) * 1.18 + 1;
    final labelInterval = (rangeDays / 4).ceilToDouble().clamp(1.0, 365.0);
    final unit = EnergyDisplay.unitLabel(context);
    final activeX =
        (_selectedX != null && _selectedX! >= 0 && _selectedX! < spots.length)
            ? _selectedX
            : null;

    // 舒适缓冲带（±100 kcal）：温和提示热量缺口/盈余，不制造焦虑
    final String? balanceText;
    final Color balanceColor;
    if (diffVsGoal == null) {
      balanceText = null;
      balanceColor = palette.textMuted;
    } else if (diffVsGoal.abs() <= 100) {
      balanceText = '日均基本持平';
      balanceColor = accent;
    } else if (diffVsGoal < 0) {
      balanceText = '日均缺口 ${diffVsGoal.abs()} $unit';
      balanceColor = accent;
    } else {
      balanceText = '日均略高 +$diffVsGoal $unit';
      balanceColor = palette.fatColor;
    }

    // Apple Health 风格原位头部切换：选中某天时直接替换右上角数值，不额外插入条幅、零跳动
    final DateTime? selDay = activeX != null
        ? today.subtract(Duration(days: rangeDays - 1 - activeX))
        : null;
    final int? selVal = activeX != null ? spots[activeX].y.round() : null;
    final String? selStatus;
    final Color selStatusColor;
    if (selVal == null || avgGoal <= 0) {
      selStatus = null;
      selStatusColor = palette.textMuted;
    } else if (selVal == 0) {
      selStatus = '未记录';
      selStatusColor = palette.textMuted;
    } else if (selVal <= avgGoal + 100) {
      selStatus = '舒适预算内';
      selStatusColor = accent;
    } else {
      selStatus = '略高 +${(selVal - avgGoal).round()}';
      selStatusColor = palette.fatColor;
    }

    final headerRightValue = selDay != null && selVal != null
        ? '${selDay.month}/${selDay.day} · $selVal $unit'
        : (loggedValues.isNotEmpty ? '日均 ${avgLogged.round()} $unit' : null);
    final headerRightBadge = selDay != null ? selStatus : balanceText;
    final headerRightBadgeColor = selDay != null ? selStatusColor : balanceColor;

    return AppCard(
      padding: const EdgeInsets.all(Dimens.spacing20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 44,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(S.of(context).trendsCaloriesLabel,
                          style: text.titleMedium),
                      const SizedBox(height: 2),
                      Text(
                        loggedValues.isEmpty
                            ? '本周期暂无饮食记录'
                            : '已记 ${loggedValues.length}/$rangeDays 天 · 预算内 $onBudgetDays 天',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            text.bodySmall?.copyWith(color: palette.textMuted),
                      ),
                    ],
                  ),
                ),
                if (headerRightValue != null)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: selDay != null
                        ? () => setState(() => _selectedX = null)
                        : null,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          headerRightValue,
                          style: text.titleSmall?.copyWith(
                            color: selDay != null ? accent : palette.textStrong,
                            fontWeight: FontWeight.w800,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (headerRightBadge != null) ...[
                          const SizedBox(height: 2),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 1.5),
                            decoration: BoxDecoration(
                              color:
                                  headerRightBadgeColor.withValues(alpha: 0.13),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              headerRightBadge,
                              style: text.labelSmall?.copyWith(
                                color: headerRightBadgeColor,
                                fontWeight: FontWeight.w700,
                                fontSize: 10.5,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: Dimens.spacing12),
          Semantics(
            label: S.of(context).trendsCaloriesLabel,
            child: SizedBox(
              height: 165,
              child: LineChart(
                LineChartData(
                  minX: 0,
                  maxX: (rangeDays - 1).toDouble(),
                  minY: 0,
                  maxY: maxY,
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    horizontalInterval: (maxY / 3).clamp(100, 2000),
                    getDrawingHorizontalLine: (_) => FlLine(
                      color: palette.textMuted.withValues(alpha: 0.12),
                      strokeWidth: 1,
                    ),
                  ),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false)),
                    rightTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false)),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 40,
                        interval: (maxY / 3).clamp(100, 2000),
                        minIncluded: false,
                        maxIncluded: false,
                        getTitlesWidget: (value, meta) => Text(
                          value.round().toString(),
                          style: text.labelSmall?.copyWith(
                              color: palette.textMuted, fontSize: 10.5),
                        ),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 24,
                        interval: labelInterval,
                        getTitlesWidget: (value, meta) {
                          final idx = value.round();
                          if (idx < 0 || idx >= rangeDays) {
                            return const SizedBox.shrink();
                          }
                          final day = today
                              .subtract(Duration(days: rangeDays - 1 - idx));
                          return Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              '${day.month}/${day.day}',
                              style: text.labelSmall?.copyWith(
                                  color: palette.textMuted, fontSize: 10.5),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  lineTouchData: LineTouchData(
                    handleBuiltInTouches: false,
                    touchSpotThreshold: double.infinity,
                    touchCallback: (event, response) {
                      final isTapUp = event is FlTapUpEvent;
                      final isDrag = event is FlPanUpdateEvent ||
                          event is FlLongPressStart ||
                          event is FlLongPressMoveUpdate;
                      if (!isTapUp && !isDrag) return;
                      final touched = response?.lineBarSpots;
                      if (touched == null || touched.isEmpty) return;
                      final nextX = touched.first.x.round();
                      if (isTapUp && nextX == _selectedX) {
                        HapticFeedback.selectionClick();
                        setState(() => _selectedX = null);
                        return;
                      }
                      if (nextX != _selectedX) {
                        HapticFeedback.selectionClick();
                        setState(() => _selectedX = nextX);
                      }
                    },
                  ),
                  extraLinesData: ExtraLinesData(
                    horizontalLines: [
                      if (avgGoal > 0)
                        HorizontalLine(
                          y: avgGoal,
                          color: palette.textMuted.withValues(alpha: 0.65),
                          strokeWidth: 1.2,
                          dashArray: const [6, 4],
                          label: HorizontalLineLabel(
                            show: true,
                            alignment: Alignment.topRight,
                            style: text.labelSmall?.copyWith(
                              color: palette.textMuted,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                            labelResolver: (_) => '目标 ${avgGoal.round()}',
                          ),
                        ),
                    ],
                    verticalLines: [
                      if (activeX != null)
                        VerticalLine(
                          x: activeX.toDouble(),
                          color: accent.withValues(alpha: 0.45),
                          strokeWidth: 1.4,
                          dashArray: const [4, 4],
                        ),
                    ],
                  ),
                  lineBarsData: [
                    LineChartBarData(
                      spots: spots,
                      isCurved: true,
                      preventCurveOverShooting: true,
                      color: accent,
                      barWidth: 2.8,
                      dotData: FlDotData(
                        show: rangeDays <= 14 || activeX != null,
                        checkToShowDot: (spot, _) =>
                            rangeDays <= 14 || spot.x.round() == activeX,
                        getDotPainter: (spot, percent, bar, index) {
                          final isSelected =
                              activeX != null && spot.x.round() == activeX;
                          return FlDotCirclePainter(
                            radius: isSelected ? 5.5 : (spot.y > 0 ? 3 : 2),
                            color: isSelected
                                ? accent
                                : (spot.y > 0
                                    ? Colors.white
                                    : palette.textMuted.withValues(alpha: 0.4)),
                            strokeWidth: isSelected ? 2.5 : 2,
                            strokeColor: isSelected
                                ? Colors.white
                                : (spot.y > 0
                                    ? accent
                                    : palette.textMuted.withValues(alpha: 0.4)),
                          );
                        },
                      ),
                      belowBarData: BarAreaData(
                        show: true,
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            accent.withValues(alpha: 0.16),
                            accent.withValues(alpha: 0.0),
                          ],
                        ),
                      ),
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

class _WaterTrendCard extends StatefulWidget {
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

  @override
  State<_WaterTrendCard> createState() => _WaterTrendCardState();
}

class _WaterTrendCardState extends State<_WaterTrendCard> {
  int? _selectedX;

  @override
  void didUpdateWidget(covariant _WaterTrendCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rangeDays != widget.rangeDays) {
      _selectedX = null;
    }
  }

  double _toUnit(num ml) =>
      widget.usesImperialUnits ? UnitCalc.mlToFlOz(ml.toDouble()) : ml.toDouble();

  @override
  Widget build(BuildContext context) {
    final rangeDays = widget.rangeDays;
    final palette = widget.palette;
    final goalMl = widget.goalMl;
    final text = Theme.of(context).textTheme;
    final color = palette.proteinColor;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final spots = <FlSpot>[];
    var sum = 0;
    var loggedDays = 0;
    var reachedGoalDays = 0;
    for (int i = 0; i < rangeDays; i++) {
      final day = today.subtract(Duration(days: rangeDays - 1 - i));
      final ml = widget.waterByDay[DateTime(day.year, day.month, day.day)] ?? 0;
      spots.add(FlSpot(i.toDouble(), _toUnit(ml)));
      if (ml > 0) {
        sum += ml;
        loggedDays++;
        if (goalMl > 0 && ml >= goalMl) reachedGoalDays++;
      }
    }
    // 按已记录天数计算日均，避免漏记拉低平均值
    final avgMl = loggedDays == 0 ? 0 : (sum / loggedDays).round();
    final goal = _toUnit(goalMl);
    final maxWater = spots.fold<double>(0, (m, s) => s.y > m ? s.y : m);
    final maxY = [maxWater, goal].reduce((a, b) => a > b ? a : b) * 1.18 + 1;
    final labelInterval = (rangeDays / 4).ceilToDouble().clamp(1.0, 365.0);
    final unitStr = widget.usesImperialUnits ? 'fl oz' : 'ml';
    final activeX =
        (_selectedX != null && _selectedX! >= 0 && _selectedX! < spots.length)
            ? _selectedX
            : null;

    final DateTime? selDay = activeX != null
        ? today.subtract(Duration(days: rangeDays - 1 - activeX))
        : null;
    final int? selVal = activeX != null ? spots[activeX].y.round() : null;
    final int? selPct =
        (selVal != null && goal > 0) ? ((selVal / goal) * 100).round() : null;

    return AppCard(
      padding: const EdgeInsets.all(Dimens.spacing20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 44,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      AutoSizeText(
                        S.of(context).trendsWaterLabel,
                        style: text.titleMedium,
                        maxLines: 1,
                        minFontSize: 12,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        loggedDays == 0
                            ? '本周期暂无饮水记录'
                            : '已记 $loggedDays/$rangeDays 天 · 达标 $reachedGoalDays 天',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            text.bodySmall?.copyWith(color: palette.textMuted),
                      ),
                    ],
                  ),
                ),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: selDay != null
                      ? () => setState(() => _selectedX = null)
                      : null,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        selDay != null && selVal != null
                            ? '${selDay.month}/${selDay.day} · $selVal $unitStr'
                            : (widget.usesImperialUnits
                                ? S.of(context).waterChipLabelFlOz(
                                    _toUnit(avgMl).round(), goal.round())
                                : S.of(context).waterChipLabel(avgMl, goalMl)),
                        style: text.titleSmall?.copyWith(
                          color: selDay != null ? color : palette.textStrong,
                          fontWeight: FontWeight.w800,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      if (selPct != null) ...[
                        const SizedBox(height: 2),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.13),
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            '达标 $selPct%',
                            style: text.labelSmall?.copyWith(
                              color: color,
                              fontWeight: FontWeight.w700,
                              fontSize: 10.5,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: Dimens.spacing12),
          Semantics(
            label: S.of(context).trendsWaterLabel,
            child: SizedBox(
              height: 155,
              child: LineChart(
                LineChartData(
                  minX: 0,
                  maxX: (rangeDays - 1).toDouble(),
                  minY: 0,
                  maxY: maxY,
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    horizontalInterval: (maxY / 3).clamp(10, 2000),
                    getDrawingHorizontalLine: (_) => FlLine(
                      color: palette.textMuted.withValues(alpha: 0.12),
                      strokeWidth: 1,
                    ),
                  ),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false)),
                    rightTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false)),
                    leftTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false)),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 24,
                        interval: labelInterval,
                        getTitlesWidget: (value, meta) {
                          final idx = value.round();
                          if (idx < 0 || idx >= rangeDays) {
                            return const SizedBox.shrink();
                          }
                          final day = today
                              .subtract(Duration(days: rangeDays - 1 - idx));
                          return Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              '${day.month}/${day.day}',
                              style: text.labelSmall?.copyWith(
                                  color: palette.textMuted, fontSize: 10.5),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  lineTouchData: LineTouchData(
                    handleBuiltInTouches: false,
                    touchSpotThreshold: double.infinity,
                    touchCallback: (event, response) {
                      final isTapUp = event is FlTapUpEvent;
                      final isDrag = event is FlPanUpdateEvent ||
                          event is FlLongPressStart ||
                          event is FlLongPressMoveUpdate;
                      if (!isTapUp && !isDrag) return;
                      final touched = response?.lineBarSpots;
                      if (touched == null || touched.isEmpty) return;
                      final nextX = touched.first.x.round();
                      if (isTapUp && nextX == _selectedX) {
                        HapticFeedback.selectionClick();
                        setState(() => _selectedX = null);
                        return;
                      }
                      if (nextX != _selectedX) {
                        HapticFeedback.selectionClick();
                        setState(() => _selectedX = nextX);
                      }
                    },
                  ),
                  extraLinesData: ExtraLinesData(
                    horizontalLines: [
                      if (goalMl > 0)
                        HorizontalLine(
                          y: goal,
                          color: palette.textMuted.withValues(alpha: 0.65),
                          strokeWidth: 1.2,
                          dashArray: const [6, 4],
                        ),
                    ],
                    verticalLines: [
                      if (activeX != null)
                        VerticalLine(
                          x: activeX.toDouble(),
                          color: color.withValues(alpha: 0.45),
                          strokeWidth: 1.4,
                          dashArray: const [4, 4],
                        ),
                    ],
                  ),
                  lineBarsData: [
                    LineChartBarData(
                      spots: spots,
                      isCurved: true,
                      preventCurveOverShooting: true,
                      color: color,
                      barWidth: 2.8,
                      dotData: FlDotData(
                        show: rangeDays <= 14 || activeX != null,
                        checkToShowDot: (spot, _) =>
                            rangeDays <= 14 || spot.x.round() == activeX,
                        getDotPainter: (spot, percent, bar, index) {
                          final isSelected =
                              activeX != null && spot.x.round() == activeX;
                          return FlDotCirclePainter(
                            radius: isSelected ? 5.5 : 3,
                            color: isSelected ? color : Colors.white,
                            strokeWidth: isSelected ? 2.5 : 2,
                            strokeColor: isSelected ? Colors.white : color,
                          );
                        },
                      ),
                      belowBarData: BarAreaData(
                        show: true,
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            color.withValues(alpha: 0.16),
                            color.withValues(alpha: 0.0),
                          ],
                        ),
                      ),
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

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    // 只统计有饮食记录的天数，避免在「近一月/近90天」下被未记录的 0 天稀释成假低值
    final loggedDays = days.where((d) => d.caloriesTracked > 0).toList();
    final denom = loggedDays.isEmpty ? 1 : loggedDays.length;

    double avgOf(double? Function(TrackedDayEntity) pick) {
      if (loggedDays.isEmpty) return 0;
      return loggedDays.fold<double>(0, (s, d) => s + (pick(d) ?? 0)) / denom;
    }

    final carbsIn = avgOf((d) => d.carbsTracked);
    final carbsGoal = avgOf((d) => d.carbsGoal);
    final fatIn = avgOf((d) => d.fatTracked);
    final fatGoal = avgOf((d) => d.fatGoal);
    final proteinIn = avgOf((d) => d.proteinTracked);
    final proteinGoal = avgOf((d) => d.proteinGoal);

    final totalMacroKcal = carbsIn * 4 + proteinIn * 4 + fatIn * 9;
    final carbsPct = totalMacroKcal > 0 ? (carbsIn * 4 / totalMacroKcal * 100).round() : 0;
    final proteinPct = totalMacroKcal > 0 ? (proteinIn * 4 / totalMacroKcal * 100).round() : 0;
    final fatPct = totalMacroKcal > 0 ? (100 - carbsPct - proteinPct).clamp(0, 100) : 0;

    final rows = [
      (S.of(context).carbsLabel, carbsIn, carbsGoal, palette.carbs, carbsPct),
      (S.of(context).proteinLabel, proteinIn, proteinGoal, palette.protein, proteinPct),
      (S.of(context).fatLabel, fatIn, fatGoal, palette.fat, fatPct),
    ];

    return AppCard(
      padding: const EdgeInsets.all(Dimens.spacing20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(S.of(context).trendsDailyAverageLabel,
                    style: text.titleMedium),
              ),
              Text(
                loggedDays.isEmpty
                    ? '暂无记录'
                    : '按已记 ${loggedDays.length} 天日均',
                style: text.labelSmall?.copyWith(color: palette.textMuted),
              ),
            ],
          ),
          if (totalMacroKcal > 0) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: SizedBox(
                height: 8,
                child: Row(
                  children: [
                    if (carbsPct > 0)
                      Expanded(
                        flex: carbsPct,
                        child: Container(color: palette.carbs),
                      ),
                    if (proteinPct > 0)
                      Expanded(
                        flex: proteinPct,
                        child: Container(color: palette.protein),
                      ),
                    if (fatPct > 0)
                      Expanded(
                        flex: fatPct,
                        child: Container(color: palette.fat),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '供能比：碳水 $carbsPct% · 蛋白 $proteinPct% · 脂肪 $fatPct%',
              style: text.labelSmall?.copyWith(color: palette.textMuted),
            ),
          ],
          const SizedBox(height: Dimens.spacing16),
          for (final (label, intake, goal, color, _) in rows) ...[
            Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    label,
                    style: text.labelMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: Dimens.spacing8),
                Text(
                  goal > 0
                      ? '${intake.round()} / ${goal.round()} g (${((intake / goal) * 100).round()}%)'
                      : '${intake.round()} g',
                  style: text.bodySmall?.copyWith(
                    color: palette.textStrong,
                    fontWeight: FontWeight.w700,
                  ),
                ),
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
            const SizedBox(height: Dimens.spacing12),
          ],
        ],
      ),
    );
  }
}

class _WeightCard extends StatefulWidget {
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
  State<_WeightCard> createState() => _WeightCardState();
}

class _WeightCardState extends State<_WeightCard> {
  WeightChartSelection? _selected;
  int _clearSignal = 0;

  List<WeightLogEntity> get entries => widget.entries;
  BodyWeightUnit get bodyWeightUnit => widget.bodyWeightUnit;
  double? get targetWeightKg => widget.targetWeightKg;
  int get rangeDays => widget.rangeDays;
  AppPalette get palette => widget.palette;

  @override
  void didUpdateWidget(covariant _WeightCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rangeDays != widget.rangeDays) {
      _selected = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final projection = weightProjection(
      [for (final e in entries) (date: e.date, kg: e.weightKg)],
      targetWeightKg,
    );
    final sel = _selected;

    return AppCard(
      padding: const EdgeInsets.all(Dimens.spacing20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Apple Health 风格固定高度头部：选中某天时原位切换为当日实测+7日趋势，零跳动、无黑条幅
          SizedBox(
            height: 48,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: sel != null
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.baseline,
                              textBaseline: TextBaseline.alphabetic,
                              children: [
                                if (sel.rawValue case final raw?)
                                  Text(
                                    '${raw.toStringAsFixed(1)}${sel.unitSuffix}',
                                    style: text.titleLarge?.copyWith(
                                      color: palette.textStrong,
                                      fontWeight: FontWeight.w800,
                                      height: 1.1,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures()
                                      ],
                                    ),
                                  ),
                                if (sel.trendValue case final tr?) ...[
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 7, vertical: 1.5),
                                    decoration: BoxDecoration(
                                      color:
                                          scheme.primary.withValues(alpha: 0.13),
                                      borderRadius: BorderRadius.circular(99),
                                    ),
                                    child: Text(
                                      '趋势 ${tr.toStringAsFixed(1)}${sel.unitSuffix}',
                                      style: text.labelSmall?.copyWith(
                                        color: scheme.primary,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 10.5,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures()
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${sel.date.month}月${sel.date.day}日 · 再次轻点可取消锁定',
                              style: text.bodySmall
                                  ?.copyWith(color: palette.textMuted),
                            ),
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            AutoSizeText(
                              S.of(context).weightHistoryWeightLabel,
                              style: text.titleMedium,
                              maxLines: 1,
                              minFontSize: 12,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (projection != null)
                              Text(
                                _projectionLabel(context, projection),
                                style: text.bodySmall
                                    ?.copyWith(color: palette.textMuted),
                              ),
                          ],
                        ),
                ),
                if (sel != null)
                  IconButton(
                    tooltip: '恢复默认视图',
                    icon: Icon(Icons.close_rounded,
                        size: 20, color: palette.textMuted),
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _selected = null;
                        _clearSignal++;
                      });
                    },
                  )
                else
                  Semantics(
                    identifier: 'trends-log-weight',
                    container: true,
                    child: IconButton(
                      tooltip: S.of(context).weightHistoryAddEntry,
                      icon: const Icon(Icons.add_rounded),
                      onPressed: () => _logWeight(context),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          _buildLegend(context),
          const SizedBox(height: 4),
          WeightTrendChart(
            entries: entries,
            bodyWeightUnit: bodyWeightUnit,
            targetWeightKg: targetWeightKg,
            windowDays: rangeDays,
            clearSignal: _clearSignal,
            onSelectionChanged: (selection) {
              setState(() => _selected = selection);
            },
          ),
          if (entries.isNotEmpty) ...[
            const SizedBox(height: Dimens.spacing12),
            _buildSummaryPill(context),
          ],
        ],
      ),
    );
  }

  Widget _buildLegend(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 14,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 14,
              height: 3,
              decoration: BoxDecoration(
                color: scheme.primary,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 5),
            Text('7日平滑趋势',
                style: text.labelSmall?.copyWith(
                    color: palette.textStrong, fontWeight: FontWeight.w600)),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                border: Border.all(color: scheme.primary, width: 1.8),
              ),
            ),
            const SizedBox(width: 5),
            Text('实测体重',
                style: text.labelSmall?.copyWith(color: palette.textMuted)),
          ],
        ),
        if (targetWeightKg != null)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('---',
                  style: text.labelSmall?.copyWith(
                      color: palette.textMuted, letterSpacing: -1)),
              const SizedBox(width: 4),
              Text('目标',
                  style: text.labelSmall?.copyWith(color: palette.textMuted)),
            ],
          ),
      ],
    );
  }

  Widget _buildSummaryPill(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final isLb = bodyWeightUnit == BodyWeightUnit.lb;
    final isJin = bodyWeightUnit == BodyWeightUnit.jin;
    final unit = isJin ? '斤' : (isLb ? 'lb' : 'kg');
    double conv(double kg) => isJin
        ? UnitCalc.kgToJin(kg)
        : (isLb ? UnitCalc.kgToLbs(kg) : kg);

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final windowStart =
        DateTime(today.year, today.month, today.day - (rangeDays - 1));
    final inWindow = entries
        .where((e) => !e.date.isBefore(windowStart) && !e.date.isAfter(today))
        .toList();
    final scope = inWindow.isNotEmpty ? inWindow : entries;

    final maSeries = WeightMovingAverage(windowDays: 7).compute(entries);
    final trendVal = maSeries.isNotEmpty
        ? conv(maSeries.last.weightKg)
        : conv(scope.last.weightKg);
    final rawDiff = scope.last.weightKg - scope.first.weightKg;
    final diffVal = isJin
        ? rawDiff * 2.0
        : (isLb ? rawDiff * 2.20462 : rawDiff);
    final diffStr = diffVal.abs() < 0.05
        ? '0.0'
        : '${diffVal > 0 ? '+' : ''}${diffVal.toStringAsFixed(1)}';
    final minVal = conv(
        scope.map((e) => e.weightKg).reduce((a, b) => a < b ? a : b));
    final maxVal = conv(
        scope.map((e) => e.weightKg).reduce((a, b) => a > b ? a : b));

    Widget metricCol(String label, String value, Color valueColor) {
      return Expanded(
        child: Column(
          children: [
            Text(label,
                style: text.labelSmall?.copyWith(
                    color: palette.textMuted, fontSize: 10.5)),
            const SizedBox(height: 2),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.labelMedium?.copyWith(
                color: valueColor,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          metricCol(
            '7日趋势',
            '${trendVal.toStringAsFixed(1)} $unit',
            scheme.primary,
          ),
          Container(
              width: 1,
              height: 24,
              color: palette.textMuted.withValues(alpha: 0.18)),
          metricCol(
            '区间变化',
            '$diffStr $unit',
            diffVal <= 0 ? scheme.primary : palette.fatColor,
          ),
          Container(
              width: 1,
              height: 24,
              color: palette.textMuted.withValues(alpha: 0.18)),
          metricCol(
            '区间波动',
            '${minVal.toStringAsFixed(1)}~${maxVal.toStringAsFixed(1)}',
            palette.textStrong,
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

  Future<void> _editTargetWeight() async {
    HapticFeedback.selectionClick();
    final trendsBloc = context.read<TrendsBloc>();
    final rangeDays = trendsBloc.state is TrendsLoaded
        ? (trendsBloc.state as TrendsLoaded).rangeDays
        : 7;
    final user = _user ?? await locator<GetUserUsecase>().getUserData();
    if (!mounted) return;
    final currentKg = widget.weightEntries.isNotEmpty
        ? widget.weightEntries.last.weightKg
        : user.weightKG;
    final result = await showDialog<TargetWeightDialogResult>(
      context: context,
      builder: (_) => SetTargetWeightDialog(
        initialKg: widget.targetWeightKg ?? currentKg,
        hasExistingTarget: widget.targetWeightKg != null,
        unit: widget.bodyWeightUnit,
      ),
    );
    if (result == null || !mounted) return;
    user.targetWeightKg = result.clear ? null : result.value;
    await locator<ProfileBloc>().updateUser(user);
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
    String? nextMilestoneText;
    if (targetKg != null && currentKg > 0) {
      final isLosing = targetKg < currentKg;
      // 减脂时以历史最高/起始体重作起点，增重时以历史最低/起始体重作起点，避免小幅反弹把进度归零
      final startKg = widget.weightEntries.isNotEmpty
          ? (isLosing
              ? widget.weightEntries
                  .map((e) => e.weightKg)
                  .reduce((a, b) => a > b ? a : b)
              : widget.weightEntries
                  .map((e) => e.weightKg)
                  .reduce((a, b) => a < b ? a : b))
          : currentKg;
      final totalSpan = (startKg - targetKg).abs();
      final diff = (currentKg - targetKg).abs();
      final displayDiff = isJin ? diff * 2.0 : (isLb ? diff * 2.20462 : diff);
      progress =
          totalSpan <= 0.05 ? 1.0 : (1.0 - (diff / totalSpan)).clamp(0.0, 1.0);
      progressSub = diff <= 0.1
          ? '已达成目标'
          : '距总目标还差 ${displayDiff.toStringAsFixed(1)} $unitStr';

      // Happy Scale 式阶段小目标：每 2 斤 / 1 kg 拆一个小台阶，降低心理压力
      if (diff > 0.1) {
        final step = isJin ? 2.0 : 1.0;
        if (displayDiff > step * 1.1) {
          final nextVal = isLosing
              ? (displayWeight / step).floor() * step == displayWeight
                  ? displayWeight - step
                  : (displayWeight / step).floor() * step
              : (displayWeight / step).ceil() * step == displayWeight
                  ? displayWeight + step
                  : (displayWeight / step).ceil() * step;
          final clampedNext = isLosing
              ? math.max(nextVal, displayTarget!)
              : math.min(nextVal, displayTarget!);
          final toNext = (displayWeight - clampedNext).abs();
          if (toNext >= 0.15) {
            nextMilestoneText =
                '下一小目标 ${clampedNext.toStringAsFixed(1)} $unitStr（还差 ${toNext.toStringAsFixed(1)} $unitStr）';
          }
        }
      }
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
                    const SizedBox(height: 4),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _editTargetWeight,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            displayTarget != null
                                ? '目标 ${displayTarget.toStringAsFixed(1)} $unitStr'
                                : '点击设置目标体重',
                            style: text.labelSmall?.copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 3),
                          Icon(
                            Icons.edit_rounded,
                            size: 12,
                            color: scheme.primary,
                          ),
                        ],
                      ),
                    ),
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
            if (nextMilestoneText != null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(Icons.flag_rounded, size: 14, color: scheme.primary),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      nextMilestoneText,
                      style: text.labelSmall?.copyWith(
                        color: palette.textStrong,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ],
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
