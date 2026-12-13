import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';
import 'package:opennutritracker/features/food_library/data/food_addon_option.dart';
import 'package:opennutritracker/features/food_library/data/last_portion_store.dart';

FoodLibraryItem _noodleBase({
  String id = 'user_food_noodle',
  List<FoodAddonOption> addons = const [],
}) =>
    FoodLibraryItem(
      id: id,
      name: '0脂荞麦面',
      category: '主食谷薯',
      baseUnit: 'g',
      kcal100: 340,
      protein100: 12,
      carbs100: 70,
      fat100: 1.5,
      fiber100: 6,
      sodiumMg100: 20,
      servings: const [FoodServingOption(label: '1饼', grams: 60)],
      addons: addons,
      isUserCustom: true,
    );

void main() {
  group('FoodAddonOption model, whole-pack diff & meal composition', () {
    test('toMap/fromMap roundtrip and legacy FoodLibraryItem without addons stays compatible',
        () {
      const addon = FoodAddonOption(
        id: 'ad_tengjiao',
        name: '藤椒味',
        grams: 25,
        kcal: 120,
        protein: 1.5,
        carbs: 4.0,
        fat: 11.0,
        sodiumMg: 1380,
        fiber: 0.5,
        sugars: 2.0,
        saturatedFat: 3.2,
      );

      final roundtrip = FoodAddonOption.fromMap(addon.toMap());
      expect(roundtrip, equals(addon));

      // 挂载到 FoodLibraryItem 持久化往返
      final item = _noodleBase(addons: const [addon]);
      final restored = FoodLibraryItem.fromCustomMap(item.toMap());
      expect(restored.addons, equals([addon]));

      // 旧版无 'ad' 键的 JSON 完美向后兼容
      final legacyMap = Map<String, dynamic>.from(item.toMap())..remove('ad');
      final legacyItem = FoodLibraryItem.fromCustomMap(legacyMap);
      expect(legacyItem.addons, isEmpty);
    });

    test('fromWholePackDiff deducts base item nutrition and clamps negative values to 0',
        () {
      final base = _noodleBase();
      // 基底 60g: kcal=204, p=7.2, c=42, f=0.9, fiber=3.6, sodium=12
      final diff = FoodAddonOption.fromWholePackDiff(
        baseItem: base,
        baseGrams: 60,
        id: 'ad_beef',
        name: '红烧牛肉',
        wholePackGrams: 95,
        wholeKcal: 389,
        wholeProtein: 6.0, // 故意小于基底 7.2，验证负值 clamp 为 0
        wholeCarbs: 50.0,
        wholeFat: 18.9,
        wholeSodiumMg: 1612,
        wholeFiber: 2.0, // 故意小于基底 3.6，验证负值 clamp 为 0
      );

      expect(diff.grams, closeTo(35, 0.01));
      expect(diff.kcal, closeTo(185, 0.01));
      expect(diff.protein, equals(0.0));
      expect(diff.carbs, closeTo(8.0, 0.01));
      expect(diff.fat, closeTo(18.0, 0.01));
      expect(diff.sodiumMg, closeTo(1600, 0.01));
      expect(diff.fiber, equals(0.0));
    });

    test('fromPer100 scales nutrients by single packet grams', () {
      final opt = FoodAddonOption.fromPer100(
        id: 'ad_chili',
        name: '香辣拌面酱',
        grams: 30,
        kcal100: 400,
        protein100: 5,
        carbs100: 20,
        fat100: 35,
        sodiumMg100: 3000,
      );
      expect(opt.kcal, closeTo(120, 0.01));
      expect(opt.protein, closeTo(1.5, 0.01));
      expect(opt.carbs, closeTo(6.0, 0.01));
      expect(opt.fat, closeTo(10.5, 0.01));
      expect(opt.sodiumMg, closeTo(900, 0.01));
    });

    test('composeMealWithAddon matches IntakeEntity totals across 0x/0.5x/1x/2x and preserves item.id',
        () {
      const sauce = FoodAddonOption(
        id: 'ad_tj',
        name: '藤椒味',
        grams: 25,
        kcal: 101,
        protein: 1.2,
        carbs: 3.5,
        fat: 9.2,
        sodiumMg: 1250,
      );
      final base = _noodleBase(addons: const [sauce]);
      const baseGrams = 60.0;

      // 0x / null -> 不加料
      final noneRes = composeMealWithAddon(
        item: base,
        baseGrams: baseGrams,
        addon: sauce,
        addonMultiplier: 0,
      );
      expect(noneRes.meal.code, equals(base.id));
      expect(noneRes.meal.name, equals(base.name));
      expect(noneRes.amount, equals(baseGrams));

      for (final mult in const [0.5, 1.0, 2.0]) {
        final composed = composeMealWithAddon(
          item: base,
          baseGrams: baseGrams,
          addon: sauce,
          addonMultiplier: mult,
        );

        expect(composed.meal.code, equals(base.id));
        expect(composed.amount, closeTo(baseGrams + sauce.grams * mult, 0.01));
        if (mult == 1.0) {
          expect(composed.meal.name, equals('0脂荞麦面 · 藤椒味'));
        } else {
          final label = mult == 0.5 ? '0.5' : '2';
          expect(composed.meal.name, equals('0脂荞麦面 · 藤椒味×$label'));
        }

        final intake = IntakeEntity(
          id: 'i_$mult',
          unit: 'g',
          amount: composed.amount,
          type: IntakeTypeEntity.lunch,
          meal: composed.meal,
          dateTime: DateTime(2026, 12, 13, 12, 0),
        );

        final expectedKcal = base.kcal100 * baseGrams / 100 + sauce.kcal * mult;
        final expectedP =
            base.protein100 * baseGrams / 100 + sauce.protein * mult;
        final expectedC = base.carbs100 * baseGrams / 100 + sauce.carbs * mult;
        final expectedF = base.fat100 * baseGrams / 100 + sauce.fat * mult;
        final expectedNa =
            base.sodiumMg100! * baseGrams / 100 + sauce.sodiumMg! * mult;
        final actualNa =
            intake.amount * (intake.meal.nutriments.sodium100 ?? 0) / 100.0;

        expect((intake.totalKcal - expectedKcal).abs(), lessThan(0.1));
        expect((intake.totalProteinsGram - expectedP).abs(), lessThan(0.1));
        expect((intake.totalCarbsGram - expectedC).abs(), lessThan(0.1));
        expect((intake.totalFatsGram - expectedF).abs(), lessThan(0.1));
        expect((actualNa - expectedNa).abs(), lessThan(0.1));
      }
    });

    test('composeMealWithAddon handles addon.grams == 0 boundary accurately', () {
      const unknownWeightAddon = FoodAddonOption(
        id: 'ad_zero_g',
        name: '秘制红油',
        grams: 0,
        kcal: 90,
        protein: 0,
        carbs: 1,
        fat: 10,
        sodiumMg: 800,
      );
      final base = _noodleBase(addons: const [unknownWeightAddon]);
      final composed = composeMealWithAddon(
        item: base,
        baseGrams: 60,
        addon: unknownWeightAddon,
        addonMultiplier: 1.0,
      );

      expect(composed.amount, equals(60.0));
      expect(composed.meal.code, equals(base.id));

      final intake = IntakeEntity(
        id: 'i_zero_g',
        unit: 'g',
        amount: composed.amount,
        type: IntakeTypeEntity.dinner,
        meal: composed.meal,
        dateTime: DateTime(2026, 12, 13, 18, 0),
      );
      final actualNa =
          intake.amount * (intake.meal.nutriments.sodium100 ?? 0) / 100.0;

      expect((intake.totalKcal - (204 + 90)).abs(), lessThan(0.1));
      expect((intake.totalFatsGram - (0.9 + 10)).abs(), lessThan(0.1));
      expect((actualNa - (12 + 800)).abs(), lessThan(0.1));
    });
  });

  group('LastPortionStore addon memory & CnFoodDataSource merge addons', () {
    late Directory tempDir;
    late Box<String> portionBox;
    late Box<String> customBox;
    late Box<bool> favBox;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      tempDir = Directory.systemTemp.createTempSync('food_addon_store_test_');
      Hive.init(tempDir.path);
      final suffix = DateTime.now().microsecondsSinceEpoch;
      portionBox = await Hive.openBox<String>('portion_addon_$suffix');
      customBox = await Hive.openBox<String>('custom_addon_$suffix');
      favBox = await Hive.openBox<bool>('fav_addon_$suffix');
      LastPortionStore.resetForTest(box: portionBox);
      CnFoodDataSource.instance.resetForTest(
        customBox: customBox,
        favBox: favBox,
      );
    });

    tearDown(() async {
      await portionBox.close();
      await customBox.close();
      await favBox.close();
      LastPortionStore.resetForTest();
      CnFoodDataSource.instance.resetForTest();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('persists addonId/multiplier, handles deleted addon fallback, and resists legacy overwrite',
        () async {
      const addonA = FoodAddonOption(
        id: 'ad_a',
        name: '藤椒味',
        grams: 20,
        kcal: 100,
        protein: 1,
        carbs: 3,
        fat: 9,
      );
      const addonB = FoodAddonOption(
        id: 'ad_b',
        name: '红烧味',
        grams: 25,
        kcal: 150,
        protein: 2,
        carbs: 5,
        fat: 13,
      );

      // 模拟 MealDetailBloc 先异步写入 totalGrams（setAddon: false），随后 FoodLibraryPage 写入精确 baseGrams + 口味
      final f1 = LastPortionStore.save(
        key: 'code:user_food_noodle',
        amount: 80, // totalGrams
        unit: 'g',
      );
      final f2 = LastPortionStore.save(
        key: 'code:user_food_noodle',
        amount: 60, // baseGrams
        unit: 'g',
        addonId: addonA.id,
        addonMultiplier: 0.5,
        setAddon: true,
      );
      await Future.wait([f1, f2]);

      final loaded = await LastPortionStore.load('code:user_food_noodle');
      expect(loaded, isNotNull);
      expect(loaded!.amount, equals(60.0));
      expect(loaded.addonId, equals('ad_a'));
      expect(loaded.addonMultiplier, equals(0.5));
      expect(loaded.resolveAddon(const [addonA, addonB]), equals(addonA));

      // 若口味 ad_a 已被删除，resolveAddon 安全回退为 null
      expect(loaded.resolveAddon(const [addonB]), isNull);

      // 若未带 setAddon 更新份量，保留既有口味记忆
      await LastPortionStore.save(
        key: 'code:user_food_noodle',
        amount: 90,
        unit: 'g',
      );
      final afterLegacySave =
          await LastPortionStore.load('code:user_food_noodle');
      expect(afterLegacySave!.amount, equals(90.0));
      expect(afterLegacySave.addonId, equals('ad_a'));
      expect(afterLegacySave.addonMultiplier, equals(0.5));

      // 显式选择「不加调料」（setAddon: true, addonId: null）清空口味记忆
      await LastPortionStore.save(
        key: 'code:user_food_noodle',
        amount: 60,
        unit: 'g',
        addonId: null,
        setAddon: true,
      );
      final cleared = await LastPortionStore.load('code:user_food_noodle');
      expect(cleared!.addonId, isNull);
    });

    test('mergeDuplicateCustomFood deduplicates and inherits addons from removed duplicates',
        () async {
      const a1 = FoodAddonOption(
        id: 'ad_1',
        name: '藤椒味',
        grams: 20,
        kcal: 100,
        protein: 1,
        carbs: 3,
        fat: 9,
      );
      const a1DupName = FoodAddonOption(
        id: 'ad_1_dup',
        name: ' 藤椒味 ',
        grams: 22,
        kcal: 110,
        protein: 1,
        carbs: 3,
        fat: 10,
      );
      const a2 = FoodAddonOption(
        id: 'ad_2',
        name: '香辣拌面酱',
        grams: 25,
        kcal: 140,
        protein: 2,
        carbs: 4,
        fat: 12,
      );

      await CnFoodDataSource.instance.upsertCustomFood(
        _noodleBase(id: 'keep_noodle', addons: const [a1]),
      );
      await CnFoodDataSource.instance.upsertCustomFood(
        _noodleBase(id: 'dup_noodle', addons: const [a1DupName, a2]),
      );

      await CnFoodDataSource.instance.mergeDuplicateCustomFood(
        keepId: 'keep_noodle',
        removeIds: const ['dup_noodle'],
      );

      final merged = (await CnFoodDataSource.instance.getCustomFoods()).single;
      expect(merged.id, equals('keep_noodle'));
      expect(merged.addons.map((a) => a.name).toList(), equals(['藤椒味', '香辣拌面酱']));
      expect(merged.addons.first.id, equals('ad_1'));
    });
  });
}
