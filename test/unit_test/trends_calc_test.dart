import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/utils/calc/unit_calc.dart';
import 'package:opennutritracker/features/trends/presentation/trends_calc.dart';

DateTime _d(int y, int m, int day) => DateTime(y, m, day);

void main() {
  test('entry keys keep a zero meal and discard a goal-only day and residue', () {
    final keys = {'2024-02-29'};
    final rows = [
      (date: DateTime(2024, 2, 28), intake: 0.0, goal: 1900.0),
      (date: DateTime(2024, 2, 29, 21), intake: 0.0, goal: 2000.0),
      (date: DateTime(2024, 3, 1), intake: 0.001, goal: 3000.0),
    ];
    final stats = BudgetStats(
      rows.where((row) => hasLoggedMeal(row.date, keys))
          .map((row) => (intake: row.intake, goal: row.goal)),
    );
    expect(stats.eligible, 1);
    expect(stats.meanIntake, 0);
    expect(stats.meanDifference, -2000);
    expect(stats.rate, 1);
  });

  test('missing days are excluded, genuine zero and unbudgeted meals count', () {
    final stats = BudgetStats([
      (intake: 0.0, goal: 1800.0),
      (intake: 2101.0, goal: 2000.0),
      (intake: 600.0, goal: 0.0),
    ]);
    expect(stats.meanIntake, 900 + 1 / 3);
    expect(stats.meanDifference, -849.5);
    expect(stats.eligible, 2);
    expect(stats.rate, 0.5);
    expect(BudgetStats([]).meanIntake, isNull);
    final noGoal = BudgetStats([(intake: 500.0, goal: 0.0)]);
    expect(noGoal.rate, isNull);
    expect(noGoal.meanDifference, isNull);
    expect(withinBudget(0, 0), isFalse);
  });

  test('budget tolerance is inclusive in kcal and kJ before rounding', () {
    for (final sign in [-1.0, 1.0]) {
      for (final kcal in [100.0, 100.01]) {
        final kj = UnitCalc.kcalToKj(sign * kcal);
        expect(balancedKcal(sign * kcal), kcal == 100);
        expect(balancedKcal(UnitCalc.kjToKcal(kj)), kcal == 100);
      }
    }
    expect(withinBudget(2100, 2000), isTrue);
    expect(withinBudget(2100.01, 2000), isFalse);
  });

  test('unknown protein is excluded while measured zero is included', () {
    expect(knownMean([null, 0, 80]), 40);
    expect(knownMean([null]), isNull);
    expect(knownMean([0]), 0);
  });

  test('calendar windows cross year, month and leap day inclusively', () {
    for (final end in [_d(2025, 1, 1), _d(2024, 3, 1), _d(2025, 5, 1)]) {
      final previous = shiftDay(end, -1);
      expect(streakStats({previous}, previous, end).current, 1);
      expect(streakStats({previous, end}, previous, end).longest, 2);
    }
    expect(shiftDay(_d(2024, 3, 1), -1), _d(2024, 2, 29));
  });

  test('weight window excludes old and future data, keeps a single point', () {
    final end = _d(2024, 3, 1);
    final points = [
      (date: shiftDay(end, -7), kg: 72.0),
      (date: shiftDay(end, 1), kg: 70.0),
    ];
    final scope = points.where((p) => inTrendWindow(p.date, end, 7));
    expect(scope, isEmpty);
    expect(weightProjection(scope.toList(), 60), isNull);
    points.add((date: shiftDay(end, -6), kg: 71.0));
    expect(scope.single.kg, 71);
    expect(weightProjection(scope.toList(), 60), isNull);
  });

  group('streakStats', () {
    final start = _d(2026, 5, 1);
    final today = _d(2026, 5, 10);

    test('all days on track → current and longest equal the window', () {
      final onTrack = {for (var i = 0; i <= 9; i++) _d(2026, 5, 1 + i)};
      final s = streakStats(onTrack, start, today);
      expect(s.current, 10);
      expect(s.longest, 10);
    });

    test('unfinished today preserves streak ending yesterday; longest is best span', () {
      // on track 1-3, off 4, on 5-9, today (10th) not finished yet
      final onTrack = {
        _d(2026, 5, 1), _d(2026, 5, 2), _d(2026, 5, 3),
        _d(2026, 5, 5), _d(2026, 5, 6), _d(2026, 5, 7),
        _d(2026, 5, 8), _d(2026, 5, 9),
      };
      final s = streakStats(onTrack, start, today);
      expect(s.longest, 5); // 5..9
      expect(s.current, 5); // preserves 5..9 while today (10th) is in progress
    });

    test('missing both yesterday and today resets current to 0', () {
      final onTrack = {_d(2026, 5, 5), _d(2026, 5, 6), _d(2026, 5, 7), _d(2026, 5, 8)};
      final s = streakStats(onTrack, start, today);
      expect(s.longest, 4);
      expect(s.current, 0);
    });

    test('current counts the run ending today', () {
      final onTrack = {_d(2026, 5, 8), _d(2026, 5, 9), _d(2026, 5, 10)};
      final s = streakStats(onTrack, start, today);
      expect(s.current, 3);
      expect(s.longest, 3);
    });

    test('empty set → zeros', () {
      final s = streakStats(<DateTime>{}, start, today);
      expect(s.current, 0);
      expect(s.longest, 0);
    });
  });

  group('weightProjection', () {
    test('fewer than two points → null', () {
      expect(weightProjection([(date: _d(2026, 5, 1), kg: 80)], 75), isNull);
      expect(weightProjection(const [], 75), isNull);
    });

    test('steady loss → negative weekly rate and a week estimate', () {
      // 80kg on day 0, 79kg on day 7 → -1 kg/week.
      final points = [
        (date: _d(2026, 5, 1), kg: 80.0),
        (date: _d(2026, 5, 8), kg: 79.0),
      ];
      final p = weightProjection(points, 77)!;
      expect(p.ratePerWeek, closeTo(-1.0, 1e-6));
      // current 79, need -2kg at -1/wk ⇒ 14 days ⇒ 2 weeks.
      expect(p.weeksToTarget, 2);
    });

    test('flat trend → zero rate, no projection', () {
      final points = [
        (date: _d(2026, 5, 1), kg: 80.0),
        (date: _d(2026, 5, 8), kg: 80.0),
      ];
      final p = weightProjection(points, 75)!;
      expect(p.ratePerWeek, closeTo(0, 1e-6));
      expect(p.weeksToTarget, isNull);
    });

    test('moving away from target → rate given but no projection', () {
      // gaining while target is below current.
      final points = [
        (date: _d(2026, 5, 1), kg: 80.0),
        (date: _d(2026, 5, 8), kg: 81.0),
      ];
      final p = weightProjection(points, 75)!;
      expect(p.ratePerWeek, closeTo(1.0, 1e-6));
      expect(p.weeksToTarget, isNull);
    });
  });
}
