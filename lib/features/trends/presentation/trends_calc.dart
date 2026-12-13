import 'package:opennutritracker/core/utils/calc/calendar_day_calc.dart';
import 'package:opennutritracker/core/utils/calc/day_boundary_calc.dart';

/// Tracked-day dates are already day labels. Never apply the offset twice.
bool hasLoggedMeal(DateTime day, Set<String> keys) =>
    keys.contains(DayBoundaryCalc.dayKeyOf(day, 0));

DateTime shiftDay(DateTime d, int offset) =>
    DateTime(d.year, d.month, d.day + offset);

bool inTrendWindow(DateTime date, DateTime today, int days) {
  final age = CalendarDayCalc.daysBetween(date, today);
  return age >= 0 && age < days;
}

double? knownMean(Iterable<double?> values) {
  var sum = 0.0;
  var count = 0;
  for (final value in values) {
    if (value == null || !value.isFinite) continue;
    sum += value;
    count++;
  }
  return count == 0 ? null : sum / count;
}

const budgetToleranceKcal = 100.0;

bool withinBudget(double intake, double goal) =>
    goal.isFinite && goal > 0 && intake <= goal + budgetToleranceKcal;

bool balancedKcal(double difference) =>
    difference.abs() <= budgetToleranceKcal;

/// Missing days have no row. A recorded zero still contributes to the mean.
class BudgetStats {
  final double? meanIntake;
  final double? meanGoal;
  final double? meanDifference;
  final int eligible;
  final int onBudget;

  double? get rate => eligible == 0 ? null : onBudget / eligible;

  BudgetStats._(this.meanIntake, this.meanGoal, this.meanDifference,
      this.eligible, this.onBudget);

  factory BudgetStats(Iterable<({double intake, double goal})> logged) {
    final paired = logged.where((d) => d.goal.isFinite && d.goal > 0).toList();
    return BudgetStats._(
      knownMean(logged.map((d) => d.intake)),
      knownMean(paired.map((d) => d.goal)),
      knownMean(paired.map((d) => d.intake - d.goal)),
      paired.length,
      paired.where((d) => withinBudget(d.intake, d.goal)).length,
    );
  }
}

/// Current and longest run of on-track days within [windowStart]..[today]
/// (both date-only, inclusive). A day not present in [onTrackDays] — whether
/// off-track or simply untracked — breaks the run. [current] counts the run
/// ending at [today] when today is already on track, or falls back to ending
/// at yesterday so an unfinished day never prematurely resets the streak to 0.
({int current, int longest}) streakStats(
  Set<DateTime> onTrackDays,
  DateTime windowStart,
  DateTime today,
) {
  final total = CalendarDayCalc.daysBetween(windowStart, today);
  if (total < 0) return (current: 0, longest: 0);

  var longest = 0;
  var run = 0;
  for (var i = 0; i <= total; i++) {
    final day = DateTime(windowStart.year, windowStart.month, windowStart.day + i);
    if (onTrackDays.contains(day)) {
      run++;
      if (run > longest) longest = run;
    } else {
      run = 0;
    }
  }

  final startOffset = onTrackDays.contains(today) ? 0 : 1;
  var current = 0;
  for (var i = startOffset; i <= total; i++) {
    final day = DateTime(today.year, today.month, today.day - i);
    if (onTrackDays.contains(day)) {
      current++;
    } else {
      break;
    }
  }

  return (current: current, longest: longest);
}

/// Linear trend through weight [points] (sorted ascending by date), returning
/// the weekly rate of change and, when a [targetKg] is set and the trend moves
/// toward it, a whole-week estimate of when it'll be reached.
///
/// Returns null when there's too little data (fewer than two points) to draw a
/// line. [weeksToTarget] is null when there's no target, the weight is flat, or
/// the trend is moving away from the target (so we don't promise a date the
/// user isn't heading for).
({double ratePerWeek, int? weeksToTarget})? weightProjection(
  List<({DateTime date, double kg})> points,
  double? targetKg,
) {
  if (points.length < 2) return null;

  final first = points.first.date;
  final xs = [
    for (final p in points) CalendarDayCalc.daysBetween(first, p.date).toDouble(),
  ];
  final ys = [for (final p in points) p.kg];
  final n = points.length;
  final meanX = xs.reduce((a, b) => a + b) / n;
  final meanY = ys.reduce((a, b) => a + b) / n;

  var numerator = 0.0;
  var denominator = 0.0;
  for (var i = 0; i < n; i++) {
    numerator += (xs[i] - meanX) * (ys[i] - meanY);
    denominator += (xs[i] - meanX) * (xs[i] - meanX);
  }
  final slopePerDay = denominator == 0 ? 0.0 : numerator / denominator;
  final ratePerWeek = slopePerDay * 7;

  int? weeksToTarget;
  if (targetKg != null && slopePerDay.abs() > 1e-6) {
    final current = ys.last;
    final daysToTarget = (targetKg - current) / slopePerDay;
    // Only project when heading toward the target and within a sane horizon.
    if (daysToTarget > 0 && daysToTarget < 3650) {
      weeksToTarget = (daysToTarget / 7).ceil();
    }
  }

  return (ratePerWeek: ratePerWeek, weeksToTarget: weeksToTarget);
}
