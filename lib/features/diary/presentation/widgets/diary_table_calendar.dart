import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/domain/entity/tracked_day_entity.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/extensions.dart';
import 'package:opennutritracker/generated/l10n.dart';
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

double _weekdayRowHeight(BuildContext context, TextStyle style) =>
    (TextPainter(
      text: TextSpan(text: '周一', style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout())
        .height +
    6;

class _DiaryTableCalendarState extends State<DiaryTableCalendar> {
  late DateTime _visibleMonth;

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

  ({int loggedDays, int onTargetDays}) _monthStats() {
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
    return (loggedDays: logged, onTargetDays: onTarget);
  }

  Widget _buildDayCell(
    BuildContext context,
    DateTime day, {
    required AppPalette palette,
    required ColorScheme scheme,
    required bool isSelected,
    required bool isToday,
    required bool isOutside,
  }) {
    final textTheme = Theme.of(context).textTheme;
    final key = day.toParsedDay();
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

    return Center(
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: bgColor,
          border: border,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              '${day.day}',
              style: textTheme.bodyMedium?.copyWith(
                color: textColor,
                fontWeight: (isSelected || isToday || hasEntry)
                    ? FontWeight.w700
                    : FontWeight.w500,
                height: 1.05,
              ),
            ),
            if (hasEntry && !isOutside) ...[
              const SizedBox(height: 2),
              Container(
                width: 4.5,
                height: 4.5,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isSelected ? scheme.onPrimary : statusColor,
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
    final weekdayStyle =
        textTheme.labelSmall?.copyWith(
              color: palette.textMuted,
              fontWeight: FontWeight.w600,
            ) ??
            const TextStyle();
    final stats = _monthStats();
    final viewingOtherDay = !isSameDay(widget.selectedDate, widget.currentDate);

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Dimens.spacing16,
        Dimens.spacing8,
        Dimens.spacing16,
        Dimens.spacing4,
      ),
      child: AppCard(
        borderRadius: 22,
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
        child: Column(
          children: [
            // 顶部月度打卡汇总 + 图例 + 回到今天
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
              child: Row(
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      '本月打卡 ${stats.loggedDays} 天 · 达标 ${stats.onTargetDays} 天',
                      style: textTheme.labelSmall?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (viewingOtherDay)
                    TextButton(
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        widget.onDateSelected(
                          widget.currentDate,
                          widget.trackedDaysMap,
                        );
                      },
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 28),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(
                        '回今天',
                        style: textTheme.labelSmall?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    )
                  else ...[
                    _LegendDot(
                      color: const Color(0xFF2FA97A),
                      label: '达标',
                      palette: palette,
                    ),
                    const SizedBox(width: 8),
                    _LegendDot(
                      color: scheme.error,
                      label: '超标',
                      palette: palette,
                    ),
                  ],
                ],
              ),
            ),
            TableCalendar(
              locale: Localizations.localeOf(context).toLanguageTag(),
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
                    color: palette.surfaceMuted,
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
                    color: palette.surfaceMuted,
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
              daysOfWeekHeight: _weekdayRowHeight(context, weekdayStyle),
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
                setState(() => _visibleMonth = focusedDay);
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
                  isSelected: false,
                  isToday: false,
                  isOutside: false,
                ),
                outsideBuilder: (ctx, day, _) => _buildDayCell(
                  ctx,
                  day,
                  palette: palette,
                  scheme: scheme,
                  isSelected: false,
                  isToday: false,
                  isOutside: true,
                ),
                todayBuilder: (ctx, day, _) => _buildDayCell(
                  ctx,
                  day,
                  palette: palette,
                  scheme: scheme,
                  isSelected: false,
                  isToday: true,
                  isOutside: false,
                ),
                selectedBuilder: (ctx, day, _) => _buildDayCell(
                  ctx,
                  day,
                  palette: palette,
                  scheme: scheme,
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
