/// One nullable contribution per intake, already scaled to the eaten portion.
class NutrientCoverage {
  final double? amount;
  final int covered;
  final int total;

  const NutrientCoverage._(this.amount, this.covered, this.total);

  double? get coverage => total == 0 ? null : covered / total;
  bool get isLowerBound => covered > 0 && covered < total;

  factory NutrientCoverage.fromContributions(Iterable<double?> values) {
    var count = 0;
    var known = 0;
    var sum = 0.0;
    for (final value in values) {
      count++;
      if (value == null || !value.isFinite || value < 0) continue;
      known++;
      sum += value;
    }
    return NutrientCoverage._(known == 0 ? null : sum, known, count);
  }
}
