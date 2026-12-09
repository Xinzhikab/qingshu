// IOM Dietary Reference Intakes — https://www.nationalacademies.org/our-work/summary-report-of-the-dietary-reference-intakes
//
// Age-banded reference values for adults, sourced from the Institute of
// Medicine (now the National Academies' Health and Medicine Division)
// Dietary Reference Intake tables. RDAs are used where the IOM publishes
// one; for sodium the value below is the Chronic Disease Risk Reduction
// Intake (CDRR / UL), since the IOM does not publish an RDA. The figures
// match the consolidated DRI tables linked from the URL above.
//
// Scope notes:
// * Adults only. Pregnancy and lactation reference rows are explicitly out
//   of scope for v1 — pregnant or lactating users currently fall back to
//   the female 19 to 30 row, with this comment as the trail of breadcrumbs
//   for whoever picks the work up.
// * Non-binary users are routed through `CaloriesProfileEntity`, mirroring
//   the existing dispatch convention used by `ConfigEntity` for water goals.
//   `estrogenTypical` resolves to the female row, `testosteroneTypical` to
//   the male row, and `averaged` (or null, since the field is nullable)
//   returns the midpoint of the two binary rows so iron, magnesium and
//   friends sit at a neutral starting point that doesn't pretend to know
//   more about the user's body than they've shared.
// * The map is keyed by the panel's `NutrientPanelKeys` strings so a single
//   call site at the top of the widget can fetch every value.
//
// Reading the rows: the constants below name each nutrient and its unit so
// the lookup table itself stays compact and easy to audit against the IOM
// PDF. Where a single age band is used the comment names the cohort the
// figure was drawn from.

import 'package:opennutritracker/core/domain/entity/calories_profile_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_gender_entity.dart';
import 'package:opennutritracker/features/diary/presentation/widgets/daily_nutrient_panel.dart';

/// Dietary reference standard selectable by the user.
/// - [cn2023]: 中国居民膳食营养素参考摄入量（2023版）
/// - [iom]: 美国 IOM / National Academies DRIs
enum DriStandard { cn2023, iom }

/// A single reference-intake row returned from [getReferenceFor]. The value
/// is already in the unit the panel uses for that nutrient — grams for
/// fibre / saturated fat / sugar, milligrams for sodium / calcium / iron /
/// potassium / magnesium, micrograms for vitamin D / vitamin B12.
class DriReference {
  /// Reference amount in the nutrient's display unit.
  final double amount;

  /// Display unit, matching the panel: 'g', 'mg', or 'µg'.
  final String unit;

  /// IOM table the value came from. 'RDA' for recommended daily allowance,
  /// 'AI' for adequate intake (where the IOM has not set an RDA), 'UL' for
  /// tolerable upper intake level / chronic-disease-risk-reduction intake.
  final String basis;

  const DriReference({
    required this.amount,
    required this.unit,
    required this.basis,
  });
}

enum _LifeStage {
  m19to30,
  m31to50,
  m51to70,
  m71plus,
  f19to30,
  f31to50,
  f51to70,
  f71plus,
}

/// How the user's gender + calories profile should resolve against the
/// binary DRI rows. `female` and `male` map directly to a single row;
/// `averaged` means the caller should look up both rows and return the
/// midpoint, which is how non-binary users with the default profile land.
enum _DriRoute { female, male, averaged }

_DriRoute _routeFor(UserEntity user) {
  return switch (user.gender) {
    UserGenderEntity.female => _DriRoute.female,
    UserGenderEntity.male => _DriRoute.male,
    UserGenderEntity.nonBinary => switch (user.caloriesProfile) {
        CaloriesProfileEntity.estrogenTypical => _DriRoute.female,
        CaloriesProfileEntity.testosteroneTypical => _DriRoute.male,
        // averaged is the project's documented default and null falls back
        // to the same place; see [CaloriesProfileEntity.averaged].
        CaloriesProfileEntity.averaged || null => _DriRoute.averaged,
      },
  };
}

_LifeStage _femaleStage(int age) {
  if (age <= 30) return _LifeStage.f19to30;
  if (age <= 50) return _LifeStage.f31to50;
  if (age <= 70) return _LifeStage.f51to70;
  return _LifeStage.f71plus;
}

_LifeStage _maleStage(int age) {
  if (age <= 30) return _LifeStage.m19to30;
  if (age <= 50) return _LifeStage.m31to50;
  if (age <= 70) return _LifeStage.m51to70;
  return _LifeStage.m71plus;
}

// The lookup table itself. Outer key is the panel's nutrient identifier;
// inner key is the life-stage band. Every nutrient lists every band so a
// missing entry indicates a genuine gap rather than a silent fallback.
const Map<String, Map<_LifeStage, DriReference>> _driTable = {
  NutrientPanelKeys.fiber: {
    // IOM AI for fibre: 38g (men 19 to 50), 30g (men 51+),
    // 25g (women 19 to 50), 21g (women 51+).
    _LifeStage.m19to30: DriReference(amount: 38, unit: 'g', basis: 'AI'),
    _LifeStage.m31to50: DriReference(amount: 38, unit: 'g', basis: 'AI'),
    _LifeStage.m51to70: DriReference(amount: 30, unit: 'g', basis: 'AI'),
    _LifeStage.m71plus: DriReference(amount: 30, unit: 'g', basis: 'AI'),
    _LifeStage.f19to30: DriReference(amount: 25, unit: 'g', basis: 'AI'),
    _LifeStage.f31to50: DriReference(amount: 25, unit: 'g', basis: 'AI'),
    _LifeStage.f51to70: DriReference(amount: 21, unit: 'g', basis: 'AI'),
    _LifeStage.f71plus: DriReference(amount: 21, unit: 'g', basis: 'AI'),
  },
  NutrientPanelKeys.sodium: {
    // IOM CDRR / UL: 2300 mg/day for all adults. The IOM does not publish
    // a sodium RDA — the figure below is the chronic-disease-risk
    // reduction intake from the 2019 sodium/potassium update, the same
    // number the FDA Daily Value uses. Because it is a ceiling rather than
    // a target, the panel labels this row a "limit" (see _NutrientRow).
    // https://www.nationalacademies.org/projects/HMD-FNB-17-01
    _LifeStage.m19to30: DriReference(amount: 2300, unit: 'mg', basis: 'UL'),
    _LifeStage.m31to50: DriReference(amount: 2300, unit: 'mg', basis: 'UL'),
    _LifeStage.m51to70: DriReference(amount: 2300, unit: 'mg', basis: 'UL'),
    _LifeStage.m71plus: DriReference(amount: 2300, unit: 'mg', basis: 'UL'),
    _LifeStage.f19to30: DriReference(amount: 2300, unit: 'mg', basis: 'UL'),
    _LifeStage.f31to50: DriReference(amount: 2300, unit: 'mg', basis: 'UL'),
    _LifeStage.f51to70: DriReference(amount: 2300, unit: 'mg', basis: 'UL'),
    _LifeStage.f71plus: DriReference(amount: 2300, unit: 'mg', basis: 'UL'),
  },
  NutrientPanelKeys.calcium: {
    // IOM RDA: 1000 mg adults 19 to 50 (and men 51 to 70),
    // 1200 mg women 51+ and everyone 71+. The 2011 IOM report set an EAR
    // and RDA for calcium, replacing the 1997 AI — so these adult figures
    // are RDAs, not the AI the older table listed.
    // https://www.nationalacademies.org/our-work/dietary-reference-intakes-for-calcium-and-vitamin-d
    _LifeStage.m19to30: DriReference(amount: 1000, unit: 'mg', basis: 'RDA'),
    _LifeStage.m31to50: DriReference(amount: 1000, unit: 'mg', basis: 'RDA'),
    _LifeStage.m51to70: DriReference(amount: 1000, unit: 'mg', basis: 'RDA'),
    _LifeStage.m71plus: DriReference(amount: 1200, unit: 'mg', basis: 'RDA'),
    _LifeStage.f19to30: DriReference(amount: 1000, unit: 'mg', basis: 'RDA'),
    _LifeStage.f31to50: DriReference(amount: 1000, unit: 'mg', basis: 'RDA'),
    _LifeStage.f51to70: DriReference(amount: 1200, unit: 'mg', basis: 'RDA'),
    _LifeStage.f71plus: DriReference(amount: 1200, unit: 'mg', basis: 'RDA'),
  },
  NutrientPanelKeys.iron: {
    // IOM RDA: men 8 mg, women 19 to 50 18 mg (menstruation),
    // women 51+ 8 mg (post-menopause).
    _LifeStage.m19to30: DriReference(amount: 8, unit: 'mg', basis: 'RDA'),
    _LifeStage.m31to50: DriReference(amount: 8, unit: 'mg', basis: 'RDA'),
    _LifeStage.m51to70: DriReference(amount: 8, unit: 'mg', basis: 'RDA'),
    _LifeStage.m71plus: DriReference(amount: 8, unit: 'mg', basis: 'RDA'),
    _LifeStage.f19to30: DriReference(amount: 18, unit: 'mg', basis: 'RDA'),
    _LifeStage.f31to50: DriReference(amount: 18, unit: 'mg', basis: 'RDA'),
    _LifeStage.f51to70: DriReference(amount: 8, unit: 'mg', basis: 'RDA'),
    _LifeStage.f71plus: DriReference(amount: 8, unit: 'mg', basis: 'RDA'),
  },
  NutrientPanelKeys.potassium: {
    // IOM AI (2019 update): men 3400 mg, women 2600 mg.
    // https://www.nationalacademies.org/projects/HMD-FNB-17-01
    _LifeStage.m19to30: DriReference(amount: 3400, unit: 'mg', basis: 'AI'),
    _LifeStage.m31to50: DriReference(amount: 3400, unit: 'mg', basis: 'AI'),
    _LifeStage.m51to70: DriReference(amount: 3400, unit: 'mg', basis: 'AI'),
    _LifeStage.m71plus: DriReference(amount: 3400, unit: 'mg', basis: 'AI'),
    _LifeStage.f19to30: DriReference(amount: 2600, unit: 'mg', basis: 'AI'),
    _LifeStage.f31to50: DriReference(amount: 2600, unit: 'mg', basis: 'AI'),
    _LifeStage.f51to70: DriReference(amount: 2600, unit: 'mg', basis: 'AI'),
    _LifeStage.f71plus: DriReference(amount: 2600, unit: 'mg', basis: 'AI'),
  },
  NutrientPanelKeys.vitaminD: {
    // IOM RDA: 15 µg (600 IU) adults to age 70, 20 µg (800 IU) 71+. The
    // 2011 IOM report established an EAR and RDA for vitamin D, superseding
    // the older 1997 AI values (5/5/10/15 µg by age band) — so these are
    // current RDAs, not the AI the 1997 table listed.
    // https://www.nationalacademies.org/our-work/dietary-reference-intakes-for-calcium-and-vitamin-d
    _LifeStage.m19to30: DriReference(amount: 15, unit: 'µg', basis: 'RDA'),
    _LifeStage.m31to50: DriReference(amount: 15, unit: 'µg', basis: 'RDA'),
    _LifeStage.m51to70: DriReference(amount: 15, unit: 'µg', basis: 'RDA'),
    _LifeStage.m71plus: DriReference(amount: 20, unit: 'µg', basis: 'RDA'),
    _LifeStage.f19to30: DriReference(amount: 15, unit: 'µg', basis: 'RDA'),
    _LifeStage.f31to50: DriReference(amount: 15, unit: 'µg', basis: 'RDA'),
    _LifeStage.f51to70: DriReference(amount: 15, unit: 'µg', basis: 'RDA'),
    _LifeStage.f71plus: DriReference(amount: 20, unit: 'µg', basis: 'RDA'),
  },
  NutrientPanelKeys.vitaminB12: {
    // IOM RDA: 2.4 µg for all adults.
    _LifeStage.m19to30: DriReference(amount: 2.4, unit: 'µg', basis: 'RDA'),
    _LifeStage.m31to50: DriReference(amount: 2.4, unit: 'µg', basis: 'RDA'),
    _LifeStage.m51to70: DriReference(amount: 2.4, unit: 'µg', basis: 'RDA'),
    _LifeStage.m71plus: DriReference(amount: 2.4, unit: 'µg', basis: 'RDA'),
    _LifeStage.f19to30: DriReference(amount: 2.4, unit: 'µg', basis: 'RDA'),
    _LifeStage.f31to50: DriReference(amount: 2.4, unit: 'µg', basis: 'RDA'),
    _LifeStage.f51to70: DriReference(amount: 2.4, unit: 'µg', basis: 'RDA'),
    _LifeStage.f71plus: DriReference(amount: 2.4, unit: 'µg', basis: 'RDA'),
  },
  NutrientPanelKeys.magnesium: {
    // IOM RDA: men 19 to 30 400 mg, men 31+ 420 mg,
    // women 19 to 30 310 mg, women 31+ 320 mg.
    _LifeStage.m19to30: DriReference(amount: 400, unit: 'mg', basis: 'RDA'),
    _LifeStage.m31to50: DriReference(amount: 420, unit: 'mg', basis: 'RDA'),
    _LifeStage.m51to70: DriReference(amount: 420, unit: 'mg', basis: 'RDA'),
    _LifeStage.m71plus: DriReference(amount: 420, unit: 'mg', basis: 'RDA'),
    _LifeStage.f19to30: DriReference(amount: 310, unit: 'mg', basis: 'RDA'),
    _LifeStage.f31to50: DriReference(amount: 320, unit: 'mg', basis: 'RDA'),
    _LifeStage.f51to70: DriReference(amount: 320, unit: 'mg', basis: 'RDA'),
    _LifeStage.f71plus: DriReference(amount: 320, unit: 'mg', basis: 'RDA'),
  },
  NutrientPanelKeys.zinc: {
    // IOM RDA: men 11 mg, women 8 mg for all adults 19+.
    _LifeStage.m19to30: DriReference(amount: 11, unit: 'mg', basis: 'RDA'),
    _LifeStage.m31to50: DriReference(amount: 11, unit: 'mg', basis: 'RDA'),
    _LifeStage.m51to70: DriReference(amount: 11, unit: 'mg', basis: 'RDA'),
    _LifeStage.m71plus: DriReference(amount: 11, unit: 'mg', basis: 'RDA'),
    _LifeStage.f19to30: DriReference(amount: 8, unit: 'mg', basis: 'RDA'),
    _LifeStage.f31to50: DriReference(amount: 8, unit: 'mg', basis: 'RDA'),
    _LifeStage.f51to70: DriReference(amount: 8, unit: 'mg', basis: 'RDA'),
    _LifeStage.f71plus: DriReference(amount: 8, unit: 'mg', basis: 'RDA'),
  },
  NutrientPanelKeys.vitaminC: {
    // IOM RDA: men 90 mg, women 75 mg for all adults 19+.
    _LifeStage.m19to30: DriReference(amount: 90, unit: 'mg', basis: 'RDA'),
    _LifeStage.m31to50: DriReference(amount: 90, unit: 'mg', basis: 'RDA'),
    _LifeStage.m51to70: DriReference(amount: 90, unit: 'mg', basis: 'RDA'),
    _LifeStage.m71plus: DriReference(amount: 90, unit: 'mg', basis: 'RDA'),
    _LifeStage.f19to30: DriReference(amount: 75, unit: 'mg', basis: 'RDA'),
    _LifeStage.f31to50: DriReference(amount: 75, unit: 'mg', basis: 'RDA'),
    _LifeStage.f51to70: DriReference(amount: 75, unit: 'mg', basis: 'RDA'),
    _LifeStage.f71plus: DriReference(amount: 75, unit: 'mg', basis: 'RDA'),
  },
};

// 中国居民膳食营养素参考摄入量（2023版，中国营养学会）成人参考值（RNI / AI / PI-NCD）。
const Map<String, Map<_LifeStage, DriReference>> _cn2023DriTable = {
  NutrientPanelKeys.fiber: {
    _LifeStage.m19to30: DriReference(amount: 25, unit: 'g', basis: 'AI'),
    _LifeStage.m31to50: DriReference(amount: 25, unit: 'g', basis: 'AI'),
    _LifeStage.m51to70: DriReference(amount: 25, unit: 'g', basis: 'AI'),
    _LifeStage.m71plus: DriReference(amount: 25, unit: 'g', basis: 'AI'),
    _LifeStage.f19to30: DriReference(amount: 25, unit: 'g', basis: 'AI'),
    _LifeStage.f31to50: DriReference(amount: 25, unit: 'g', basis: 'AI'),
    _LifeStage.f51to70: DriReference(amount: 25, unit: 'g', basis: 'AI'),
    _LifeStage.f71plus: DriReference(amount: 25, unit: 'g', basis: 'AI'),
  },
  NutrientPanelKeys.sodium: {
    // 中国 DRIs 2023 PI-NCD：成人预防慢病建议摄入上限 2000 mg/天（50岁及以上 1900 mg/天）
    _LifeStage.m19to30: DriReference(amount: 2000, unit: 'mg', basis: 'PI-NCD'),
    _LifeStage.m31to50: DriReference(amount: 2000, unit: 'mg', basis: 'PI-NCD'),
    _LifeStage.m51to70: DriReference(amount: 1900, unit: 'mg', basis: 'PI-NCD'),
    _LifeStage.m71plus: DriReference(amount: 1900, unit: 'mg', basis: 'PI-NCD'),
    _LifeStage.f19to30: DriReference(amount: 2000, unit: 'mg', basis: 'PI-NCD'),
    _LifeStage.f31to50: DriReference(amount: 2000, unit: 'mg', basis: 'PI-NCD'),
    _LifeStage.f51to70: DriReference(amount: 1900, unit: 'mg', basis: 'PI-NCD'),
    _LifeStage.f71plus: DriReference(amount: 1900, unit: 'mg', basis: 'PI-NCD'),
  },
  NutrientPanelKeys.calcium: {
    // 中国 DRIs 2023 RNI：18-49岁 800 mg，50岁及以上 1000 mg
    _LifeStage.m19to30: DriReference(amount: 800, unit: 'mg', basis: 'RNI'),
    _LifeStage.m31to50: DriReference(amount: 800, unit: 'mg', basis: 'RNI'),
    _LifeStage.m51to70: DriReference(amount: 1000, unit: 'mg', basis: 'RNI'),
    _LifeStage.m71plus: DriReference(amount: 1000, unit: 'mg', basis: 'RNI'),
    _LifeStage.f19to30: DriReference(amount: 800, unit: 'mg', basis: 'RNI'),
    _LifeStage.f31to50: DriReference(amount: 800, unit: 'mg', basis: 'RNI'),
    _LifeStage.f51to70: DriReference(amount: 1000, unit: 'mg', basis: 'RNI'),
    _LifeStage.f71plus: DriReference(amount: 1000, unit: 'mg', basis: 'RNI'),
  },
  NutrientPanelKeys.iron: {
    // 中国 DRIs 2023 RNI：男性 12 mg，女性 18-49岁 18 mg，女性 50岁及以上 10 mg
    _LifeStage.m19to30: DriReference(amount: 12, unit: 'mg', basis: 'RNI'),
    _LifeStage.m31to50: DriReference(amount: 12, unit: 'mg', basis: 'RNI'),
    _LifeStage.m51to70: DriReference(amount: 12, unit: 'mg', basis: 'RNI'),
    _LifeStage.m71plus: DriReference(amount: 12, unit: 'mg', basis: 'RNI'),
    _LifeStage.f19to30: DriReference(amount: 18, unit: 'mg', basis: 'RNI'),
    _LifeStage.f31to50: DriReference(amount: 18, unit: 'mg', basis: 'RNI'),
    _LifeStage.f51to70: DriReference(amount: 10, unit: 'mg', basis: 'RNI'),
    _LifeStage.f71plus: DriReference(amount: 10, unit: 'mg', basis: 'RNI'),
  },
  NutrientPanelKeys.zinc: {
    // 中国 DRIs 2023 RNI：成年男性 12.5 mg（70+ 11.5 mg），成年女性 8.5 mg
    _LifeStage.m19to30: DriReference(amount: 12.5, unit: 'mg', basis: 'RNI'),
    _LifeStage.m31to50: DriReference(amount: 12.5, unit: 'mg', basis: 'RNI'),
    _LifeStage.m51to70: DriReference(amount: 12.5, unit: 'mg', basis: 'RNI'),
    _LifeStage.m71plus: DriReference(amount: 11.5, unit: 'mg', basis: 'RNI'),
    _LifeStage.f19to30: DriReference(amount: 8.5, unit: 'mg', basis: 'RNI'),
    _LifeStage.f31to50: DriReference(amount: 8.5, unit: 'mg', basis: 'RNI'),
    _LifeStage.f51to70: DriReference(amount: 8.5, unit: 'mg', basis: 'RNI'),
    _LifeStage.f71plus: DriReference(amount: 8.5, unit: 'mg', basis: 'RNI'),
  },
  NutrientPanelKeys.potassium: {
    // 中国 DRIs 2023 AI：成年人 2000 mg/天
    _LifeStage.m19to30: DriReference(amount: 2000, unit: 'mg', basis: 'AI'),
    _LifeStage.m31to50: DriReference(amount: 2000, unit: 'mg', basis: 'AI'),
    _LifeStage.m51to70: DriReference(amount: 2000, unit: 'mg', basis: 'AI'),
    _LifeStage.m71plus: DriReference(amount: 2000, unit: 'mg', basis: 'AI'),
    _LifeStage.f19to30: DriReference(amount: 2000, unit: 'mg', basis: 'AI'),
    _LifeStage.f31to50: DriReference(amount: 2000, unit: 'mg', basis: 'AI'),
    _LifeStage.f51to70: DriReference(amount: 2000, unit: 'mg', basis: 'AI'),
    _LifeStage.f71plus: DriReference(amount: 2000, unit: 'mg', basis: 'AI'),
  },
  NutrientPanelKeys.magnesium: {
    // 中国 DRIs 2023 RNI：成年人 330 mg（70+ 320 mg）
    _LifeStage.m19to30: DriReference(amount: 330, unit: 'mg', basis: 'RNI'),
    _LifeStage.m31to50: DriReference(amount: 330, unit: 'mg', basis: 'RNI'),
    _LifeStage.m51to70: DriReference(amount: 330, unit: 'mg', basis: 'RNI'),
    _LifeStage.m71plus: DriReference(amount: 320, unit: 'mg', basis: 'RNI'),
    _LifeStage.f19to30: DriReference(amount: 330, unit: 'mg', basis: 'RNI'),
    _LifeStage.f31to50: DriReference(amount: 330, unit: 'mg', basis: 'RNI'),
    _LifeStage.f51to70: DriReference(amount: 330, unit: 'mg', basis: 'RNI'),
    _LifeStage.f71plus: DriReference(amount: 320, unit: 'mg', basis: 'RNI'),
  },
  NutrientPanelKeys.vitaminC: {
    // 中国 DRIs 2023 RNI：成年人 100 mg/天
    _LifeStage.m19to30: DriReference(amount: 100, unit: 'mg', basis: 'RNI'),
    _LifeStage.m31to50: DriReference(amount: 100, unit: 'mg', basis: 'RNI'),
    _LifeStage.m51to70: DriReference(amount: 100, unit: 'mg', basis: 'RNI'),
    _LifeStage.m71plus: DriReference(amount: 100, unit: 'mg', basis: 'RNI'),
    _LifeStage.f19to30: DriReference(amount: 100, unit: 'mg', basis: 'RNI'),
    _LifeStage.f31to50: DriReference(amount: 100, unit: 'mg', basis: 'RNI'),
    _LifeStage.f51to70: DriReference(amount: 100, unit: 'mg', basis: 'RNI'),
    _LifeStage.f71plus: DriReference(amount: 100, unit: 'mg', basis: 'RNI'),
  },
  NutrientPanelKeys.vitaminD: {
    // 中国 DRIs 2023 RNI：18-64岁 10 µg（400 IU），65岁及以上 15 µg（600 IU）
    _LifeStage.m19to30: DriReference(amount: 10, unit: 'µg', basis: 'RNI'),
    _LifeStage.m31to50: DriReference(amount: 10, unit: 'µg', basis: 'RNI'),
    _LifeStage.m51to70: DriReference(amount: 10, unit: 'µg', basis: 'RNI'),
    _LifeStage.m71plus: DriReference(amount: 15, unit: 'µg', basis: 'RNI'),
    _LifeStage.f19to30: DriReference(amount: 10, unit: 'µg', basis: 'RNI'),
    _LifeStage.f31to50: DriReference(amount: 10, unit: 'µg', basis: 'RNI'),
    _LifeStage.f51to70: DriReference(amount: 10, unit: 'µg', basis: 'RNI'),
    _LifeStage.f71plus: DriReference(amount: 15, unit: 'µg', basis: 'RNI'),
  },
  NutrientPanelKeys.vitaminB12: {
    // 中国 DRIs 2023 RNI：成年人 2.4 µg/天
    _LifeStage.m19to30: DriReference(amount: 2.4, unit: 'µg', basis: 'RNI'),
    _LifeStage.m31to50: DriReference(amount: 2.4, unit: 'µg', basis: 'RNI'),
    _LifeStage.m51to70: DriReference(amount: 2.4, unit: 'µg', basis: 'RNI'),
    _LifeStage.m71plus: DriReference(amount: 2.4, unit: 'µg', basis: 'RNI'),
    _LifeStage.f19to30: DriReference(amount: 2.4, unit: 'µg', basis: 'RNI'),
    _LifeStage.f31to50: DriReference(amount: 2.4, unit: 'µg', basis: 'RNI'),
    _LifeStage.f51to70: DriReference(amount: 2.4, unit: 'µg', basis: 'RNI'),
    _LifeStage.f71plus: DriReference(amount: 2.4, unit: 'µg', basis: 'RNI'),
  },
};

/// 成人可耐受最高摄入量（UL）安全红线：用于警示补剂叠加导致的长期过量风险。
const Map<String, double> _cn2023UlTable = {
  NutrientPanelKeys.vitaminD: 50.0, // µg (2000 IU)
  NutrientPanelKeys.calcium: 2000.0, // mg
  NutrientPanelKeys.iron: 42.0, // mg
  NutrientPanelKeys.zinc: 40.0, // mg
  NutrientPanelKeys.vitaminC: 2000.0, // mg
};

const Map<String, double> _iomUlTable = {
  NutrientPanelKeys.vitaminD: 100.0, // µg (4000 IU)
  NutrientPanelKeys.calcium: 2500.0, // mg
  NutrientPanelKeys.iron: 45.0, // mg
  NutrientPanelKeys.zinc: 40.0, // mg
  NutrientPanelKeys.vitaminC: 2000.0, // mg
};

/// 返回某项营养素的成人可耐受最高摄入量（UL），无明确 UL 时返回 null。
double? getUpperLimitFor(
  String nutrient, {
  DriStandard standard = DriStandard.cn2023,
}) {
  return switch (standard) {
    DriStandard.cn2023 => _cn2023UlTable[nutrient],
    DriStandard.iom => _iomUlTable[nutrient],
  };
}

/// Looks up the reference intake for a given nutrient and user.
///
/// Defaults to IOM ([DriStandard.iom]) for backward compatibility with existing
/// callers and unit tests; pass [DriStandard.cn2023] for China DRIs 2023.
DriReference? getReferenceFor({
  required String nutrient,
  required UserEntity user,
  DriStandard standard = DriStandard.iom,
}) {
  final table = standard == DriStandard.cn2023 ? _cn2023DriTable : _driTable;
  final rows = table[nutrient];
  if (rows == null) return null;
  final route = _routeFor(user);
  switch (route) {
    case _DriRoute.female:
      return rows[_femaleStage(user.age)];
    case _DriRoute.male:
      return rows[_maleStage(user.age)];
    case _DriRoute.averaged:
      final f = rows[_femaleStage(user.age)];
      final m = rows[_maleStage(user.age)];
      if (f == null || m == null) return f ?? m;
      return DriReference(
        amount: (f.amount + m.amount) / 2,
        unit: f.unit,
        basis: f.basis,
      );
  }
}

/// 无用户档案时的中国 DRIs 2023 成人默认参考值（兜底）。
double? getChinaAdultDefaultReference(String nutrient) {
  final rows = _cn2023DriTable[nutrient];
  if (rows == null) return null;
  return (rows[_LifeStage.m31to50] ?? rows[_LifeStage.f31to50])?.amount;
}

/// Canonical URL surfaced in the in-app "where do these come from" dialog.
/// Kept here next to the table so changes stay in one place.
const String driSourceUrl =
    'https://www.nationalacademies.org/our-work/summary-report-of-the-dietary-reference-intakes';
