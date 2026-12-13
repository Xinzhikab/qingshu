import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:opennutritracker/core/utils/ai_credential_storage.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/features/add_meal/data/ai_meal_nutrition_estimator.dart';
import 'package:opennutritracker/features/add_meal/data/recent_bulk_text_store.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_portion_entity.dart';
import 'package:opennutritracker/features/add_meal/util/chinese_meal_text.dart';
import 'package:opennutritracker/features/add_meal/util/meal_text_parser.dart';
import 'package:opennutritracker/features/add_meal/util/portion_match.dart';
import 'package:opennutritracker/features/add_meal/util/meal_addon_selection.dart';
import 'package:opennutritracker/features/food_library/data/food_addon_option.dart';

class _Storage extends Fake implements AiCredentialStorage {
  final AiProvider provider;
  _Storage(this.provider);
  @override
  Future<bool> isEnabled() async => true;
  @override
  Future<AiSelection?> readSelection() async => AiSelection(
    provider: provider,
    apiKey: 'test-placeholder',
    modelId: 'test-model',
    endpoint: 'https://example.com/v1/chat/completions',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Chinese measures normalize with units and portions', () {
    for (final (input, amount, unit) in [
      ('半斤西瓜', 250.0, 'g'),
      ('一两面条', 50.0, 'g'),
      ('两千克米饭', 2000.0, 'g'),
      ('三毫升水', 3.0, 'ml'),
      ('一升水', 1000.0, 'ml'),
      ('十克糖', 10.0, 'g'),
    ]) {
      final item = parseMealText(input).items.single;
      expect(item.quantity, amount, reason: input);
      expect(item.unit, unit);
      expect(textStatesAUnit(input), isTrue);
    }
    for (final (input, amount, portion, name) in [
      ('半碗米饭', 0.5, 'bowl', '米饭'),
      ('一碗半米饭', 1.5, 'bowl', '米饭'),
      ('两个鸡蛋', 2.0, 'piece', '鸡蛋'),
      ('两片全麦面包', 2.0, 'slice', '全麦面包'),
      ('半包调料', 0.5, 'bag', '调料'),
    ]) {
      final item = parseMealText(input).items.single;
      expect(
        (item.quantity, item.portion, item.query),
        (amount, portion, name),
      );
    }
  });
  test('Chinese and English portion labels match in both directions', () {
    for (final entry in chinesePortions.entries) {
      final label = entry.value.first;
      expect(
        matchPortionToKey(entry.key, [
          MealPortionEntity(label: '1$label', gramWeight: 100, localized: true),
        ]),
        0,
      );
      expect(
        matchPortionToQuery('半$label', [
          MealPortionEntity(
            label: '1 ${entry.key}',
            gramWeight: 100,
            localized: false,
          ),
        ]),
        0,
      );
    }
  });
  test('Meal hints clean the food description', () {
    expect(extractMealTypeHint('午饭吃了一碗米饭'), (
      type: IntakeTypeEntity.lunch,
      text: '一碗米饭',
    ));
    expect(extractMealTypeHint('今天夜宵吃了两个鸡蛋').type, IntakeTypeEntity.snack);
    expect(extractMealTypeHint('早餐半碗粥').type, IntakeTypeEntity.breakfast);
    expect(extractMealTypeHint('晚上吃了面').type, IntakeTypeEntity.dinner);
    expect(extractMealTypeHint('米饭').type, isNull);
  });
  test('Flavour and multiplier share composition for preview and intake', () {
    const addon = FoodAddonOption(
      id: 'pepper',
      name: '藤椒味',
      grams: 10,
      kcal: 40,
      protein: 1,
      carbs: 3,
      fat: 2,
    );
    const food = FoodLibraryItem(
      id: 'base',
      name: '荞麦面',
      category: '主食谷薯',
      kcal100: 300,
      protein100: 10,
      carbs100: 60,
      fat100: 2,
      addons: [addon],
    );
    for (final (text, multiplier) in [
      ('藤椒味半包', 0.5),
      ('藤椒0.5包', 0.5),
      ('双倍料', 2.0),
      ('两包料', 2.0),
      ('原味', 1.0),
    ]) {
      final selected = selectMealAddon(text, food.addons);
      expect(selected.multiplier, multiplier);
      final composed = composeMealWithAddon(
        item: food,
        baseGrams: 100,
        addon: selected.addon,
        addonMultiplier: selected.multiplier,
      );
      expect(
        composed.amount * composed.meal.nutriments.energyPerUnit!,
        closeTo(300 + 40 * multiplier, 0.1),
      );
    }
    expect(selectMealAddon('不要料包', food.addons).addon, isNull);
  });
  final data = {
    'name': '生椰拿铁',
    'servingGrams': 350,
    'kcal100': 70,
    'protein100': 2,
    'carbs100': 8,
    'fat100': 3,
    'sodiumMg100': null,
    'note': '按常见配方估算，冰量影响重量',
  };
  test(
    'AI estimate validates all required numbers and preserves unknown sodium',
    () {
      final result = AiMealNutritionEstimator.parse(jsonEncode(data));
      expect(result.meal.brands, startsWith('AI 估算'));
      expect(result.meal.nutriments.sodium100, isNull);
      for (final key in [
        'servingGrams',
        'kcal100',
        'protein100',
        'carbs100',
        'fat100',
      ]) {
        expect(
          () => AiMealNutritionEstimator.parse(jsonEncode({...data, key: -1})),
          throwsA(isA<AiNutritionEstimateException>()),
        );
        expect(
          () =>
              AiMealNutritionEstimator.parse(jsonEncode({...data, key: null})),
          throwsA(isA<AiNutritionEstimateException>()),
        );
      }
      expect(
        () => AiMealNutritionEstimator.parse('not json'),
        throwsA(isA<AiNutritionEstimateException>()),
      );
    },
  );
  test('Unconfigured AI never sends a network request', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final client = MockClient((_) async => throw StateError('must not send'));
    addTearDown(client.close);
    await expectLater(
      AiMealNutritionEstimator(
        AiCredentialStorage(const FlutterSecureStorage()),
        client,
      ).estimate('拿铁一杯'),
      throwsA(isA<AiNutritionEstimateException>()),
    );
  });
  test(
    'Every configured provider uses its protocol and validates the response',
    () async {
      for (final provider in AiProvider.values) {
        final client = MockClient((request) async {
          final body = jsonDecode(request.body) as Map;
          expect(body['messages'], isNotEmpty);
          if (provider == AiProvider.anthropic) {
            expect(request.headers['x-api-key'], 'test-placeholder');
            return http.Response.bytes(
              utf8.encode(
                jsonEncode({
                  'content': [
                    {'type': 'text', 'text': jsonEncode(data)},
                  ],
                }),
              ),
              200,
            );
          }
          expect(request.headers['authorization'], 'Bearer test-placeholder');
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'choices': [
                  {
                    'message': {'content': jsonEncode(data)},
                  },
                ],
              }),
            ),
            200,
          );
        });
        try {
          final estimate = await AiMealNutritionEstimator(
            _Storage(provider),
            client,
          ).estimate('生椰拿铁一杯');
          expect(estimate.servingGrams, 350);
        } finally {
          client.close();
        }
      }
    },
  );
  test('HTTP errors produce a friendly exception', () async {
    final client = MockClient((_) async => http.Response('', 401));
    addTearDown(client.close);
    await expectLater(
      AiMealNutritionEstimator(
        _Storage(AiProvider.openai),
        client,
      ).estimate('米饭一碗'),
      throwsA(
        isA<AiNutritionEstimateException>().having(
          (e) => e.message,
          'message',
          contains('认证失败'),
        ),
      ),
    );
  });
  test('History deduplicates and persists only the latest five', () async {
    final temp = Directory.systemTemp.createTempSync('bulk-history-');
    Hive.init(temp.path);
    try {
      for (var i = 0; i < 7; i++) {
        await RecentBulkTextStore.save('餐$i');
      }
      await RecentBulkTextStore.save('餐3');
      await Hive.close();
      expect(await RecentBulkTextStore.load(), ['餐3', '餐6', '餐5', '餐4', '餐2']);
    } finally {
      await Hive.close();
      await temp.delete(recursive: true);
    }
  });
}
