import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/utils/calc/day_boundary_calc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/logical_day_timer.dart';
import 'package:opennutritracker/features/home/domain/undo_water_and_supply.dart';

void main() {
  test('04:30 boundary treats midnight as a clock reading', () {
    final previous = DateTime(2026, 10, 5);
    final next = DateTime(2026, 10, 6);
    for (final time in [
      DateTime(2026, 10, 5, 23, 59),
      next,
      DateTime(2026, 10, 6, 4, 29, 59, 999),
    ]) {
      expect(DayBoundaryCalc.logicalDayOfMinutes(time, 270), previous);
    }
    expect(
      DayBoundaryCalc.logicalDayOfMinutes(DateTime(2026, 10, 6, 4, 30), 270),
      next,
    );
    expect(DayBoundaryCalc.dayLabelOf(next, 270), next);
    expect(DayBoundaryCalc.dayLabelOf(next, 270, clockReading: true), previous);
  });

  testWidgets('rollover reschedules and cancels stale timers', (tester) async {
    final timer = LogicalDayTimer(now: () => DateTime(2026, 10, 6, 4, 29));
    var count = 0;
    timer.schedule(271, () => count++);
    timer.schedule(270, () => count++);
    await tester.pump(const Duration(seconds: 59));
    expect(count, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(count, 1);
    timer.schedule(270, () => count++);
    timer.cancel();
    await tester.pump(const Duration(minutes: 3));
    expect(count, 1);
  });

  test('inventory follows only a successful water removal', () async {
    var count = 0;
    Future<void> restore() async { count++; }
    expect(await undoWaterAndSupply(() async => false, restore), isFalse);
    await expectLater(undoWaterAndSupply(() async => throw StateError('failed'), restore), throwsStateError);
    expect(count, 0);
    expect(await undoWaterAndSupply(() async => true, restore), isTrue);
    expect(count, 1);
  });
}
