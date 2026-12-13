import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/features/food_library/data/nutrient_coverage.dart';

void main() {
  test('distinguishes absent records, missing data and explicit zero', () {
    expect(NutrientCoverage.fromContributions([]).coverage, isNull);
    final missing = NutrientCoverage.fromContributions([null, null]);
    expect(missing.amount, isNull);
    expect(missing.coverage, 0);
    expect(missing.isLowerBound, isFalse);
    final zero = NutrientCoverage.fromContributions([0]);
    expect(zero.amount, 0);
    expect(zero.coverage, 1);
    final partial = NutrientCoverage.fromContributions([null, 0, 5, 2]);
    expect(partial.amount, 7);
    expect(partial.coverage, 0.75);
    expect(partial.isLowerBound, isTrue);
  });
}
