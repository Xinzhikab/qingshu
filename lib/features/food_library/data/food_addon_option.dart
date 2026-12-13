import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_nutriments_entity.dart';

/// 食物可挂载的「口味 / 调料包」变体（单包/1 份净营养值，零 `@HiveType` 迁移）。
@immutable
class FoodAddonOption {
  final String id;
  final String name;

  /// 单包克重/毫升数；为 `0` 时表示克重未知或不额外计入总显示克重。
  final double grams;

  /// 单包（1 份）净营养值。
  final double kcal;
  final double protein;
  final double carbs;
  final double fat;
  final double? sodiumMg;
  final double? fiber;
  final double? sugars;
  final double? saturatedFat;

  const FoodAddonOption({
    required this.id,
    required this.name,
    this.grams = 0.0,
    required this.kcal,
    required this.protein,
    required this.carbs,
    required this.fat,
    this.sodiumMg,
    this.fiber,
    this.sugars,
    this.saturatedFat,
  });

  /// 根据「每 100g/ml 营养表 + 单包克重」自动折算单包净营养值。
  factory FoodAddonOption.fromPer100({
    required String id,
    required String name,
    required double grams,
    required double kcal100,
    required double protein100,
    required double carbs100,
    required double fat100,
    double? sodiumMg100,
    double? fiber100,
    double? sugars100,
    double? saturatedFat100,
  }) {
    final safeGrams = _nonNegative(grams);
    final ratio = safeGrams / 100.0;
    return FoodAddonOption(
      id: id.trim(),
      name: name.trim(),
      grams: safeGrams,
      kcal: _round2(_nonNegative(kcal100) * ratio),
      protein: _round2(_nonNegative(protein100) * ratio),
      carbs: _round2(_nonNegative(carbs100) * ratio),
      fat: _round2(_nonNegative(fat100) * ratio),
      sodiumMg: sodiumMg100 != null
          ? _round2(_nonNegative(sodiumMg100) * ratio)
          : null,
      fiber: fiber100 != null ? _round2(_nonNegative(fiber100) * ratio) : null,
      sugars:
          sugars100 != null ? _round2(_nonNegative(sugars100) * ratio) : null,
      saturatedFat: saturatedFat100 != null
          ? _round2(_nonNegative(saturatedFat100) * ratio)
          : null,
    );
  }

  /// 按整包总表自动扣除基底食物在 [baseGrams] 下的营养值（负值自动 clamp 到 `0`），
  /// 适配国内仅印「整包总营养表」的泡面/拌面/速食包装。
  factory FoodAddonOption.fromWholePackDiff({
    required FoodLibraryItem baseItem,
    required double baseGrams,
    required String name,
    String? id,
    required double wholePackGrams,
    required double wholeKcal,
    required double wholeProtein,
    required double wholeCarbs,
    required double wholeFat,
    double? wholeSodiumMg,
    double? wholeFiber,
    double? wholeSugars,
    double? wholeSaturatedFat,
  }) {
    final safeBaseG = _nonNegative(baseGrams);
    final baseRatio = safeBaseG / 100.0;
    final diffGrams = _round2(math.max(0.0, _nonNegative(wholePackGrams) - safeBaseG));

    double diffReq(double wholeVal, double basePer100) =>
        _round2(math.max(0.0, _nonNegative(wholeVal) - basePer100 * baseRatio));

    double? diffOpt(double? wholeVal, double? basePer100) {
      if (wholeVal == null) return null;
      return _round2(
        math.max(0.0, _nonNegative(wholeVal) - (basePer100 ?? 0.0) * baseRatio),
      );
    }

    final resolvedId = (id != null && id.trim().isNotEmpty)
        ? id.trim()
        : 'ad_${DateTime.now().microsecondsSinceEpoch}';

    return FoodAddonOption(
      id: resolvedId,
      name: name.trim(),
      grams: diffGrams,
      kcal: diffReq(wholeKcal, baseItem.kcal100),
      protein: diffReq(wholeProtein, baseItem.protein100),
      carbs: diffReq(wholeCarbs, baseItem.carbs100),
      fat: diffReq(wholeFat, baseItem.fat100),
      sodiumMg: diffOpt(wholeSodiumMg, baseItem.sodiumMg100),
      fiber: diffOpt(wholeFiber, baseItem.fiber100),
      sugars: diffOpt(wholeSugars, baseItem.sugars100),
      saturatedFat: diffOpt(wholeSaturatedFat, baseItem.saturatedFat100),
    );
  }

  FoodAddonOption copyWith({
    String? id,
    String? name,
    double? grams,
    double? kcal,
    double? protein,
    double? carbs,
    double? fat,
    double? sodiumMg,
    bool clearSodium = false,
    double? fiber,
    bool clearFiber = false,
    double? sugars,
    bool clearSugars = false,
    double? saturatedFat,
    bool clearSaturatedFat = false,
  }) {
    return FoodAddonOption(
      id: id ?? this.id,
      name: name ?? this.name,
      grams: grams ?? this.grams,
      kcal: kcal ?? this.kcal,
      protein: protein ?? this.protein,
      carbs: carbs ?? this.carbs,
      fat: fat ?? this.fat,
      sodiumMg: clearSodium ? null : (sodiumMg ?? this.sodiumMg),
      fiber: clearFiber ? null : (fiber ?? this.fiber),
      sugars: clearSugars ? null : (sugars ?? this.sugars),
      saturatedFat:
          clearSaturatedFat ? null : (saturatedFat ?? this.saturatedFat),
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'n': name,
        if (grams > 0) 'g': grams,
        'k': kcal,
        'p': protein,
        'ch': carbs,
        'f': fat,
        if (sodiumMg != null) 'na': sodiumMg,
        if (fiber != null) 'fb': fiber,
        if (sugars != null) 'su': sugars,
        if (saturatedFat != null) 'sf': saturatedFat,
      };

  factory FoodAddonOption.fromMap(Map<String, dynamic> map) {
    final rawName = (map['n'] ?? map['name'] ?? '').toString().trim();
    final rawId = (map['id'] ?? '').toString().trim();
    return FoodAddonOption(
      id: rawId.isNotEmpty
          ? rawId
          : 'ad_${rawName.hashCode.abs().toRadixString(36)}',
      name: rawName,
      grams: _nonNegative((map['g'] as num?)?.toDouble() ?? 0.0),
      kcal: _nonNegative((map['k'] as num?)?.toDouble() ?? 0.0),
      protein: _nonNegative((map['p'] as num?)?.toDouble() ?? 0.0),
      carbs: _nonNegative((map['ch'] as num?)?.toDouble() ?? 0.0),
      fat: _nonNegative((map['f'] as num?)?.toDouble() ?? 0.0),
      sodiumMg: _optNonNegative((map['na'] as num?)?.toDouble()),
      fiber: _optNonNegative((map['fb'] as num?)?.toDouble()),
      sugars: _optNonNegative((map['su'] as num?)?.toDouble()),
      saturatedFat: _optNonNegative((map['sf'] as num?)?.toDouble()),
    );
  }

  static double _nonNegative(double v) =>
      (!v.isFinite || v < 0) ? 0.0 : v;

  static double? _optNonNegative(double? v) =>
      (v == null || !v.isFinite || v < 0) ? null : v;

  static double _round2(double v) => (v * 100.0).roundToDouble() / 100.0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FoodAddonOption &&
          id == other.id &&
          name == other.name &&
          grams == other.grams &&
          kcal == other.kcal &&
          protein == other.protein &&
          carbs == other.carbs &&
          fat == other.fat &&
          sodiumMg == other.sodiumMg &&
          fiber == other.fiber &&
          sugars == other.sugars &&
          saturatedFat == other.saturatedFat;

  @override
  int get hashCode => Object.hash(
        id,
        name,
        grams,
        kcal,
        protein,
        carbs,
        fat,
        sodiumMg,
        fiber,
        sugars,
        saturatedFat,
      );

  @override
  String toString() =>
      'FoodAddonOption(id: $id, name: $name, grams: $grams, kcal: $kcal)';
}

String _fmtMultiplier(double mult) {
  if ((mult - mult.roundToDouble()).abs() < 0.005) {
    return mult.round().toString();
  }
  return mult.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
}

String _fmtAmountShort(double v) {
  if ((v - v.roundToDouble()).abs() < 0.005) return v.round().toString();
  return v.toStringAsFixed(1).replaceFirst(RegExp(r'\.?0+$'), '');
}

/// 将基底食物与可选「口味 / 调料包」合成为记餐用 [MealEntity] 与总克重 `amount`：
/// - 始终保留 `code: item.id`，确保首页 `IntakeCard` 的 `FoodVisualLookup` 同步匹配封面图与分类图标
/// - 将 `(基底 + 调料包 × addonMultiplier)` 精确反算回每 100g/ml，保证 `IntakeEntity` 计算出的总热量、宏量与钠与弹窗预览完全一致（误差 < 0.1）
({MealEntity meal, double amount}) composeMealWithAddon({
  required FoodLibraryItem item,
  required double baseGrams,
  FoodAddonOption? addon,
  double addonMultiplier = 1.0,
}) {
  final safeBaseGrams =
      (baseGrams.isFinite && baseGrams > 0) ? baseGrams : 0.0;
  final baseMeal = item.toMealEntity();

  if (addon == null || !addonMultiplier.isFinite || addonMultiplier <= 0) {
    final fallbackAmount = safeBaseGrams > 0 ? safeBaseGrams : 100.0;
    return (meal: baseMeal, amount: fallbackAmount);
  }

  final addonAddedGrams =
      (addon.grams.isFinite && addon.grams > 0) ? addon.grams * addonMultiplier : 0.0;
  final rawTotalGrams = safeBaseGrams + addonAddedGrams;
  final totalGrams = rawTotalGrams > 0 ? rawTotalGrams : 1.0;

  final multSuffix = (addonMultiplier - 1.0).abs() < 0.005
      ? ''
      : '×${_fmtMultiplier(addonMultiplier)}';
  final composedName = '${item.name} · ${addon.name}$multSuffix';

  final baseNut = baseMeal.nutriments;
  final baseRatio = safeBaseGrams / 100.0;
  double toPer100(double total) => total * 100.0 / totalGrams;

  double? combineOpt(double? basePer100, double? addonPerPack) {
    if (basePer100 == null && addonPerPack == null) return null;
    final total = (basePer100 ?? 0.0) * baseRatio +
        (addonPerPack ?? 0.0) * addonMultiplier;
    return toPer100(total);
  }

  double? rescaleBaseOnly(double? basePer100) {
    if (basePer100 == null) return null;
    return toPer100(basePer100 * baseRatio);
  }

  final totalKcal = (baseNut.energyKcal100 ?? item.kcal100) * baseRatio +
      addon.kcal * addonMultiplier;
  final totalProtein = (baseNut.proteins100 ?? item.protein100) * baseRatio +
      addon.protein * addonMultiplier;
  final totalCarbs = (baseNut.carbohydrates100 ?? item.carbs100) * baseRatio +
      addon.carbs * addonMultiplier;
  final totalFat =
      (baseNut.fat100 ?? item.fat100) * baseRatio + addon.fat * addonMultiplier;

  final composedNutriments = MealNutrimentsEntity(
    energyKcal100: toPer100(totalKcal),
    proteins100: toPer100(totalProtein),
    carbohydrates100: toPer100(totalCarbs),
    fat100: toPer100(totalFat),
    sugars100: combineOpt(baseNut.sugars100, addon.sugars),
    saturatedFat100: combineOpt(baseNut.saturatedFat100, addon.saturatedFat),
    fiber100: combineOpt(baseNut.fiber100, addon.fiber),
    sodium100: combineOpt(baseNut.sodium100, addon.sodiumMg),
    potassium100: rescaleBaseOnly(baseNut.potassium100),
    magnesium100: rescaleBaseOnly(baseNut.magnesium100),
    calcium100: rescaleBaseOnly(baseNut.calcium100),
    iron100: rescaleBaseOnly(baseNut.iron100),
    zinc100: rescaleBaseOnly(baseNut.zinc100),
    vitaminC100: rescaleBaseOnly(baseNut.vitaminC100),
    vitaminD100: rescaleBaseOnly(baseNut.vitaminD100),
    vitaminB12100: rescaleBaseOnly(baseNut.vitaminB12100),
  );

  final composedMeal = MealEntity(
    code: item.id,
    name: composedName,
    brands: baseMeal.brands,
    url: baseMeal.url,
    thumbnailImageUrl: baseMeal.thumbnailImageUrl,
    mainImageUrl: baseMeal.mainImageUrl,
    mealQuantity: '100',
    mealUnit: item.baseUnit,
    servingQuantity: totalGrams,
    servingUnit: item.baseUnit,
    servingSize: '${_fmtAmountShort(totalGrams)}${item.baseUnit}',
    nutriments: composedNutriments,
    source: baseMeal.source,
  );

  return (meal: composedMeal, amount: totalGrams);
}
