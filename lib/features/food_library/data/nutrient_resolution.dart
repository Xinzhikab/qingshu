import 'package:opennutritracker/core/domain/entity/user_entity.dart';
import 'package:opennutritracker/core/utils/calc/dri_reference.dart';

/// All amounts use the nutrient's display unit. Unknown references stay null.
double? resolveFoodReference(
  String key, {
  UserEntity? user,
  DriStandard standard = DriStandard.cn2023,
  double? overrideAmount,
  double? fallback,
}) {
  if (overrideAmount != null) return overrideAmount;
  if (user != null) {
    final row = getReferenceFor(nutrient: key, user: user, standard: standard);
    if (row != null) return row.amount;
  }
  if (standard == DriStandard.cn2023) {
    return getChinaAdultDefaultReference(key) ?? fallback;
  }
  return fallback;
}
