import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/testing.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/sp_food_data_source.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/usecase/search_products_usecase.dart';
import 'package:opennutritracker/features/add_meal/domain/usecase/resolve_parsed_meals_usecase.dart';
import 'package:opennutritracker/features/add_meal/util/meal_text_parser.dart';
import 'package:opennutritracker/features/add_meal/util/resolver_relevance.dart';
import 'package:opennutritracker/features/add_meal/util/portion_match.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:opennutritracker/core/data/data_source/custom_meal_data_source.dart';
import 'package:opennutritracker/core/data/data_source/remote_search_cache_data_source.dart';
import 'package:opennutritracker/core/data/data_source/recipe_data_source.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_intake_usecase.dart';
import 'package:opennutritracker/features/add_meal/data/repository/products_repository.dart';

class _Repository extends Fake implements ProductsRepository {}

class _Intakes extends Fake implements GetIntakeUsecase {}

class _Customs extends Fake implements CustomMealDataSource {}

class _Cache extends Fake implements RemoteSearchCacheDataSource {}

class _Recipes extends Fake implements RecipeDataSource {}

class _Config extends Fake implements GetConfigUsecase {}

class _Search extends Fake implements SearchProductsUseCase {
  int off = 0, fdc = 0, details = 0;
  bool stall = false;
  List<MealEntity> local = [];
  @override
  Future<SearchProductsResult> searchLocalFoods(String query) async =>
      SearchProductsResult(meals: local, remoteSourceEmpty: false);
  @override
  Future<SearchProductsResult> searchOFFProductsByString(
    String query, {
    bool skipRemote = false,
  }) {
    off++;
    return stall
        ? Completer<SearchProductsResult>().future
        : Future.value(
            const SearchProductsResult(meals: [], remoteSourceEmpty: true),
          );
  }

  @override
  Future<SearchProductsResult> searchFDCFoodByString(
    String query, {
    bool skipRemote = false,
    bool forResolution = false,
  }) {
    fdc++;
    return stall
        ? Completer<SearchProductsResult>().future
        : Future.value(
            const SearchProductsResult(meals: [], remoteSourceEmpty: true),
          );
  }

  @override
  Future<MealEntity?> fetchFullOffRecord(MealEntity meal) async {
    details++;
    return meal;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  setUp(() async {
    temp = Directory.systemTemp.createTempSync('local-resolver-');
    Hive.init(temp.path);
    CnFoodDataSource.instance.resetForTest();
  });
  tearDown(() async {
    CnFoodDataSource.instance.resetForTest();
    await Hive.close();
    await temp.delete(recursive: true);
  });
  test(
    'Production local search includes every matching custom beyond the CN limit',
    () async {
      final expected = <String>{};
      for (var i = 0; i < 30; i++) {
        final id = 'opaque-cereal-$i';
        expected.add(id);
        await CnFoodDataSource.instance.upsertCustomFood(
          FoodLibraryItem(
            id: id,
            name: "Member's Mark 高纤快熟$i 燕麦片",
            brand: "Member's Mark",
            category: '主食谷薯',
            isUserCustom: true,
            kcal100: 360,
            protein100: 12,
            carbs100: 60,
            fat100: 6,
          ),
        );
      }
      final limited = await CnFoodDataSource.instance.search('麦片');
      expect(limited.length, lessThanOrEqualTo(25));
      final search = SearchProductsUseCase(
        _Repository(),
        _Intakes(),
        _Customs(),
        _Cache(),
        _Recipes(),
        _Config(),
      );
      final pool = await search.searchLocalFoods('麦片');
      expect(
        pool.meals.map((m) => m.code).toSet().containsAll(expected),
        isTrue,
      );
    },
  );
  test(
    'Branded custom suffix matches beat generic cereal without low confidence',
    () async {
      const custom = FoodLibraryItem(
        id: 'opaque-cereal-id',
        name: "Member's Mark 高纤快熟燕麦片",
        brand: "Member's Mark",
        category: '主食谷薯',
        isUserCustom: true,
        kcal100: 360,
        protein100: 12,
        carbs100: 60,
        fat100: 6,
        servings: [FoodServingOption(label: '1袋', grams: 40)],
      );
      await CnFoodDataSource.instance.upsertCustomFood(custom);
      final generic = const FoodLibraryItem(
        id: 'cn_generic',
        name: '麦片',
        category: '主食谷薯',
        kcal100: 360,
        protein100: 12,
        carbs100: 60,
        fat100: 6,
      ).toMealEntity();
      final search = _Search()..local = [generic, custom.toMealEntity()];
      for (final query in ['麦片', '燕麦片']) {
        final result = (await ResolveParsedMealsUseCase(search).resolve([
          ParsedMealItem(query: query, quantity: 1, unit: 'g'),
        ])).single;
        expect(result.candidates.map((m) => m.code), [
          'opaque-cereal-id',
          'cn_generic',
        ]);
        expect(result.isLowConfidence, isFalse);
        expect(result.confidence, greaterThanOrEqualTo(0.8));
      }
      expect((search.off, search.fdc, search.details), (0, 0, 0));
    },
  );
  test('Suffix custom matches use frequency then shorter names', () async {
    FoodLibraryItem chicken(String id, String name) => FoodLibraryItem(
      id: id,
      name: name,
      category: '肉蛋奶',
      isUserCustom: true,
      kcal100: 160,
      protein100: 30,
      carbs100: 0,
      fat100: 4,
    );
    final boiled = chicken('opaque-boiled', '水煮鸡胸肉');
    final orleans = chicken('opaque-orleans', '新奥尔良味鸡胸肉');
    await CnFoodDataSource.instance.upsertCustomFood(boiled);
    await CnFoodDataSource.instance.upsertCustomFood(orleans);
    final search = _Search()
      ..local = [orleans.toMealEntity(), boiled.toMealEntity()];
    CnFoodDataSource.instance.updateUsageCounts(
      byId: {boiled.id: 25, orleans.id: 5},
      byName: {},
    );
    Future<String?> first() async => (await ResolveParsedMealsUseCase(
      search,
    ).resolve([const ParsedMealItem(query: '鸡胸肉')])).single.selected!.code;
    expect(await first(), boiled.id);
    CnFoodDataSource.instance.updateUsageCounts(
      byId: {boiled.id: 5, orleans.id: 25},
      byName: {},
    );
    expect(await first(), orleans.id);
    CnFoodDataSource.instance.updateUsageCounts(
      byId: {boiled.id: 5, orleans.id: 5},
      byName: {},
    );
    expect(await first(), boiled.id);
    CnFoodDataSource.instance.updateUsageCounts(byId: {}, byName: {});
  });
  test('Custom prefix matches cannot hijack eggs or apples', () {
    for (final pair in [('鸡蛋', '鸡蛋灌饼'), ('苹果', '苹果醋')]) {
      MealEntity food(String id, String name) => FoodLibraryItem(
        id: id,
        name: name,
        category: '自定义',
        kcal100: 100,
        protein100: 1,
        carbs100: 10,
        fat100: 1,
      ).toMealEntity();
      final standard = food('cn_standard', pair.$1);
      final custom = food('custom_recipe', pair.$2);
      expect(isUserCustomSuffixMatch(custom, pair.$1), isFalse);
      expect(
        rankForResolution([custom, standard], pair.$1).first.code,
        'cn_standard',
      );
    }
  });
  test(
    'Real Chinese database resolves common terms without remote searches or hydration',
    () async {
      const chicken = FoodLibraryItem(
        id: 'user_food_chicken',
        name: '水煮鸡胸肉',
        category: '肉蛋奶',
        kcal100: 165,
        protein100: 31,
        carbs100: 0,
        fat100: 3.6,
        isUserCustom: true,
        servings: [FoodServingOption(label: '1袋', grams: 150)],
      );
      await CnFoodDataSource.instance.upsertCustomFood(chicken);
      final search = _Search();
      final resolver = ResolveParsedMealsUseCase(
        search,
        localSearch: CnFoodDataSource.instance.search,
      );
      for (final query in ['水煮鸡胸肉', '水煮蛋', '全麦面包', '麦片']) {
        final result = (await resolver.resolve([
          ParsedMealItem(query: query, quantity: 2),
        ])).single;
        expect(result.isResolved, isTrue, reason: query);
        expect(
          scoreMealForResolution(result.selected!, query),
          greaterThanOrEqualTo(0.50),
          reason: query,
        );
      }
      expect((search.off, search.fdc, search.details), (0, 0, 0));
      final result = (await resolver.resolve([
        const ParsedMealItem(query: '水煮鸡胸肉', quantity: 1, portion: 'bag'),
      ])).single;
      expect(result.selected!.code, 'user_food_chicken');
      expect(result.selected!.portions.single.gramWeight, 150);
      expect(matchPortionToKey('bag', result.selected!.portions), 0);
      expect(cannotHonourCount(result.selected!), isFalse);
    },
  );
  test(
    'Local miss bounds remote waits and preserves weak local fallback',
    () async {
      final search = _Search()..stall = true;
      final resolver = ResolveParsedMealsUseCase(
        search,
        remoteTimeout: const Duration(milliseconds: 20),
      );
      expect(resolver.remoteTimeout, const Duration(milliseconds: 20));
      expect(
        ResolveParsedMealsUseCase(search).remoteTimeout,
        const Duration(seconds: 4),
      );
      final result = await resolver.resolve([
        const ParsedMealItem(query: '库外测试菜'),
      ]);
      expect(result.single.isResolved, isFalse);
      expect((search.off, search.fdc, search.details), (1, 1, 0));
      search.local = [
        const FoodLibraryItem(
          id: 'user_food_weak',
          name: '测试甜点',
          category: '饮品零食',
          kcal100: 100,
          protein100: 1,
          carbs100: 20,
          fat100: 1,
        ).toMealEntity(),
      ];
      final fallback = await resolver.resolve([
        const ParsedMealItem(query: '库外测试菜'),
      ]);
      expect(fallback.single.selected!.code, 'user_food_weak');
    },
  );
  test('Matching custom Chinese food beats unrelated imported products', () {
    final custom = const FoodLibraryItem(
      id: 'user_food_bread',
      name: '全麦面包',
      category: '主食谷薯',
      isUserCustom: true,
      kcal100: 200,
      protein100: 8,
      carbs100: 40,
      fat100: 2,
      servings: [FoodServingOption(label: '1片', grams: 30)],
    ).toMealEntity();
    final standard = const FoodLibraryItem(
      id: 'cn_bread',
      name: '全麦面包',
      category: '主食谷薯',
      kcal100: 200,
      protein100: 8,
      carbs100: 40,
      fat100: 2,
      servings: [FoodServingOption(label: '1片', grams: 30)],
    ).toMealEntity();
    final foreign = const FoodLibraryItem(
      id: 'foreign',
      name: '咸味蛋黄酥·蛋卷',
      category: '饮品零食',
      kcal100: 400,
      protein100: 4,
      carbs100: 60,
      fat100: 20,
    ).toMealEntity();
    expect(
      rankForResolution(
        [foreign, standard, custom],
        '全麦面包',
        counted: true,
      ).first.code,
      'user_food_bread',
    );
  });
  test('Placeholder Supabase URL skips all HTTP and retry work', () async {
    var calls = 0;
    final http = MockClient((_) async {
      calls++;
      throw StateError('must not request');
    });
    final client = SupabaseClient(
      'PROJECT_URL',
      'placeholder',
      httpClient: http,
    );
    locator.registerSingleton<SupabaseClient>(client);
    try {
      expect(await SpFoodDataSource().fetchSearchWordResults('水煮蛋'), isEmpty);
      expect(await SpFoodDataSource().fetchPortions([1]), isEmpty);
      expect(calls, 0);
      expect(SpFoodDataSource.isConfiguredUrl('https://PROJECT_URL'), isFalse);
      expect(SpFoodDataSource.isConfiguredUrl('https://example.com'), isTrue);
    } finally {
      await locator.unregister<SupabaseClient>();
      await client.dispose();
      http.close();
    }
  });
}
