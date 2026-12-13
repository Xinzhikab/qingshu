import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/domain/entity/body_weight_unit_entity.dart';
import 'package:opennutritracker/core/domain/entity/weight_log_entity.dart';
import 'package:opennutritracker/core/utils/calc/calendar_day_calc.dart';
import 'package:opennutritracker/core/utils/calc/unit_calc.dart';
import 'package:opennutritracker/core/utils/calc/weight_moving_average.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// 选中某一天时回调给外部卡片顶部标题栏的数据结构（Apple Health 风格原位展示，无遮挡、无跳动）。
class WeightChartSelection {
  final DateTime date;
  final double? rawValue;
  final double? trendValue;
  final String unitSuffix;

  const WeightChartSelection({
    required this.date,
    required this.rawValue,
    required this.trendValue,
    required this.unitSuffix,
  });
}

/// Smoothed weight trend line shared by the weight-history screen and the
/// Trends view, so both render the same chart — dated axis, a dashed
/// target-weight reference, dots on each reading, and a curved line.
///
/// [windowDays] sets how far back the chart looks; entries older than that
/// are dropped. The y-range is computed from the recorded weights so a
/// far-away target weight never squashes the trend.
class WeightTrendChart extends StatefulWidget {
  final List<WeightLogEntity> entries;
  final BodyWeightUnit bodyWeightUnit;
  final double? targetWeightKg;
  final int windowDays;
  final double chartHeight;

  /// Trailing-window length for the moving-average overlay. Null hides the
  /// overlay entirely; the default of 7 days is a common weight-tracking
  /// smoothing that hides day-to-day water swings without lagging the real
  /// trend too far (#1119).
  final int? movingAverageWindowDays;

  /// 当外部卡片自己承接顶部 Apple Health 风格数值展示时传入该回调；
  /// 传入后图表内部不再额外绘制条幅，避免视觉割裂和布局跳动。
  final ValueChanged<WeightChartSelection?>? onSelectionChanged;

  /// 外部点击重置按钮时递增，用于同步清空图表内的高亮竖线与圆点。
  final int clearSignal;

  /// The clock "today" is read from. The window's DST behaviour depends on
  /// which dates it spans, so a test that reads the real clock only proves
  /// something for a few weeks a year; tests pin this and restore it.
  /// Production never assigns it.
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  /// Height of the date labels under the plot; the y-axis gets the rest.
  static const double _bottomTitlesReservedSize = 28;

  /// Least vertical room one weight label needs: a `labelSmall` line
  /// (11.5 px) plus a gap, so neighbouring labels never touch.
  static const double _minYLabelSpacing = 24;

  const WeightTrendChart({
    super.key,
    required this.entries,
    required this.bodyWeightUnit,
    required this.targetWeightKg,
    this.windowDays = 30,
    this.chartHeight = 220,
    this.movingAverageWindowDays = 7,
    this.onSelectionChanged,
    this.clearSignal = 0,
  });

  @override
  State<WeightTrendChart> createState() => _WeightTrendChartState();
}

class _WeightTrendChartState extends State<WeightTrendChart> {
  int? _selectedX;

  @override
  void didUpdateWidget(covariant WeightTrendChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.windowDays != widget.windowDays ||
        oldWidget.clearSignal != widget.clearSignal) {
      if (_selectedX != null) {
        _selectedX = null;
        if (oldWidget.windowDays != widget.windowDays) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            widget.onSelectionChanged?.call(null);
          });
        }
      }
    }
  }

  /// Converts a stored kg value to the chart's y-axis unit.
  double _toChartY(double kg) {
    switch (widget.bodyWeightUnit) {
      case BodyWeightUnit.kg:
        return kg;
      case BodyWeightUnit.jin:
        return UnitCalc.kgToJin(kg);
      case BodyWeightUnit.lb:
        return UnitCalc.kgToLbs(kg);
      case BodyWeightUnit.st:
        // Decimal stones: total lbs / 14. One decimal is enough for the axis.
        return kg * 2.20462 / 14;
    }
  }

  String get _unitSuffix => switch (widget.bodyWeightUnit) {
        BodyWeightUnit.jin => ' 斤',
        BodyWeightUnit.lb => ' lb',
        BodyWeightUnit.st => ' st',
        BodyWeightUnit.kg => ' kg',
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lineColor = theme.colorScheme.primary;

    final now = WeightTrendChart.clock();
    final today = DateTime(now.year, now.month, now.day);
    final windowStart = DateTime(
      today.year,
      today.month,
      today.day - (widget.windowDays - 1),
    );
    int dayIndex(DateTime date) =>
        CalendarDayCalc.daysBetween(windowStart, date);
    DateTime dayAt(int x) => DateUtils.addDaysToDate(windowStart, x);

    final inWindow =
        widget.entries
            .where(
              (e) => !e.date.isBefore(windowStart) && e.date.isBefore(dayAt(widget.windowDays)),
            )
            .toList()
          ..sort((a, b) => a.date.compareTo(b.date));

    if (inWindow.isEmpty) {
      return Padding(
        key: const Key('weightHistoryChartEmptyState'),
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
        child: SizedBox(
          height: widget.chartHeight,
          child: Center(
            child: Text(
              S.of(context).weightHistoryChartEmptyState,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      );
    }

    final spots = <FlSpot>[
      for (final entry in inWindow)
        FlSpot(dayIndex(entry.date).toDouble(), _toChartY(entry.weightKg)),
    ];
    final rawByX = <int, double>{
      for (final s in spots) s.x.round(): s.y,
    };

    final maSpots = <FlSpot>[
      if (widget.movingAverageWindowDays != null)
        for (final point
            in WeightMovingAverage(windowDays: widget.movingAverageWindowDays!)
                .compute(widget.entries)
                .where((p) =>
                    !p.date.isBefore(windowStart) &&
                    p.date.isBefore(dayAt(widget.windowDays))))
          FlSpot(dayIndex(point.date).toDouble(), _toChartY(point.weightKg)),
    ];
    final maByX = <int, double>{
      for (final s in maSpots) s.x.round(): s.y,
    };

    // 校验选中点是否仍在当前窗口内
    final activeX = (_selectedX != null &&
            (rawByX.containsKey(_selectedX) || maByX.containsKey(_selectedX)))
        ? _selectedX
        : null;

    final rangeSpots = [...spots, ...maSpots];
    final minY = rangeSpots.map((s) => s.y).reduce((a, b) => a < b ? a : b);
    final maxY = rangeSpots.map((s) => s.y).reduce((a, b) => a > b ? a : b);
    final yPadding = ((maxY - minY) * 0.22).clamp(0.4, 3.5);

    // 当实际称重数据尚未铺满整个时间窗口时，自动收缩左侧空白区域，
    // 让记录点均匀舒展铺满整张图、点间距更大更好点
    final firstDataX = spots.first.x;
    final lastDataX = spots.last.x;
    final dataSpan = (lastDataX - firstDataX).clamp(1.0, double.infinity);
    final xPad = (dataSpan * 0.08).clamp(0.25, 1.5);
    final chartMinX = firstDataX - xPad;
    final chartMaxX = lastDataX + xPad;
    final visibleSpan = (lastDataX - firstDataX + 1).round().clamp(2, widget.windowDays);

    final targetY = widget.targetWeightKg == null
        ? null
        : _toChartY(widget.targetWeightKg!);
    final showTargetLine =
        targetY != null &&
        targetY >= (minY - yPadding) &&
        targetY <= (maxY + yPadding);

    final labelInterval = visibleSpan <= 7
        ? 1.0
        : (visibleSpan / 4).ceilToDouble().clamp(1.0, double.infinity);

    final narrowRange = (maxY - minY) < 3;
    final yAxisDecimals =
        widget.bodyWeightUnit == BodyWeightUnit.st || narrowRange ? 1 : 0;
    final baseYInterval = yAxisDecimals == 1 ? 0.5 : 1.0;
    final yRange = (maxY + yPadding) - (minY - yPadding);
    final maxYLabels =
        (widget.chartHeight - WeightTrendChart._bottomTitlesReservedSize) /
            WeightTrendChart._minYLabelSpacing;
    final yAxisInterval = [1, 2, 5, 10, 20, 50]
        .map((step) => baseYInterval * step)
        .firstWhere(
          (interval) => yRange / interval <= maxYLabels,
          orElse: () => baseYInterval * 100,
        );

    return Column(
      key: const Key('weightHistoryChart'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 若独立使用（未传入外部标题回调），在顶部用极简浅色文字行展示，不绘制突兀黑条幅
        if (widget.onSelectionChanged == null && activeX != null)
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 6),
            child: Row(
              children: [
                Text(
                  '${dayAt(activeX).month}月${dayAt(activeX).day}日',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 8),
                if (rawByX[activeX] case final rawVal?)
                  Text(
                    '${rawVal.toStringAsFixed(1)}$_unitSuffix',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: theme.colorScheme.onSurface,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                if (maByX[activeX] case final maVal?) ...[
                  const SizedBox(width: 8),
                  Text(
                    '趋势 ${maVal.toStringAsFixed(1)}$_unitSuffix',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: lineColor,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 12, 6),
          child: SizedBox(
            height: widget.chartHeight,
            child: LineChart(
              LineChartData(
                minX: chartMinX,
                maxX: chartMaxX,
                minY: minY - yPadding,
                maxY: maxY + yPadding,
                gridData: FlGridData(
                  show: true,
                  drawVerticalLine: false,
                  horizontalInterval: yAxisInterval,
                  getDrawingHorizontalLine: (_) => FlLine(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.08),
                    strokeWidth: 1,
                  ),
                ),
                borderData: FlBorderData(show: false),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  rightTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 44,
                      interval: yAxisInterval,
                      minIncluded: false,
                      maxIncluded: false,
                      getTitlesWidget: (value, meta) => Text(
                        value.toStringAsFixed(yAxisDecimals),
                        style: theme.textTheme.labelSmall,
                      ),
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: WeightTrendChart._bottomTitlesReservedSize,
                      interval: labelInterval,
                      minIncluded: false,
                      maxIncluded: false,
                      getTitlesWidget: (value, meta) {
                        if ((value - value.roundToDouble()).abs() > 0.05) {
                          return const SizedBox.shrink();
                        }
                        final day = dayAt(value.round());
                        return Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            '${day.month}/${day.day}',
                            style: theme.textTheme.labelSmall,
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
                    // 再次轻点同一天可取消选中；滑动时平滑切换
                    if (isTapUp && nextX == _selectedX) {
                      HapticFeedback.selectionClick();
                      setState(() => _selectedX = null);
                      widget.onSelectionChanged?.call(null);
                      return;
                    }
                    if (nextX != _selectedX) {
                      HapticFeedback.selectionClick();
                      setState(() => _selectedX = nextX);
                      widget.onSelectionChanged?.call(
                        WeightChartSelection(
                          date: dayAt(nextX),
                          rawValue: rawByX[nextX],
                          trendValue: maByX[nextX],
                          unitSuffix: _unitSuffix,
                        ),
                      );
                    }
                  },
                ),
                extraLinesData: ExtraLinesData(
                  horizontalLines: [
                    if (showTargetLine)
                      HorizontalLine(
                        y: targetY,
                        color: theme.colorScheme.outline,
                        strokeWidth: 1.2,
                        dashArray: const [6, 4],
                      ),
                  ],
                  verticalLines: [
                    if (activeX != null)
                      VerticalLine(
                        x: activeX.toDouble(),
                        color: lineColor.withValues(alpha: 0.45),
                        strokeWidth: 1.4,
                        dashArray: const [4, 4],
                      ),
                  ],
                ),
                lineBarsData: [
                  // 实测体重：弱化折线噪音、保留清晰圆点，选中点自动放大高亮
                  LineChartBarData(
                    spots: spots,
                    isCurved: false,
                    color: lineColor.withValues(
                        alpha: maSpots.length >= 2 ? 0.34 : 0.85),
                    barWidth: maSpots.length >= 2 ? 1.5 : 2.5,
                    dotData: FlDotData(
                      show: true,
                      getDotPainter: (spot, percent, bar, index) {
                        final isSelected =
                            activeX != null && spot.x.round() == activeX;
                        return FlDotCirclePainter(
                          radius: isSelected
                              ? 5.5
                              : (maSpots.length >= 2 ? 3.2 : 3.5),
                          color: isSelected ? lineColor : Colors.white,
                          strokeWidth: isSelected ? 2.5 : 2,
                          strokeColor: isSelected ? Colors.white : lineColor,
                        );
                      },
                    ),
                  ),
                  // 7 日平滑趋势线（MacroFactor / Happy Scale 风格主线）：突出真实方向
                  if (maSpots.length >= 2)
                    LineChartBarData(
                      spots: maSpots,
                      isCurved: true,
                      preventCurveOverShooting: true,
                      color: lineColor,
                      barWidth: 3.0,
                      dotData: FlDotData(
                        show: activeX != null,
                        checkToShowDot: (spot, _) =>
                            activeX != null && spot.x.round() == activeX,
                        getDotPainter: (spot, percent, bar, index) =>
                            FlDotCirclePainter(
                          radius: 4.5,
                          color: const Color(0xFF10B981),
                          strokeWidth: 2,
                          strokeColor: Colors.white,
                        ),
                      ),
                      belowBarData: BarAreaData(
                        show: true,
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            lineColor.withValues(alpha: 0.16),
                            lineColor.withValues(alpha: 0.0),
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
    );
  }
}
