import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/domain/entity/config_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/entity/app_theme_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_gender_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_pal_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_weight_goal_entity.dart';
import 'package:opennutritracker/core/utils/calc/dri_reference.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_nutriments_entity.dart';
import 'package:opennutritracker/features/diary/presentation/widgets/daily_nutrient_panel.dart';

/// Convenience builder for a `MealEntity` carrying a specific micronutrient
/// profile. All fields default to zero so each test only has to spell out
/// the nutrients it cares about.
MealEntity _meal({
  double? fiber,
  double? sodium,
  double? saturatedFat,
  double? sugars,
  double? calcium,
  double? iron,
  double? potassium,
  double? vitaminD,
  double? vitaminB12,
  double? magnesium,
}) {
  return MealEntity(
    code: 'test',
    name: 'test meal',
    url: null,
    mealQuantity: null,
    mealUnit: 'g',
    servingQuantity: null,
    servingUnit: 'g',
    servingSize: null,
    source: MealSourceEntity.custom,
    nutriments: MealNutrimentsEntity(
      energyKcal100: 100,
      carbohydrates100: 0,
      fat100: 0,
      proteins100: 0,
      sugars100: sugars,
      saturatedFat100: saturatedFat,
      fiber100: fiber,
      sodium100: sodium,
      potassium100: potassium,
      magnesium100: magnesium,
      calcium100: calcium,
      iron100: iron,
      vitaminD100: vitaminD,
      vitaminB12100: vitaminB12,
    ),
  );
}

IntakeEntity _intake({
  required double amountGrams,
  required MealEntity meal,
  DateTime? at,
}) {
  return IntakeEntity(
    id: 'i-${meal.code}-${amountGrams.toString()}',
    unit: 'g',
    amount: amountGrams,
    type: IntakeTypeEntity.breakfast,
    meal: meal,
    dateTime: at ?? DateTime(2026, 1, 1),
  );
}

void main() {
  group('NutrientPanelTotals.fromIntakes — day view', () {
    test('aggregates three sample intakes for every surfaced nutrient', () {
      // Three foods, each carrying a slice of the nutrients we surface. The
      // expected totals are amount × (value100 / 100) summed across foods.
      final intakes = <IntakeEntity>[
        _intake(
          amountGrams: 200,
          meal: _meal(
            fiber: 5,
            sodium: 400,
            saturatedFat: 1.0,
            sugars: 6,
            calcium: 120,
            iron: 1.5,
            potassium: 350,
            vitaminD: 2.5,
            vitaminB12: 0.8,
            magnesium: 40,
          ),
        ),
        _intake(
          amountGrams: 150,
          meal: _meal(
            fiber: 8,
            sodium: 200,
            saturatedFat: 4.0,
            sugars: 10,
            calcium: 80,
            iron: 2.0,
            potassium: 600,
            vitaminD: 5.0,
            vitaminB12: 1.2,
            magnesium: 60,
          ),
        ),
        _intake(
          amountGrams: 100,
          meal: _meal(
            fiber: 2,
            sodium: 50,
            saturatedFat: 0.5,
            sugars: 1,
            calcium: 200,
            iron: 0.5,
            potassium: 100,
            vitaminD: 1.0,
            vitaminB12: 0.4,
            magnesium: 20,
          ),
        ),
      ];

      final totals = NutrientPanelTotals.fromIntakes(intakes);

      // fiber: 200×5/100 + 150×8/100 + 100×2/100 = 10 + 12 + 2 = 24
      expect(totals.fiberG, closeTo(24.0, 1e-9));
      // sodium: 200×400/100 + 150×200/100 + 100×50/100 = 800 + 300 + 50 = 1150
      expect(totals.sodiumMg, closeTo(1150.0, 1e-9));
      // saturated fat: 200×1.0/100 + 150×4.0/100 + 100×0.5/100 = 2 + 6 + 0.5 = 8.5
      expect(totals.saturatedFatG, closeTo(8.5, 1e-9));
      // sugars: 200×6/100 + 150×10/100 + 100×1/100 = 12 + 15 + 1 = 28
      expect(totals.sugarG, closeTo(28.0, 1e-9));
      // calcium: 200×120/100 + 150×80/100 + 100×200/100 = 240 + 120 + 200 = 560
      expect(totals.calciumMg, closeTo(560.0, 1e-9));
      // iron: 200×1.5/100 + 150×2.0/100 + 100×0.5/100 = 3 + 3 + 0.5 = 6.5
      expect(totals.ironMg, closeTo(6.5, 1e-9));
      // potassium: 200×350/100 + 150×600/100 + 100×100/100 = 700 + 900 + 100 = 1700
      expect(totals.potassiumMg, closeTo(1700.0, 1e-9));
      // vitamin D: 200×2.5/100 + 150×5.0/100 + 100×1.0/100 = 5 + 7.5 + 1 = 13.5
      expect(totals.vitaminDMcg, closeTo(13.5, 1e-9));
      // vitamin B12: 200×0.8/100 + 150×1.2/100 + 100×0.4/100 = 1.6 + 1.8 + 0.4 = 3.8
      expect(totals.vitaminB12Mcg, closeTo(3.8, 1e-9));
      // magnesium: 200×40/100 + 150×60/100 + 100×20/100 = 80 + 90 + 20 = 190
      expect(totals.magnesiumMg, closeTo(190.0, 1e-9));
    });

    test('treats null nutrient values as zero', () {
      final intakes = [
        _intake(amountGrams: 100, meal: _meal(fiber: 4)),
        _intake(amountGrams: 100, meal: _meal()),
      ];

      final totals = NutrientPanelTotals.fromIntakes(intakes);

      expect(totals.fiberG, closeTo(4.0, 1e-9));
      expect(totals.sodiumMg, 0.0);
      expect(totals.vitaminDMcg, 0.0);
    });

    test('does not multiply naturally low-sodium foods (< 5 mg/100g) by 1000', () {
      // 橘柑子［宽皮桂］ 57g，标准钠 0.8 mg/100g → 应为 0.456 mg，绝不能算成 456 mg
      final tangerine = _intake(
        amountGrams: 57,
        meal: _meal(sodium: 0.8),
      );
      final totals = NutrientPanelTotals.fromIntakes(
        [tangerine],
        fallbackByCode: {
          'test': _meal(sodium: 0.8).nutriments,
        },
      );
      expect(totals.sodiumMg, closeTo(0.456, 1e-6));
    });

    test('repairs legacy gram-stored sodium when fallback matches 1000x ratio', () {
      // 旧版曾把 1100 mg/100g 误存成 1.1；对照当前食物库 1100 mg/100g 应恢复为 1100 mg/100g
      final legacySalty = _intake(
        amountGrams: 100,
        meal: _meal(sodium: 1.1),
      );
      final totals = NutrientPanelTotals.fromIntakes(
        [legacySalty],
        fallbackByCode: {
          'test': _meal(sodium: 1100.0).nutriments,
        },
      );
      expect(totals.sodiumMg, closeTo(1100.0, 1e-6));
    });
  });

  group('NutrientPanelTotals.fromIntakes — week view', () {
    test('divides every total by 7 to land on a daily average', () {
      // Three days' worth of sample intakes, lumped into a single list (the
      // panel does the same — it pre-fetches the 7-day window and hands the
      // flattened list to the totals helper).
      final intakes = <IntakeEntity>[
        // Day 1
        _intake(
          amountGrams: 200,
          meal: _meal(fiber: 7, iron: 2.0, magnesium: 50, vitaminD: 4.0),
          at: DateTime(2026, 1, 1),
        ),
        // Day 2
        _intake(
          amountGrams: 100,
          meal: _meal(fiber: 5, iron: 3.0, magnesium: 80, vitaminD: 7.0),
          at: DateTime(2026, 1, 2),
        ),
        // Day 3
        _intake(
          amountGrams: 50,
          meal: _meal(fiber: 8, iron: 4.0, magnesium: 60, vitaminD: 10.0),
          at: DateTime(2026, 1, 3),
        ),
      ];

      final totals = NutrientPanelTotals.fromIntakes(intakes, weekly: true);

      // fiber sum: 200×7/100 + 100×5/100 + 50×8/100 = 14 + 5 + 4 = 23
      // weekly average: 23 / 7 ≈ 3.2857
      expect(totals.fiberG, closeTo(23.0 / 7.0, 1e-9));
      // iron sum: 200×2.0/100 + 100×3.0/100 + 50×4.0/100 = 4 + 3 + 2 = 9
      expect(totals.ironMg, closeTo(9.0 / 7.0, 1e-9));
      // magnesium sum: 200×50/100 + 100×80/100 + 50×60/100 = 100 + 80 + 30 = 210
      expect(totals.magnesiumMg, closeTo(210.0 / 7.0, 1e-9));
      // vitamin D sum: 200×4.0/100 + 100×7.0/100 + 50×10.0/100 = 8 + 7 + 5 = 20
      expect(totals.vitaminDMcg, closeTo(20.0 / 7.0, 1e-9));
    });

    test('empty week window yields zeros, not NaN', () {
      final totals = NutrientPanelTotals.fromIntakes(<IntakeEntity>[],
          weekly: true);
      expect(totals.fiberG, 0.0);
      expect(totals.ironMg, 0.0);
      expect(totals.vitaminB12Mcg, 0.0);
    });
  });

  group('ConfigEntity.isNutrientVisible', () {
    /// A minimal config — most fields don't matter for visibility behaviour.
    ConfigEntity withVisibility(Map<String, bool> v) => ConfigEntity(
          false,
          false,
          false,
          AppThemeEntity.system,
          nutrientPanelVisibility: v,
        );

    test('defaults to visible when the map is empty', () {
      final config = withVisibility(const {});
      for (final key in NutrientPanelKeys.all) {
        expect(config.isNutrientVisible(key), isTrue, reason: 'key=$key');
      }
    });

    test('honours explicit false overrides', () {
      final config = withVisibility(const {
        NutrientPanelKeys.vitaminD: false,
        NutrientPanelKeys.magnesium: false,
      });
      expect(config.isNutrientVisible(NutrientPanelKeys.vitaminD), isFalse);
      expect(config.isNutrientVisible(NutrientPanelKeys.magnesium), isFalse);
      // Unrelated keys still default to visible.
      expect(config.isNutrientVisible(NutrientPanelKeys.iron), isTrue);
      expect(config.isNutrientVisible(NutrientPanelKeys.fiber), isTrue);
    });

    test('honours explicit true overrides as a no-op', () {
      final config = withVisibility(const {
        NutrientPanelKeys.iron: true,
      });
      expect(config.isNutrientVisible(NutrientPanelKeys.iron), isTrue);
    });
  });

  group('NutrientPanelKeys', () {
    test('exposes all twelve nutrient identifiers', () {
      expect(NutrientPanelKeys.all, hasLength(12));
      expect(
        NutrientPanelKeys.all.toSet(),
        equals(<String>{
          NutrientPanelKeys.fiber,
          NutrientPanelKeys.sodium,
          NutrientPanelKeys.saturatedFat,
          NutrientPanelKeys.sugar,
          NutrientPanelKeys.calcium,
          NutrientPanelKeys.iron,
          NutrientPanelKeys.zinc,
          NutrientPanelKeys.potassium,
          NutrientPanelKeys.vitaminC,
          NutrientPanelKeys.vitaminD,
          NutrientPanelKeys.vitaminB12,
          NutrientPanelKeys.magnesium,
        }),
      );
    });
  });

  group('Zinc, Vitamin C & active supplements', () {
    test('sums zinc, vitamin C, and scales active supplement ingredients without duplicating standard minerals', () {
      final creatineItem = CnFoodDataSource.builtInSupplements
          .firstWhere((e) => e.id == 'cn_sup_creatine');
      final electrolyteItem = CnFoodDataSource.builtInSupplements
          .firstWhere((e) => e.id == 'cn_sup_electrolyte');
      final preworkoutItem = CnFoodDataSource.builtInSupplements
          .firstWhere((e) => e.id == 'cn_sup_preworkout');

      final intakes = <IntakeEntity>[
        _intake(amountGrams: 5, meal: creatineItem.toMealEntity()),
        _intake(amountGrams: 10, meal: electrolyteItem.toMealEntity()),
        _intake(amountGrams: 5, meal: preworkoutItem.toMealEntity()),
        _intake(
          amountGrams: 200,
          meal: const MealEntity(
            code: 'vitc_zinc_food',
            name: '猕猴桃与牛肉',
            url: null,
            mealQuantity: '100',
            mealUnit: 'g',
            servingQuantity: 100,
            servingUnit: 'g',
            servingSize: '100g',
            source: MealSourceEntity.custom,
            nutriments: MealNutrimentsEntity(
              energyKcal100: 120,
              carbohydrates100: 10,
              fat100: 3,
              proteins100: 12,
              sugars100: null,
              saturatedFat100: null,
              fiber100: null,
              zinc100: 3.5,
              vitaminC100: 45.0,
            ),
          ),
        ),
      ];

      final activeByCode = <String, FoodLibraryItem>{
        creatineItem.id: creatineItem,
        electrolyteItem.id: electrolyteItem,
        preworkoutItem.id: preworkoutItem,
      };

      final totals = NutrientPanelTotals.fromIntakes(
        intakes,
        activeItemByCode: activeByCode,
      );

      expect(totals.zincMg, closeTo(7.0, 1e-9));
      expect(totals.vitaminCMg, closeTo(90.0, 1e-9));
      expect(totals.annotatedMealCount, 4);
      expect(totals.totalMealCount, 4);

      final byName = {for (final s in totals.activeSupplements) s.name: s};
      // Creatine: 1 scoop (5g) -> 5g
      expect(byName['肌酸']?.amount, closeTo(5.0, 1e-9));
      expect(byName['肌酸']?.unit, 'g');
      expect(byName['肌酸']?.reference, 5.0);
      // Preworkout half scoop (5g / 10g base): caffeine 100mg (limit 400mg)
      expect(byName['咖啡因']?.amount, closeTo(100.0, 1e-9));
      expect(byName['咖啡因']?.isLimit, isTrue);
      // Electrolyte standard minerals (钠/钾/镁) must NOT be duplicated in activeSupplements
      expect(byName.containsKey('钠'), isFalse);
      expect(byName.containsKey('钾'), isFalse);
      expect(byName.containsKey('镁'), isFalse);
    });

    test('does not mis-parse 维生素D3（来源于胆钙化醇） as calcium and repairs stale user_food_ intakes', () {
      const d3k2Calcium = FoodLibraryItem(
        id: 'user_food_d3k2ca',
        name: '维生素D3+K2+钙片',
        category: '补给品',
        kcal100: 0,
        protein100: 0,
        carbs100: 0,
        fat100: 0,
        servings: [FoodServingOption(label: '2片', grams: 2)],
        micronutrients: {
          '维生素D3（来源于胆钙化醇）': '8.34 mcg',
          '维生素K2（来源于甲萘醌-7）': '40 mcg',
          '钙（来源于柠檬酸钙）': '500 mg',
        },
        microBaseGrams: 2,
        isUserCustom: true,
        isSupplement: true,
      );

      // Fresh toMealEntity() extracts both Vitamin D (8.34 µg) and Calcium (500 mg) accurately.
      final freshMeal = d3k2Calcium.toMealEntity();
      expect(freshMeal.nutriments.vitaminD100, closeTo(8.34 * 50, 1e-6));
      expect(freshMeal.nutriments.calcium100, closeTo(500.0 * 50, 1e-6));

      // Even if a previously logged intake in Hive stored stale calcium100 = 0.417 (from 8.34 mcg),
      // NutrientPanelTotals prefers the live custom food fallback for user_food_ entries.
      const staleLoggedMeal = MealEntity(
        code: 'user_food_d3k2ca',
        name: '维生素D3+K2+钙片',
        url: null,
        mealQuantity: '100',
        mealUnit: 'g',
        servingQuantity: 2,
        servingUnit: 'g',
        servingSize: '2片 (2g)',
        source: MealSourceEntity.custom,
        nutriments: MealNutrimentsEntity(
          energyKcal100: 0,
          carbohydrates100: 0,
          fat100: 0,
          proteins100: 0,
          sugars100: null,
          saturatedFat100: null,
          fiber100: null,
          calcium100: 0.417,
          vitaminD100: 417.0,
        ),
      );

      final totals = NutrientPanelTotals.fromIntakes(
        [_intake(amountGrams: 2, meal: staleLoggedMeal)],
        fallbackByCode: {d3k2Calcium.id: freshMeal.nutriments},
        activeItemByCode: {d3k2Calcium.id: d3k2Calcium},
      );

      expect(totals.calciumMg, closeTo(500.0, 1e-6));
      expect(totals.vitaminDMcg, closeTo(8.34, 1e-6));
      final activeNames = totals.activeSupplements.map((e) => e.name).toSet();
      expect(activeNames, contains('维生素K2（来源于甲萘醌-7）'));
      expect(activeNames.any((n) => n.contains('胆钙化醇')), isFalse);
      expect(activeNames.any((n) => n.contains('柠檬酸钙')), isFalse);
    });

    test('computes per-nutrient coverage and China DRIs 2023 + UL red-lines', () {
      final intakes = <IntakeEntity>[
        _intake(amountGrams: 100, meal: _meal(sodium: 300, potassium: 200)),
        _intake(amountGrams: 100, meal: _meal(sodium: 500)),
      ];
      final totals = NutrientPanelTotals.fromIntakes(intakes);
      expect(totals.totalMealCount, 2);
      expect(totals.coveredMealCountByKey[NutrientPanelKeys.sodium], 2);
      expect(totals.coveredMealCountByKey[NutrientPanelKeys.potassium], 1);
      expect(totals.coveredMealCountByKey[NutrientPanelKeys.calcium], 0);

      final adultMale = UserEntity(
        birthday: DateTime(1996, 1, 1),
        heightCM: 175,
        weightKG: 70,
        gender: UserGenderEntity.male,
        goal: UserWeightGoalEntity.maintainWeight,
        pal: UserPALEntity.sedentary,
      );
      expect(
        getReferenceFor(
          nutrient: NutrientPanelKeys.potassium,
          user: adultMale,
          standard: DriStandard.cn2023,
        )?.amount,
        2000,
      );
      expect(
        getReferenceFor(
          nutrient: NutrientPanelKeys.calcium,
          user: adultMale,
          standard: DriStandard.cn2023,
        )?.amount,
        800,
      );
      expect(
        getReferenceFor(
          nutrient: NutrientPanelKeys.iron,
          user: adultMale,
          standard: DriStandard.cn2023,
        )?.amount,
        12,
      );
      expect(
        getReferenceFor(
          nutrient: NutrientPanelKeys.vitaminC,
          user: adultMale,
          standard: DriStandard.cn2023,
        )?.amount,
        100,
      );
      expect(
        getUpperLimitFor(NutrientPanelKeys.vitaminD, standard: DriStandard.cn2023),
        50.0,
      );
    });
  });
}
