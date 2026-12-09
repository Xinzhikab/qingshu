import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';

FoodLibraryItem _custom({
  required String id,
  required String name,
  String? brand,
  double kcal100 = 120,
  List<FoodServingOption> servings = const [],
  Map<String, String> micronutrients = const {},
}) =>
    FoodLibraryItem(
      id: id,
      name: name,
      category: '补给品',
      brand: brand,
      kcal100: kcal100,
      protein100: 10,
      carbs100: 5,
      fat100: 2,
      servings: servings,
      micronutrients: micronutrients,
      isUserCustom: true,
      isSupplement: true,
    );

void main() {
  group('CnFoodDataSource custom food duplicate handling', () {
    late Directory tempDir;
    late Box<String> customBox;
    late Box<bool> favBox;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      tempDir = await Directory.systemTemp.createTemp('cn_food_dup_test_');
      Hive.init(tempDir.path);
      final suffix = DateTime.now().microsecondsSinceEpoch;
      customBox = await Hive.openBox<String>('custom_food_test_$suffix');
      favBox = await Hive.openBox<bool>('fav_food_test_$suffix');
      CnFoodDataSource.instance.resetForTest(
        customBox: customBox,
        favBox: favBox,
      );
    });

    tearDown(() async {
      await customBox.close();
      await favBox.close();
      CnFoodDataSource.instance.resetForTest();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('deleting one of two same-name custom foods leaves the other intact',
        () async {
      final a = _custom(id: 'user_food_a', name: '钙片', brand: '迪巧', kcal100: 0);
      final b = _custom(id: 'user_food_b', name: '钙片', brand: 'Swisse', kcal100: 5);
      await CnFoodDataSource.instance.upsertCustomFood(a);
      await CnFoodDataSource.instance.upsertCustomFood(b);
      await CnFoodDataSource.instance.toggleFavorite(a.id);
      await CnFoodDataSource.instance.toggleFavorite(b.id);

      await CnFoodDataSource.instance.deleteCustomFood(a.id);

      final remaining = await CnFoodDataSource.instance.getCustomFoods();
      expect(remaining, hasLength(1));
      expect(remaining.single.id, equals(b.id));
      expect(remaining.single.brand, equals('Swisse'));

      final favs = await CnFoodDataSource.instance.getFavoriteIds();
      expect(favs, equals({b.id}));
    });

    test('findCustomFoodsByName normalizes whitespace and case & respects excludeId',
        () async {
      await CnFoodDataSource.instance.upsertCustomFood(
        _custom(id: 'user_food_1', name: 'Vitamin  D3'),
      );
      await CnFoodDataSource.instance.upsertCustomFood(
        _custom(id: 'user_food_2', name: 'vitamin d3 '),
      );

      final allMatches =
          await CnFoodDataSource.instance.findCustomFoodsByName(' vitamin d3');
      expect(allMatches.map((e) => e.id).toSet(),
          equals({'user_food_1', 'user_food_2'}));

      final excludingSelf = await CnFoodDataSource.instance
          .findCustomFoodsByName('Vitamin D3', excludeId: 'user_food_1');
      expect(excludingSelf.map((e) => e.id).toList(), equals(['user_food_2']));
    });

    test('findDuplicateCustomNameGroups groups only names with 2+ items',
        () async {
      await CnFoodDataSource.instance.upsertCustomFood(
        _custom(id: 'user_food_1', name: '鸡胸肉'),
      );
      await CnFoodDataSource.instance.upsertCustomFood(
        _custom(id: 'user_food_2', name: '鸡胸肉'),
      );
      await CnFoodDataSource.instance.upsertCustomFood(
        _custom(id: 'user_food_3', name: '全麦面包'),
      );

      final groups =
          await CnFoodDataSource.instance.findDuplicateCustomNameGroups();
      expect(groups.keys, equals(['鸡胸肉']));
      expect(groups['鸡胸肉'], hasLength(2));
    });

    test('suggestUniqueCustomName prefers brand, then serving, then number',
        () async {
      await CnFoodDataSource.instance.upsertCustomFood(
        _custom(id: 'user_food_1', name: '钙片'),
      );

      final withBrand = await CnFoodDataSource.instance.suggestUniqueCustomName(
        '钙片',
        brand: '迪巧',
        servingLabel: '2片',
      );
      expect(withBrand, equals('钙片（迪巧）'));

      final withServing =
          await CnFoodDataSource.instance.suggestUniqueCustomName(
        '钙片',
        servingLabel: '2片',
      );
      expect(withServing, equals('钙片（2片）'));

      final withNumber =
          await CnFoodDataSource.instance.suggestUniqueCustomName('钙片');
      expect(withNumber, equals('钙片（2）'));
    });

    test('mergeDuplicateCustomFood keeps survivor, transfers favorite, removes others',
        () async {
      final keep = _custom(id: 'user_food_keep', name: '鱼油', brand: '澳佳宝');
      final dup = _custom(id: 'user_food_dup', name: '鱼油', brand: '旧版');
      await CnFoodDataSource.instance.upsertCustomFood(keep);
      await CnFoodDataSource.instance.upsertCustomFood(dup);
      await CnFoodDataSource.instance.toggleFavorite(dup.id);

      final removed = await CnFoodDataSource.instance.mergeDuplicateCustomFood(
        keepId: keep.id,
        removeIds: [dup.id, keep.id],
      );
      expect(removed, equals(1));

      final customs = await CnFoodDataSource.instance.getCustomFoods();
      expect(customs, hasLength(1));
      expect(customs.single.id, equals(keep.id));

      final favs = await CnFoodDataSource.instance.getFavoriteIds();
      expect(favs, equals({keep.id}));
    });

    test('renameCustomFood updates name only and preserves nutrients verbatim',
        () async {
      final item = _custom(
        id: 'user_food_r1',
        name: '钙片',
        kcal100: 12.5,
        micronutrients: const {'钙': '300 mg', '维D': '400 IU'},
      );
      await CnFoodDataSource.instance.upsertCustomFood(item);

      final ok = await CnFoodDataSource.instance
          .renameCustomFood(item.id, '钙片（迪巧）');
      expect(ok, isTrue);

      final updated = (await CnFoodDataSource.instance.getCustomFoods()).single;
      expect(updated.id, equals(item.id));
      expect(updated.name, equals('钙片（迪巧）'));
      expect(updated.kcal100, equals(12.5));
      expect(updated.micronutrients, equals({'钙': '300 mg', '维D': '400 IU'}));
    });

    test('setFavoriteIds preserves custom A-Z sort preference', () async {
      await CnFoodDataSource.instance.setCustomSortByInitial(true);
      await CnFoodDataSource.instance.setFavoriteIds({'user_food_1'});

      expect(await CnFoodDataSource.instance.getCustomSortByInitial(), isTrue);
      expect(
        await CnFoodDataSource.instance.getFavoriteIds(),
        equals({'user_food_1'}),
      );
    });
  });
}
