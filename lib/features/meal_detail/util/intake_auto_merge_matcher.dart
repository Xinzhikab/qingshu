import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_nutriments_entity.dart';

/// Pure matcher deciding whether an incoming intake can be merged in place into
/// an existing intake of the same logical day and meal slot.
class IntakeAutoMergeMatcher {
  static const double energyTolerance = 0.5;
  static const double macroTolerance = 0.2;
  static const double sodiumTolerance = 1.0;
  static const double _epsilon = 1e-9;

  /// Returns `true` only when [existing] and [incoming] represent the exact
  /// same food, meal slot, unit, and nutritional density.
  static bool canMerge(IntakeEntity existing, IntakeEntity incoming) {
    if (existing.type != incoming.type) return false;
    if (_norm(existing.unit) != _norm(incoming.unit)) return false;
    if (!_sameFoodIdentity(existing.meal, incoming.meal)) return false;
    if (!_sameNutriments(existing.meal.nutriments, incoming.meal.nutriments)) {
      return false;
    }
    return true;
  }

  static bool _sameFoodIdentity(MealEntity existing, MealEntity incoming) {
    final existingName = _norm(existing.name);
    final incomingName = _norm(incoming.name);
    final existingCode = (existing.code ?? '').trim();
    final incomingCode = (incoming.code ?? '').trim();

    if (existingCode.isNotEmpty && incomingCode.isNotEmpty) {
      // Both code and normalised name must match so foods sharing a base code
      // across different flavour variants (e.g. seasoning packets) never merge.
      return existingCode == incomingCode && existingName == incomingName;
    }

    if (existingName.isEmpty || incomingName.isEmpty) return false;
    if (existingName != incomingName) return false;
    if (existing.source != incoming.source) return false;

    final existingBrands = _norm(existing.brands);
    final incomingBrands = _norm(incoming.brands);
    if (existingBrands.isNotEmpty &&
        incomingBrands.isNotEmpty &&
        existingBrands != incomingBrands) {
      return false;
    }

    return true;
  }

  static bool _sameNutriments(MealNutrimentsEntity a, MealNutrimentsEntity b) =>
      _withinTolerance(a.energyKcal100, b.energyKcal100, energyTolerance) &&
      _withinTolerance(a.proteins100, b.proteins100, macroTolerance) &&
      _withinTolerance(
        a.carbohydrates100,
        b.carbohydrates100,
        macroTolerance,
      ) &&
      _withinTolerance(a.fat100, b.fat100, macroTolerance) &&
      _withinTolerance(a.sodium100, b.sodium100, sodiumTolerance);

  static bool _withinTolerance(double? a, double? b, double tolerance) {
    if (a == null && b == null) return true;
    if (a == null || b == null) return false;
    if (!a.isFinite || !b.isFinite) return false;
    return (a - b).abs() <= tolerance + _epsilon;
  }

  static String _norm(String? value) => (value ?? '').trim().toLowerCase();
}
