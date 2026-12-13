import 'dart:async';

import 'package:opennutritracker/core/utils/calc/day_boundary_calc.dart';

/// Refresh even when the app stays in the foreground across a day boundary.
class LogicalDayTimer {
  Timer? _timer;
  final DateTime Function() _now;

  LogicalDayTimer({DateTime Function()? now}) : _now = now ?? DateTime.now;

  void schedule(int offsetMinutes, void Function() reload) {
    cancel();
    final now = _now();
    final day = DayBoundaryCalc.logicalDayOfMinutes(now, offsetMinutes);
    var next = DateTime(day.year, day.month, day.day + 1)
        .add(Duration(minutes: offsetMinutes));
    while (!next.isAfter(now)) {
      next = next.add(const Duration(days: 1));
    }
    // Timer truncates fractional milliseconds. Round up so a callback
    // cannot repeatedly fire just before the boundary.
    final delay = next.difference(now);
    _timer = Timer(Duration(milliseconds: (delay.inMicroseconds + 999) ~/ 1000), reload);
  }

  void cancel() => _timer?.cancel();
}
