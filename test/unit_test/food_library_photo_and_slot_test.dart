import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';
import 'package:opennutritracker/features/food_library/data/common_layer_filter.dart';
import 'package:opennutritracker/features/food_library/data/food_meal_slot_store.dart';
import 'package:opennutritracker/features/food_library/data/food_photo_store.dart';
import 'package:opennutritracker/features/food_library/data/food_visual_lookup.dart';

FoodLibraryItem _customFood({
  required String id,
  required String name,
  String category = '快餐菜肴',
  bool isSupplement = false,
  String? timingTag,
}) =>
    FoodLibraryItem(
      id: id,
      name: name,
      category: category,
      kcal100: 150,
      protein100: 12,
      carbs100: 15,
      fat100: 4,
      timingTag: timingTag,
      isUserCustom: true,
      isSupplement: isSupplement,
    );

void main() {
  group('FoodPhotoStore & FoodMealSlotStore & meal-slot grouping', () {
    late Directory tempDir;
    late Directory docsDir;
    late Box<String> customBox;
    late Box<bool> favBox;
    late Box<String> photoBox;
    late Box<String> slotBox;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      tempDir = Directory.systemTemp.createTempSync('food_lib_p1a_test_');
      docsDir = Directory('${tempDir.path}${Platform.pathSeparator}docs')
        ..createSync(recursive: true);
      Hive.init(tempDir.path);
      final suffix = DateTime.now().microsecondsSinceEpoch;
      customBox = await Hive.openBox<String>('custom_p1a_$suffix');
      favBox = await Hive.openBox<bool>('fav_p1a_$suffix');
      photoBox = await Hive.openBox<String>('photo_p1a_$suffix');
      slotBox = await Hive.openBox<String>('slot_p1a_$suffix');

      FoodPhotoStore.instance.resetForTest(
        box: photoBox,
        docsDirPath: docsDir.path,
        compressor: (sourcePath) async =>
            Uint8List.fromList([0x52, 0x49, 0x46, 0x46, ...sourcePath.codeUnits.take(8)]),
      );
      FoodMealSlotStore.instance.resetForTest(box: slotBox);
      CnFoodDataSource.instance.resetForTest(
        customBox: customBox,
        favBox: favBox,
      );
    });

    tearDown(() async {
      await customBox.close();
      await favBox.close();
      await photoBox.close();
      await slotBox.close();
      CnFoodDataSource.instance.resetForTest();
      FoodPhotoStore.instance.resetForTest();
      FoodMealSlotStore.instance.resetForTest();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('FoodPhotoStore saves WebP under relative path, cleans picker temp, and supports built-in IDs',
        () async {
      final pickerTmp = File('${tempDir.path}${Platform.pathSeparator}picked_01.jpg')
        ..writeAsBytesSync([1, 2, 3, 4]);

      final rel = await FoodPhotoStore.instance.saveFromFile(
        foodId: 'cn_sup_whey',
        sourcePath: pickerTmp.path,
        deleteSource: true,
      );

      expect(rel, equals('food_library_images/cn_sup_whey.webp'));
      expect(await pickerTmp.exists(), isFalse);

      final all = await FoodPhotoStore.instance.loadAll();
      expect(all['cn_sup_whey'], equals(rel));

      final absPath = FoodPhotoStore.resolveAbsolutePath(docsDir.path, rel);
      expect(absPath, isNotNull);
      expect(await File(absPath!).exists(), isTrue);

      await FoodPhotoStore.instance.remove('cn_sup_whey');
      expect(await File(absPath).exists(), isFalse);
      expect((await FoodPhotoStore.instance.loadAll()).containsKey('cn_sup_whey'), isFalse);
    });

    test('FoodPhotoStore sanitizes invalid paths and avoids non-ASCII filename collisions', () {
      expect(FoodPhotoStore.sanitizeRelative('../etc/passwd'), isNull);
      expect(FoodPhotoStore.sanitizeRelative('meal_images/a.webp'), isNull);
      expect(FoodPhotoStore.sanitizeRelative('food_library_images/..a.webp'), isNull);
      expect(
        FoodPhotoStore.sanitizeRelative('food_library_images/ok_1.webp'),
        equals('food_library_images/ok_1.webp'),
      );

      final stemA = FoodPhotoStore.safeFileStem('食物/A');
      final stemB = FoodPhotoStore.safeFileStem('食物/B');
      expect(stemA, isNot(equals(stemB)));
      expect(RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(stemA), isTrue);
    });

    test('deleteCustomFood cleans up both photo file/mapping and meal slots', () async {
      final food = _customFood(id: 'user_food_del_1', name: '黑咖啡');
      await CnFoodDataSource.instance.upsertCustomFood(food);
      final src = File('${tempDir.path}${Platform.pathSeparator}coffee.jpg')
        ..writeAsBytesSync([9, 8, 7]);
      final rel = await FoodPhotoStore.instance.saveFromFile(
        foodId: food.id,
        sourcePath: src.path,
      );
      await FoodMealSlotStore.instance.setSlots(food.id, {
        IntakeTypeEntity.breakfast,
        IntakeTypeEntity.snack,
      });

      final absPath = FoodPhotoStore.resolveAbsolutePath(docsDir.path, rel)!;
      expect(await File(absPath).exists(), isTrue);

      await CnFoodDataSource.instance.deleteCustomFood(food.id);

      expect(await File(absPath).exists(), isFalse);
      expect(await FoodPhotoStore.instance.getRelativePath(food.id), isNull);
      expect(await FoodMealSlotStore.instance.getSlots(food.id), isEmpty);
    });

    test('mergeDuplicateCustomFood inherits photo when survivor lacks one and unions meal slots',
        () async {
      final keep = _customFood(id: 'user_food_keep', name: '全麦吐司');
      final dup = _customFood(id: 'user_food_dup', name: '全麦吐司');
      await CnFoodDataSource.instance.upsertCustomFood(keep);
      await CnFoodDataSource.instance.upsertCustomFood(dup);

      final src = File('${tempDir.path}${Platform.pathSeparator}toast.jpg')
        ..writeAsBytesSync([5, 6, 7, 8]);
      final dupRel = await FoodPhotoStore.instance.saveFromFile(
        foodId: dup.id,
        sourcePath: src.path,
      );
      final dupAbs = FoodPhotoStore.resolveAbsolutePath(docsDir.path, dupRel)!;

      await FoodMealSlotStore.instance.setSlots(keep.id, {IntakeTypeEntity.breakfast});
      await FoodMealSlotStore.instance.setSlots(dup.id, {IntakeTypeEntity.snack});

      await CnFoodDataSource.instance.mergeDuplicateCustomFood(
        keepId: keep.id,
        removeIds: [dup.id],
      );

      final keepRel = await FoodPhotoStore.instance.getRelativePath(keep.id);
      expect(keepRel, equals('food_library_images/user_food_keep.webp'));
      final keepAbs = FoodPhotoStore.resolveAbsolutePath(docsDir.path, keepRel)!;
      expect(await File(keepAbs).exists(), isTrue);
      expect(await File(dupAbs).exists(), isFalse);
      expect(await FoodPhotoStore.instance.getRelativePath(dup.id), isNull);

      expect(
        await FoodMealSlotStore.instance.getSlots(keep.id),
        equals({IntakeTypeEntity.breakfast, IntakeTypeEntity.snack}),
      );
      expect(await FoodMealSlotStore.instance.getSlots(dup.id), isEmpty);
    });

    test('mergeDuplicateCustomFood keeps survivor existing photo instead of overwriting', () async {
      final keep = _customFood(id: 'user_food_k2', name: '酸奶');
      final dup = _customFood(id: 'user_food_d2', name: '酸奶');
      await CnFoodDataSource.instance.upsertCustomFood(keep);
      await CnFoodDataSource.instance.upsertCustomFood(dup);

      final keepSrc = File('${tempDir.path}${Platform.pathSeparator}keep.jpg')
        ..writeAsBytesSync([1, 1, 1]);
      final dupSrc = File('${tempDir.path}${Platform.pathSeparator}dup.jpg')
        ..writeAsBytesSync([2, 2, 2]);
      await FoodPhotoStore.instance.saveFromFile(
        foodId: keep.id,
        sourcePath: keepSrc.path,
      );
      await FoodPhotoStore.instance.saveFromFile(
        foodId: dup.id,
        sourcePath: dupSrc.path,
      );

      final keepRelBefore = await FoodPhotoStore.instance.getRelativePath(keep.id);
      final keepBytesBefore =
          File(FoodPhotoStore.resolveAbsolutePath(docsDir.path, keepRelBefore)!).readAsBytesSync();

      await CnFoodDataSource.instance.mergeDuplicateCustomFood(
        keepId: keep.id,
        removeIds: [dup.id],
      );

      final keepRelAfter = await FoodPhotoStore.instance.getRelativePath(keep.id);
      final keepBytesAfter =
          File(FoodPhotoStore.resolveAbsolutePath(docsDir.path, keepRelAfter)!).readAsBytesSync();
      expect(keepBytesAfter, equals(keepBytesBefore));
    });

    test('buildCommonLayer groups by mealType, pins manual slots, and surfaces supplement timingTags',
        () async {
      final oats = _customFood(id: 'u_oats', name: '隔夜燕麦');
      final egg = _customFood(id: 'u_egg', name: '水煮蛋');
      final chicken = _customFood(id: 'u_chicken', name: '香煎鸡胸');
      final fishOil = _customFood(
        id: 'u_fishoil',
        name: '高纯鱼油',
        category: '补给品',
        isSupplement: true,
        timingTag: '随餐',
      );
      final magnesium = _customFood(
        id: 'u_mag',
        name: '甘氨酸镁',
        category: '补给品',
        isSupplement: true,
        timingTag: '睡前',
      );
      final preWorkout = _customFood(
        id: 'u_pre',
        name: '氮泵',
        category: '补给品',
        isSupplement: true,
        timingTag: '练前',
      );

      for (final f in [oats, egg, chicken, fishOil, magnesium, preWorkout]) {
        await CnFoodDataSource.instance.upsertCustomFood(f);
      }

      final t0 = DateTime(2026, 12, 13, 22, 0); // 22:00 晚间场景
      final common = await CnFoodDataSource.instance.buildCommonLayer(
        const [],
        mealHistory: [
          (code: egg.id, name: egg.name, at: t0.subtract(const Duration(hours: 14)), mealType: IntakeTypeEntity.breakfast),
          (code: egg.id, name: egg.name, at: t0.subtract(const Duration(days: 1)), mealType: IntakeTypeEntity.breakfast),
          (code: chicken.id, name: chicken.name, at: t0.subtract(const Duration(hours: 10)), mealType: IntakeTypeEntity.lunch),
        ],
        manualMealSlots: {
          oats.id: {IntakeTypeEntity.breakfast},
        },
        now: t0,
      );

      // 早餐：手动置顶的隔夜燕麦排在首位，其次早餐高频水煮蛋，随后「随餐」鱼油浮出
      final breakfastIds =
          common.byMealType[IntakeTypeEntity.breakfast]!.map((e) => e.id).toList();
      expect(breakfastIds.first, equals(oats.id));
      expect(breakfastIds, contains(egg.id));
      expect(breakfastIds, contains(fishOil.id));
      expect(breakfastIds, isNot(contains(chicken.id)));
      expect(breakfastIds, isNot(contains(magnesium.id)));

      // 午餐：香煎鸡胸 + 「随餐」鱼油
      final lunchIds =
          common.byMealType[IntakeTypeEntity.lunch]!.map((e) => e.id).toList();
      expect(lunchIds.first, equals(chicken.id));
      expect(lunchIds, contains(fishOil.id));

      // 22:00 晚间加餐：「睡前」镁排在「练前」氮泵之前浮出
      final snackIds =
          common.byMealType[IntakeTypeEntity.snack]!.map((e) => e.id).toList();
      expect(snackIds, containsAll([magnesium.id, preWorkout.id]));
      expect(snackIds.indexOf(magnesium.id), lessThan(snackIds.indexOf(preWorkout.id)));

      // 22:00 晚间晚餐也适配「睡前」与「随餐」
      final dinnerIds =
          common.byMealType[IntakeTypeEntity.dinner]!.map((e) => e.id).toList();
      expect(dinnerIds, containsAll([magnesium.id, fishOil.id]));
    });

    test('matchesTimingTagForMeal respects 21:00 threshold for bedtime supplements', () {
      final morning = DateTime(2026, 12, 13, 8, 30);
      final lateEvening = DateTime(2026, 12, 13, 21, 30);

      expect(
        CnFoodDataSource.matchesTimingTagForMeal('睡前', IntakeTypeEntity.dinner, now: morning),
        isFalse,
      );
      expect(
        CnFoodDataSource.matchesTimingTagForMeal('睡前', IntakeTypeEntity.dinner, now: lateEvening),
        isTrue,
      );
      expect(
        CnFoodDataSource.matchesTimingTagForMeal('睡前', IntakeTypeEntity.snack, now: morning),
        isTrue,
      );
      expect(
        CnFoodDataSource.matchesTimingTagForMeal('随餐', IntakeTypeEntity.breakfast, now: morning),
        isTrue,
      );
      expect(
        CnFoodDataSource.matchesTimingTagForMeal('随餐', IntakeTypeEntity.snack, now: morning),
        isFalse,
      );
      expect(
        CnFoodDataSource.matchesTimingTagForMeal('练后', IntakeTypeEntity.snack, now: morning),
        isTrue,
      );
    });
  });

  group('CommonLayerFilter food vs supplement strict isolation', () {
    final foodBreakfast = _customFood(id: 'f_egg', name: '水煮蛋', category: '肉蛋奶');
    final foodLunch = _customFood(id: 'f_noodle', name: '0脂荞麦面', category: '主食谷薯');
    final foodDinner = _customFood(id: 'f_milk', name: '部分脱脂灭菌乳', category: '肉蛋奶');
    final supFlag = _customFood(
      id: 's_vd',
      name: '维生素D3+K2+钙片',
      category: '补给品',
      isSupplement: true,
      timingTag: '随餐',
    );
    // 仅靠 category == '补给品'（isSupplement 为 false）也必须归为补剂，防止跨界混入食物
    final supCategoryOnly = _customFood(
      id: 's_cat_only',
      name: '鱼油软胶囊',
      category: '补给品',
      isSupplement: false,
    );
    final supBedtime = _customFood(
      id: 's_mag',
      name: '甘氨酸镁',
      category: '补给品',
      isSupplement: true,
      timingTag: '睡前',
    );

    test('food mode strictly excludes all supplements across meal, <3 fallback, favorites, and remaining',
        () {
      // 午餐仅 1 条食物 + 2 条补剂，触发 < 3 兜底逻辑，且 recent/frequent/favorites 混有补剂
      final slice = CommonLayerFilter.resolve(
        selectedMealType: IntakeTypeEntity.lunch,
        onlyCurrentMealSlot: true,
        showSupplements: false,
        mealItems: [foodLunch, supFlag, supCategoryOnly],
        recentItems: [supFlag, supCategoryOnly, foodBreakfast, supBedtime],
        frequentItems: [supBedtime, foodDinner],
        favoriteItems: [supFlag, foodBreakfast, supCategoryOnly],
        manualMealSlots: {
          foodLunch.id: {IntakeTypeEntity.lunch},
        },
        useCounts: const {'f_egg': 5, 's_vd': 10},
      );

      final allFoodIds = [
        ...slice.primaryMealItems,
        ...slice.fallbackRecentItems,
        ...slice.orderedFavorites,
        ...slice.remainingRecentItems,
        ...slice.remainingFrequentItems,
      ];
      expect(allFoodIds.every((i) => !CommonLayerFilter.isSupplementItem(i)), isTrue);
      expect(slice.primaryMealItems.map((e) => e.id), equals([foodLunch.id]));
      expect(
        slice.fallbackRecentItems.map((e) => e.id),
        equals([foodBreakfast.id, foodDinner.id]),
      );
      expect(slice.orderedFavorites.map((e) => e.id), equals([foodBreakfast.id]));
      // 补剂胶囊计数应为当前午餐匹配到的 2 条补剂
      expect(slice.supplementCount, equals(2));
    });

    test('supplement mode strictly excludes all regular foods even during <3 fallback', () {
      // 午餐仅 1 条补剂 + 2 条食物，触发 < 3 兜底，兜底只能补同类型补剂，绝不混入食物
      final slice = CommonLayerFilter.resolve(
        selectedMealType: IntakeTypeEntity.lunch,
        onlyCurrentMealSlot: true,
        showSupplements: true,
        mealItems: [foodLunch, foodBreakfast, supFlag],
        recentItems: [foodDinner, foodBreakfast, supCategoryOnly],
        frequentItems: [foodLunch, supBedtime],
        favoriteItems: [foodBreakfast, supBedtime],
        manualMealSlots: const {},
        useCounts: const {},
      );

      final allSupItems = [
        ...slice.primaryMealItems,
        ...slice.fallbackRecentItems,
        ...slice.orderedFavorites,
        ...slice.remainingRecentItems,
        ...slice.remainingFrequentItems,
      ];
      expect(allSupItems.every(CommonLayerFilter.isSupplementItem), isTrue);
      expect(slice.primaryMealItems.map((e) => e.id), equals([supFlag.id]));
      expect(
        slice.fallbackRecentItems.map((e) => e.id),
        equals([supCategoryOnly.id, supBedtime.id]),
      );
      expect(slice.orderedFavorites.map((e) => e.id), equals([supBedtime.id]));
      expect(slice.supplementCount, equals(1));
    });

    test('all-meal scope deduplicates supplement count and isolates lists cleanly', () {
      final slice = CommonLayerFilter.resolve(
        selectedMealType: IntakeTypeEntity.breakfast,
        onlyCurrentMealSlot: false,
        showSupplements: true,
        mealItems: [foodBreakfast],
        recentItems: [foodBreakfast, supFlag, supCategoryOnly],
        frequentItems: [foodLunch, supFlag, supBedtime],
        favoriteItems: [foodDinner, supFlag],
        manualMealSlots: const {},
        useCounts: const {},
      );

      // 去重后全局共有 supFlag / supCategoryOnly / supBedtime 共 3 条补剂
      expect(slice.supplementCount, equals(3));
      expect(slice.orderedFavorites.map((e) => e.id), equals([supFlag.id]));
      expect(slice.remainingRecentItems.map((e) => e.id), equals([supCategoryOnly.id]));
      expect(slice.remainingFrequentItems.map((e) => e.id), equals([supBedtime.id]));
    });

    test('supplementCount is 0 when no supplements match current meal', () {
      final slice = CommonLayerFilter.resolve(
        selectedMealType: IntakeTypeEntity.breakfast,
        onlyCurrentMealSlot: true,
        showSupplements: false,
        mealItems: [foodBreakfast, foodDinner],
        recentItems: [supBedtime],
        frequentItems: const [],
        favoriteItems: const [],
        manualMealSlots: const {},
        useCounts: const {},
      );

      expect(slice.supplementCount, equals(0));
    });
  });

  group('FoodPhotoStore sync revision & FoodVisualLookup index', () {
    late Directory tempDir;
    late Directory docsDir;
    late Box<String> customBox;
    late Box<bool> favBox;
    late Box<String> photoBox;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      tempDir = Directory.systemTemp.createTempSync('food_visual_sync_test_');
      docsDir = Directory('${tempDir.path}${Platform.pathSeparator}docs')
        ..createSync(recursive: true);
      Hive.init(tempDir.path);
      final suffix = DateTime.now().microsecondsSinceEpoch;
      customBox = await Hive.openBox<String>('custom_vis_$suffix');
      favBox = await Hive.openBox<bool>('fav_vis_$suffix');
      photoBox = await Hive.openBox<String>('photo_vis_$suffix');

      FoodPhotoStore.instance.resetForTest(
        box: photoBox,
        docsDirPath: docsDir.path,
        compressor: (sourcePath) async =>
            Uint8List.fromList([0x52, 0x49, 0x46, 0x46, ...sourcePath.codeUnits.take(6)]),
      );
      CnFoodDataSource.instance.resetForTest(
        customBox: customBox,
        favBox: favBox,
      );
    });

    tearDown(() async {
      await customBox.close();
      await favBox.close();
      await photoBox.close();
      CnFoodDataSource.instance.resetForTest();
      FoodPhotoStore.instance.resetForTest();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('FoodPhotoStore.revision and getAbsolutePathSync update synchronously on load, save, remove',
        () async {
      // 未 ensureLoaded 前同步读取安全返回 null
      expect(FoodPhotoStore.instance.getAbsolutePathSync('cn_sup_whey'), isNull);
      expect(FoodPhotoStore.instance.getAbsolutePathSync(null), isNull);

      final revBeforeLoad = FoodPhotoStore.instance.revision.value;
      // 并发调用 ensureLoaded 保持幂等，仅通知一次
      await Future.wait([
        FoodPhotoStore.instance.ensureLoaded(),
        FoodPhotoStore.instance.ensureLoaded(),
      ]);
      expect(FoodPhotoStore.instance.revision.value, equals(revBeforeLoad + 1));

      // 再次调用 ensureLoaded 不重复递增
      await FoodPhotoStore.instance.ensureLoaded();
      expect(FoodPhotoStore.instance.revision.value, equals(revBeforeLoad + 1));

      final src = File('${tempDir.path}${Platform.pathSeparator}whey.jpg')
        ..writeAsBytesSync([1, 2, 3]);
      final revBeforeSave = FoodPhotoStore.instance.revision.value;
      await FoodPhotoStore.instance.saveFromFile(
        foodId: 'cn_sup_whey',
        sourcePath: src.path,
      );
      expect(FoodPhotoStore.instance.revision.value, equals(revBeforeSave + 1));
      final absPath = FoodPhotoStore.instance.getAbsolutePathSync('cn_sup_whey');
      expect(absPath, isNotNull);
      expect(await File(absPath!).exists(), isTrue);

      final revBeforeRemove = FoodPhotoStore.instance.revision.value;
      await FoodPhotoStore.instance.remove('cn_sup_whey');
      expect(FoodPhotoStore.instance.revision.value, equals(revBeforeRemove + 1));
      expect(FoodPhotoStore.instance.getAbsolutePathSync('cn_sup_whey'), isNull);
    });

    test('resolveVisualMetaSync resolves by code, falls back to normalized name, and handles miss',
        () async {
      final customFood = _customFood(
        id: 'user_food_vis_1',
        name: '山姆烤鸡腿（去皮）',
        category: '肉蛋奶',
      );
      await CnFoodDataSource.instance.upsertCustomFood(customFood);
      await FoodVisualLookup.prewarmVisualIndex();

      // 1) 按 code 精确命中（自建食物 + 内置补给品）
      final byCustomCode =
          FoodVisualLookup.resolveVisualMetaSync(code: 'user_food_vis_1');
      expect(
        byCustomCode,
        equals(
          const FoodVisualMeta(
            foodId: 'user_food_vis_1',
            category: '肉蛋奶',
            isSupplement: false,
          ),
        ),
      );
      final byBuiltInCode =
          FoodVisualLookup.resolveVisualMetaSync(code: 'cn_sup_whey');
      expect(byBuiltInCode?.foodId, equals('cn_sup_whey'));
      expect(byBuiltInCode?.isSupplement, isTrue);

      // 2) code 为空或未命中时按规范名称兜底（含去空格/忽略大小写/去括号别名）
      final byNameExact = FoodVisualLookup.resolveVisualMetaSync(
        code: '',
        name: '  山姆烤鸡腿（去皮） ',
      );
      expect(byNameExact?.foodId, equals('user_food_vis_1'));

      final byBaseName = FoodVisualLookup.resolveVisualMetaSync(
        code: 'legacy_unknown_code',
        name: '山姆烤鸡腿',
      );
      expect(byBaseName?.foodId, equals('user_food_vis_1'));

      final byBuiltInName = FoodVisualLookup.resolveVisualMetaSync(
        name: '乳清蛋白粉 (wpc)',
      );
      expect(byBuiltInName?.foodId, equals('cn_sup_whey'));
      expect(byBuiltInName?.isSupplement, isTrue);

      // 3) 历史记录无 code 时通过名称命中的 meta.foodId 仍可亮实拍图
      final src = File('${tempDir.path}${Platform.pathSeparator}chicken.jpg')
        ..writeAsBytesSync([7, 8, 9]);
      await FoodPhotoStore.instance.saveFromFile(
        foodId: customFood.id,
        sourcePath: src.path,
      );
      final resolved = FoodVisualLookup.resolveForIntakeSync(
        code: null,
        name: '山姆烤鸡腿',
      );
      expect(resolved.meta?.foodId, equals('user_food_vis_1'));
      expect(resolved.absPhotoPath, isNotNull);

      // 4) 完全未命中返回 null
      expect(
        FoodVisualLookup.resolveVisualMetaSync(
          code: 'no_such_code',
          name: '火星神秘料理999',
        ),
        isNull,
      );
    });

    test('custom food upsert, rename, and delete refresh visual index and bump visualVersion',
        () async {
      await FoodVisualLookup.prewarmVisualIndex();

      // 新增自建补剂 -> visualVersion 自增且立即可同步查到
      final v0 = FoodVisualLookup.visualVersion.value;
      await CnFoodDataSource.instance.upsertCustomFood(
        _customFood(
          id: 'user_food_mut_1',
          name: '维生素D3软胶囊',
          category: '补给品',
          isSupplement: true,
        ),
      );
      expect(FoodVisualLookup.visualVersion.value, greaterThan(v0));
      expect(
        FoodVisualLookup.resolveVisualMetaSync(code: 'user_food_mut_1'),
        equals(
          const FoodVisualMeta(
            foodId: 'user_food_mut_1',
            category: '补给品',
            isSupplement: true,
          ),
        ),
      );

      // 改名 -> 旧名失效、新名命中且 visualVersion 递增
      final v1 = FoodVisualLookup.visualVersion.value;
      await CnFoodDataSource.instance.renameCustomFood(
        'user_food_mut_1',
        '高剂量维D3',
      );
      expect(FoodVisualLookup.visualVersion.value, greaterThan(v1));
      expect(FoodVisualLookup.resolveVisualMetaSync(name: '维生素D3软胶囊'), isNull);
      expect(
        FoodVisualLookup.resolveVisualMetaSync(name: '高剂量维D3')?.foodId,
        equals('user_food_mut_1'),
      );

      // 删除 -> 立即从同步索引移除且 visualVersion 递增
      final v2 = FoodVisualLookup.visualVersion.value;
      await CnFoodDataSource.instance.deleteCustomFood('user_food_mut_1');
      expect(FoodVisualLookup.visualVersion.value, greaterThan(v2));
      expect(
        FoodVisualLookup.resolveVisualMetaSync(code: 'user_food_mut_1'),
        isNull,
      );
      expect(FoodVisualLookup.resolveVisualMetaSync(name: '高剂量维D3'), isNull);
    });
  });
}
