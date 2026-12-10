import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/domain/entity/tracked_day_entity.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/wallpaper_provider.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:provider/provider.dart';
import 'package:table_calendar/table_calendar.dart';

/// 现代 MD3 × iOS 风格「打卡日历」卡片：
/// - 顶部展示当月打卡汇总（已打卡天数 · 达标天数）与图例，以及非今天时的「回到今天」胶囊
/// - 圆角方格日期单元格，按达标（矿物青）/ 超标（暖珊瑚）/ 今天高亮渲染
class DiaryTableCalendar extends StatefulWidget {
  final Function(DateTime, Map<String, TrackedDayEntity>) onDateSelected;
  final Duration calendarDurationDays;
  final DateTime focusedDate;
  final DateTime currentDate;
  final DateTime selectedDate;
  final Map<String, TrackedDayEntity> trackedDaysMap;
  final Set<String> daysWithEntries;

  const DiaryTableCalendar({
    super.key,
    required this.onDateSelected,
    required this.calendarDurationDays,
    required this.focusedDate,
    required this.currentDate,
    required this.selectedDate,
    required this.trackedDaysMap,
    required this.daysWithEntries,
  });

  @override
  State<DiaryTableCalendar> createState() => _DiaryTableCalendarState();
}

/// 零 DateFormat 开销的 yyyy-MM-dd 键格式化（避免日历单帧 42 个格重复构造 DateFormat）。
String _formatDayKey(DateTime day) {
  final y = day.year;
  final m = day.month;
  final d = day.day;
  final yy = y < 1000 ? y.toString().padLeft(4, '0') : '$y';
  final mm = m < 10 ? '0$m' : '$m';
  final dd = d < 10 ? '0$d' : '$d';
  return '$yy-$mm-$dd';
}

double _measureWeekdayRowHeight(
  TextStyle style,
  TextDirection textDirection,
  TextScaler textScaler,
) =>
    (TextPainter(
      text: TextSpan(text: '周一', style: style),
      textDirection: textDirection,
      textScaler: textScaler,
    )..layout())
        .height +
    6;

class _DiaryTableCalendarState extends State<DiaryTableCalendar> {
  late DateTime _visibleMonth;

  // 缓存周标题行高与当月统计，避免每次重绘做 TextPainter.layout 或全量遍历 daysWithEntries
  double? _cachedWeekdayHeight;
  Object? _cachedWeekdayKey;

  ({int loggedDays, int onTargetDays})? _cachedMonthStats;
  int? _cachedStatsYear;
  int? _cachedStatsMonth;
  Set<String>? _cachedStatsDays;
  Map<String, TrackedDayEntity>? _cachedStatsMap;

  @override
  void initState() {
    super.initState();
    _visibleMonth = widget.focusedDate;
  }

  @override
  void didUpdateWidget(covariant DiaryTableCalendar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!isSameDay(oldWidget.focusedDate, widget.focusedDate)) {
      _visibleMonth = widget.focusedDate;
    }
  }

  double _resolveWeekdayRowHeight(BuildContext context, TextStyle style) {
    final dir = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final key = Object.hash(
      style.fontSize,
      style.height,
      style.fontWeight,
      style.fontFamily,
      dir,
      scaler,
    );
    if (_cachedWeekdayHeight != null && _cachedWeekdayKey == key) {
      return _cachedWeekdayHeight!;
    }
    final h = _measureWeekdayRowHeight(style, dir, scaler);
    _cachedWeekdayKey = key;
    _cachedWeekdayHeight = h;
    return h;
  }

  ({int loggedDays, int onTargetDays}) _monthStats() {
    if (_cachedMonthStats != null &&
        _cachedStatsYear == _visibleMonth.year &&
        _cachedStatsMonth == _visibleMonth.month &&
        identical(_cachedStatsDays, widget.daysWithEntries) &&
        identical(_cachedStatsMap, widget.trackedDaysMap)) {
      return _cachedMonthStats!;
    }
    int logged = 0;
    int onTarget = 0;
    final prefix =
        '${_visibleMonth.year}-${_visibleMonth.month.toString().padLeft(2, '0')}-';
    for (final key in widget.daysWithEntries) {
      if (!key.startsWith(prefix)) continue;
      logged++;
      final day = widget.trackedDaysMap[key];
      if (day != null && day.caloriesTracked <= day.calorieGoal * 1.05) {
        onTarget++;
      }
    }
    final result = (loggedDays: logged, onTargetDays: onTarget);
    _cachedMonthStats = result;
    _cachedStatsYear = _visibleMonth.year;
    _cachedStatsMonth = _visibleMonth.month;
    _cachedStatsDays = widget.daysWithEntries;
    _cachedStatsMap = widget.trackedDaysMap;
    return result;
  }

  Widget _buildDayCell(
    BuildContext context,
    DateTime day, {
    required AppPalette palette,
    required ColorScheme scheme,
    required TextTheme textTheme,
    required bool isSelected,
    required bool isToday,
    required bool isOutside,
  }) {
    final key = _formatDayKey(day);
    final trackedDay = widget.trackedDaysMap[key];
    final hasEntry = trackedDay != null && widget.daysWithEntries.contains(key);
    final isOver =
        hasEntry && trackedDay.caloriesTracked > trackedDay.calorieGoal * 1.05;
    final statusColor = isOver ? scheme.error : const Color(0xFF2FA97A);

    Color? bgColor;
    Border? border;
    Color textColor;

    if (isSelected) {
      bgColor = scheme.primary;
      textColor = scheme.onPrimary;
    } else if (isToday) {
      bgColor = scheme.primary.withValues(alpha: 0.14);
      border = Border.all(color: scheme.primary, width: 1.5);
      textColor = scheme.primary;
    } else if (hasEntry && !isOutside) {
      bgColor = statusColor.withValues(alpha: 0.14);
      textColor = palette.textStrong;
    } else {
      textColor = isOutside
          ? palette.textMuted.withValues(alpha: 0.45)
          : palette.textStrong;
    }

    final fillRatio = (hasEntry && trackedDay.calorieGoal > 0)
        ? (trackedDay.caloriesTracked / trackedDay.calorieGoal).clamp(0.18, 1.0)
        : 0.0;

    return Center(
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: bgColor,
          border: border,
          borderRadius: BorderRadius.circular(13),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              '${day.day}',
              style: textTheme.bodyMedium?.copyWith(
                color: textColor,
                fontFeatures: const [FontFeature.tabularFigures()],
                fontWeight: (isSelected || isToday || hasEntry)
                    ? FontWeight.w700
                    : FontWeight.w500,
                height: 1.05,
              ),
            ),
            if (hasEntry && !isOutside) ...[
              const SizedBox(height: 3),
              Container(
                width: 16,
                height: 3,
                alignment: Alignment.centerLeft,
                decoration: BoxDecoration(
                  color: isSelected
                      ? scheme.onPrimary.withValues(alpha: 0.28)
                      : statusColor.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: FractionallySizedBox(
                  widthFactor: fillRatio,
                  child: Container(
                    decoration: BoxDecoration(
                      color: isSelected ? scheme.onPrimary : statusColor,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
              ),
            ],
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
    final textTheme = Theme.of(context).textTheme;
    final wallpaper = context.watch<WallpaperProvider?>();
    final hasWallpaper = wallpaper != null && wallpaper.hasWallpaper;
    final mutedFill = hasWallpaper
        ? (isDark ? Colors.white : scheme.onSurface)
            .withValues(alpha: isDark ? 0.08 : 0.06)
        : scheme.surfaceContainer;
    final weekdayStyle =
        textTheme.labelSmall?.copyWith(
              color: palette.textMuted,
              fontWeight: FontWeight.w600,
            ) ??
            const TextStyle();
    final stats = _monthStats();
    final passRate = stats.loggedDays > 0
        ? ((stats.onTargetDays / stats.loggedDays) * 100).round()
        : 0;
    final viewingOtherDay = !isSameDay(widget.selectedDate, widget.currentDate);

    return RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          Dimens.spacing16,
          Dimens.spacing8,
          Dimens.spacing16,
          Dimens.spacing4,
        ),
        child: AppCard(
        borderRadius: 24,
        padding: const EdgeInsets.fromLTRB(12, 14, 12, 10),
        child: Column(
          children: [
            // 顶部三栏月度打卡数据条
            Container(
              margin: const EdgeInsets.fromLTRB(2, 0, 2, 10),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: mutedFill,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _MonthStatTile(
                      label: '本月打卡',
                      value: '${stats.loggedDays} 天',
                      color: palette.textStrong,
                      palette: palette,
                    ),
                  ),
                  Container(
                    width: 1,
                    height: 24,
                    color: scheme.outline.withValues(alpha: 0.5),
                  ),
                  Expanded(
                    child: _MonthStatTile(
                      label: '热量达标',
                      value: '${stats.onTargetDays} 天',
                      color: const Color(0xFF2FA97A),
                      palette: palette,
                    ),
                  ),
                  Container(
                    width: 1,
                    height: 24,
                    color: scheme.outline.withValues(alpha: 0.5),
                  ),
                  Expanded(
                    child: _MonthStatTile(
                      label: '达标率',
                      value: stats.loggedDays > 0 ? '$passRate%' : '--',
                      color: scheme.primary,
                      palette: palette,
                    ),
                  ),
                ],
              ),
            ),
            // 图例 + 回今天胶囊
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
              child: Row(
                children: [
                  _LegendDot(
                    color: const Color(0xFF2FA97A),
                    label: '达标',
                    palette: palette,
                  ),
                  const SizedBox(width: 10),
                  _LegendDot(
                    color: scheme.error,
                    label: '超标',
                    palette: palette,
                  ),
                  const Spacer(),
                  if (viewingOtherDay)
                    GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        widget.onDateSelected(
                          widget.currentDate,
                          widget.trackedDaysMap,
                        );
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          '回到今天',
                          style: textTheme.labelSmall?.copyWith(
                            color: scheme.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            TableCalendar(
              locale: Localizations.localeOf(context).toLanguageTag(),
              availableGestures: AvailableGestures.horizontalSwipe,
              rowHeight: 44,
              headerStyle: HeaderStyle(
                titleCentered: true,
                formatButtonVisible: false,
                titleTextStyle: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: palette.textStrong,
                    ) ??
                    const TextStyle(),
                leftChevronIcon: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: mutedFill,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.chevron_left_rounded,
                    color: palette.textStrong,
                    size: 20,
                    semanticLabel: S.of(context).calendarPreviousMonthLabel,
                  ),
                ),
                rightChevronIcon: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: mutedFill,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.chevron_right_rounded,
                    color: palette.textStrong,
                    size: 20,
                    semanticLabel: S.of(context).calendarNextMonthLabel,
                  ),
                ),
                headerPadding: const EdgeInsets.symmetric(vertical: 4),
              ),
              daysOfWeekStyle: DaysOfWeekStyle(
                weekdayStyle: weekdayStyle,
                weekendStyle: weekdayStyle,
              ),
              daysOfWeekHeight: _resolveWeekdayRowHeight(context, weekdayStyle),
              pageAnimationDuration: const Duration(milliseconds: 220),
              pageAnimationCurve: Curves.easeOutCubic,
              focusedDay: _visibleMonth,
              currentDay: widget.currentDate,
              firstDay:
                  widget.currentDate.subtract(widget.calendarDurationDays),
              lastDay: widget.currentDate.add(widget.calendarDurationDays),
              startingDayOfWeek: StartingDayOfWeek.monday,
              onPageChanged: (focusedDay) {
                setState(() => _visibleMonth = focusedDay);
              },
              onDaySelected: (selectedDay, focusedDay) {
                HapticFeedback.selectionClick();
                if (_visibleMonth.year != focusedDay.year ||
                    _visibleMonth.month != focusedDay.month) {
                  setState(() => _visibleMonth = focusedDay);
                }
                widget.onDateSelected(selectedDay, widget.trackedDaysMap);
              },
              selectedDayPredicate: (day) =>
                  isSameDay(widget.selectedDate, day),
              calendarBuilders: CalendarBuilders(
                defaultBuilder: (ctx, day, _) => _buildDayCell(
                  ctx,
                  day,
                  palette: palette,
                  scheme: scheme,
                  textTheme: textTheme,
                  isSelected: false,
                  isToday: false,
                  isOutside: false,
                ),
                outsideBuilder: (ctx, day, _) => _buildDayCell(
                  ctx,
                  day,
                  palette: palette,
                  scheme: scheme,
                  textTheme: textTheme,
                  isSelected: false,
                  isToday: false,
                  isOutside: true,
                ),
                todayBuilder: (ctx, day, _) => _buildDayCell(
                  ctx,
                  day,
                  palette: palette,
                  scheme: scheme,
                  textTheme: textTheme,
                  isSelected: false,
                  isToday: true,
                  isOutside: false,
                ),
                selectedBuilder: (ctx, day, _) => _buildDayCell(
                  ctx,
                  day,
                  palette: palette,
                  scheme: scheme,
                  textTheme: textTheme,
                  isSelected: true,
                  isToday: isSameDay(day, widget.currentDate),
                  isOutside: false,
                ),
                markerBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
          ],
        ),
      ),
    ),
    );
  }
}

class _MonthStatTile extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final AppPalette palette;

  const _MonthStatTile({
    required this.label,
    required this.value,
    required this.color,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: text.titleSmall?.copyWith(
            color: color,
            fontWeight: FontWeight.w800,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 1),
        Text(
          label,
          style: text.labelSmall?.copyWith(
            color: palette.textMuted,
            fontSize: 10.5,
          ),
        ),
      ],
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;
  final AppPalette palette;

  const _LegendDot({
    required this.color,
    required this.label,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: text.labelSmall?.copyWith(
            color: palette.textMuted,
            fontSize: 10.5,
          ),
        ),
      ],
    );
  }
}
