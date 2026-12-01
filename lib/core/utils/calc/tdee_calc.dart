import 'package:opennutritracker/core/domain/entity/calories_profile_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_gender_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_pal_entity.dart';
import 'package:opennutritracker/core/utils/calc/pal_calc.dart';

class TDEECalc {
  /// 金标准 Mifflin-St Jeor 基础代谢（BMR）公式：
  /// - 男：10×体重(kg) + 6.25×身高(cm) - 5×年龄 + 5
  /// - 女：10×体重(kg) + 6.25×身高(cm) - 5×年龄 - 161
  static double getBmrMifflinStJeor(UserEntity userEntity) {
    final base = 10.0 * userEntity.weightKG +
        6.25 * userEntity.heightCM -
        5.0 * userEntity.age;
    switch (userEntity.gender) {
      case UserGenderEntity.male:
        return (base + 5.0).clamp(800.0, 3500.0);
      case UserGenderEntity.female:
        return (base - 161.0).clamp(800.0, 3500.0);
      case UserGenderEntity.nonBinary:
        switch (userEntity.caloriesProfile ?? CaloriesProfileEntity.averaged) {
          case CaloriesProfileEntity.testosteroneTypical:
            return (base + 5.0).clamp(800.0, 3500.0);
          case CaloriesProfileEntity.estrogenTypical:
            return (base - 161.0).clamp(800.0, 3500.0);
          case CaloriesProfileEntity.averaged:
            return (base - 78.0).clamp(800.0, 3500.0);
        }
    }
  }

  /// 基于 Mifflin-St Jeor 的标准活动系数（与吃有数 / 薄荷健康 / 国际通用 TDEE 一致）：
  /// 久坐 1.2 · 轻度 1.375 · 中度 1.55 · 活跃 1.725
  static double getMifflinPalMultiplier(UserPALEntity pal) {
    return switch (pal) {
      UserPALEntity.sedentary => 1.20,
      UserPALEntity.lowActive => 1.375,
      UserPALEntity.active => 1.55,
      UserPALEntity.veryActive => 1.725,
    };
  }

  /// 金标准 TDEE = Mifflin-St Jeor BMR × PAL 活动系数（避免 IOM 2005 偏高约 400 千卡的问题）。
  static double getTDEEKcalMifflinStJeor(UserEntity userEntity) {
    return getBmrMifflinStJeor(userEntity) *
        getMifflinPalMultiplier(userEntity.pal);
  }
  /// Returns the total daily energy expenditure (TDEE) of given userEntity
  /// based on 2005 IOM equation
  ///
  /// Institute of Medicine. 2005. Dietary Reference Intakes for Energy,
  /// Carbohydrate, Fiber, Fat, Fatty Acids, Cholesterol, Protein,
  /// and Amino Acids. (p.204)
  /// Washington, DC: The National Academies Press.
  /// https://doi.org/10.17226/10490.
  /// https://nap.nationalacademies.org/catalog/10490/dietary-reference-intakes-for-energy-carbohydrate-fiber-fat-fatty-acids-cholesterol-protein-and-amino-acids
  ///
  /// For non-binary users without an explicit hormone profile, the result is
  /// the mean of the male / female reference outputs. This is a comfort and
  /// privacy choice rather than a statistical claim. The IOM 2005 equations
  /// are sex-stratified and there isn't a published non-binary baseline; any
  /// single default we picked would be making a claim the source data doesn't
  /// support. Averaging produces a neutral midpoint bounded by the two
  /// reference outputs, and lets a non-binary user use the app without having
  /// to disclose whether their profile is estrogen- or testosterone-dominant.
  ///
  /// Users who want a closer estimate can opt into the estrogenTypical or
  /// testosteroneTypical reference via the calorie-profile setting; either
  /// choice routes through the existing male / female formula. The kcal offset
  /// slider in Settings is available for further fine-tuning regardless of
  /// which profile is selected.
  static double getTDEEKcalIOM2005(UserEntity userEntity) {
    final palValue = PalCalc.getPALValueFromActivityCategory(userEntity);
    switch (userEntity.gender) {
      case UserGenderEntity.male:
        return iom2005MaleReferenceKcal(userEntity, palValue);
      case UserGenderEntity.female:
        return iom2005FemaleReferenceKcal(userEntity, palValue);
      case UserGenderEntity.nonBinary:
        switch (userEntity.caloriesProfile ?? CaloriesProfileEntity.averaged) {
          case CaloriesProfileEntity.averaged:
            return (iom2005MaleReferenceKcal(userEntity, palValue) +
                    iom2005FemaleReferenceKcal(userEntity, palValue)) /
                2;
          case CaloriesProfileEntity.estrogenTypical:
            return iom2005FemaleReferenceKcal(userEntity, palValue);
          case CaloriesProfileEntity.testosteroneTypical:
            return iom2005MaleReferenceKcal(userEntity, palValue);
        }
    }
  }

  /// Single-side male reference result for a given PAL value. Public so the
  /// calorie-goal transparency breakdown can show each reference side of an
  /// averaged non-binary TDEE without duplicating the coefficients.
  ///
  /// p. 204, verbatim:
  ///   TEE = 864 - (9.72 x age [y]) + PA x (14.2 x weight [kg]
  ///         + 503 x height [m])
  ///
  /// PA multiplies the weight *and* the height term. Dropping the brackets
  /// costs a non-sedentary user 109-489 kcal/day (#987); the brackets are the
  /// whole content of this expression, so keep them. See
  /// `docs/tdee-iom-2005-verification.md`.
  static double iom2005MaleReferenceKcal(
      UserEntity userEntity, double palValue) {
    final paValue = PalCalc.getPAValueForFormula(
      palValue: palValue,
      isMaleFormula: true,
    );
    return 864 -
        9.72 * userEntity.age +
        paValue *
            (14.2 * userEntity.weightKG + 503 * (userEntity.heightCM / 100));
  }

  /// Single-side female reference result for a given PAL value. See
  /// [iom2005MaleReferenceKcal] for why this is public, and for the bracket
  /// placement that #987 turned on.
  ///
  /// p. 204, verbatim:
  ///   TEE = 387 - (7.31 x age [y]) + PA x (10.9 x weight [kg]
  ///         + 660.7 x height [m])
  static double iom2005FemaleReferenceKcal(
      UserEntity userEntity, double palValue) {
    final paValue = PalCalc.getPAValueForFormula(
      palValue: palValue,
      isMaleFormula: false,
    );
    return 387 -
        7.31 * userEntity.age +
        paValue *
            (10.9 * userEntity.weightKG + 660.7 * (userEntity.heightCM / 100));
  }
}
