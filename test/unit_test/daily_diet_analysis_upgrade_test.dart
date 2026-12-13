import 'dart:async';
import 'dart:typed_data';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/ai_credential_storage.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/features/add_meal/presentation/screens/bulk_add_screen.dart';
import 'package:opennutritracker/features/cloud_sync/data/cloud_sync_config.dart';
import 'package:opennutritracker/features/home/data/daily_diet_analysis_cache.dart';
import 'package:opennutritracker/features/home/data/daily_diet_analysis_service.dart';
import 'package:opennutritracker/features/home/presentation/widgets/daily_diet_analysis_sheet.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_usecase.dart';
import 'package:opennutritracker/core/domain/entity/user_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_weight_goal_entity.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';

class _User extends Fake implements UserEntity {
  @override
  UserWeightGoalEntity get goal => UserWeightGoalEntity.loseWeight;
}

class _GetUser extends Fake implements GetUserUsecase {
  @override
  Future<UserEntity> getUserData() async => _User();
}

class _Storage extends Fake implements AiCredentialStorage {
  final AiProvider provider;
  _Storage([this.provider = AiProvider.openai]);
  @override
  Future<bool> isEnabled() async => true;
  @override
  Future<AiSelection?> readSelection() async => AiSelection(
    provider: provider,
    apiKey: 'test-placeholder',
    modelId: 'test-model',
    endpoint: 'https://example.com/v1',
  );
}

DailyDietSnapshot snapshot({int water = 300}) =>
    DailyDietSnapshot.fromSyncJson({
      'dateKey': '2026-12-13',
      'meals': {
        '早餐': ['鸡蛋 100g'],
      },
      'totalKcalDaily': 2000,
      'totalKcalLeft': 1600,
      'totalKcalSupplied': 400,
      'proteinIntake': 20,
      'proteinGoal': 100,
      'carbsIntake': 40,
      'carbsGoal': 250,
      'fatIntake': 15,
      'fatGoal': 60,
      'waterMlToday': water,
      'waterGoalMl': 2000,
    });
const result = DailyDietAnalysisResult(
  score: 88,
  headline: 'AI 已完成点评',
  highlights: ['记录很完整'],
  gaps: ['继续搭配蔬菜'],
  nextMealAdvice: ['150g鸡胸肉、100g米饭'],
  isFromAi: true,
  sourceLabel: '测试 AI',
);
final nutrition = <String, dynamic>{
  'userGoal': '减脂',
  'micronutrients': [
    {
      'label': '钠',
      'key': 'sodium',
      'value': 2200,
      'reference': 2000,
      'isLimit': true,
      'unit': 'mg',
      'coveredMeals': 1,
      'totalMeals': 1,
    },
    {
      'label': '钙',
      'key': 'calcium',
      'value': null,
      'unit': 'mg',
      'coveredMeals': 0,
      'totalMeals': 1,
    },
  ],
  'activeSupplements': [
    {'name': '肌酸', 'value': 3, 'unit': 'g'},
  ],
  'weeklyMicronutrients': [
    {
      'label': '钙',
      'value': 100,
      'unit': 'mg',
      'coveredMeals': 2,
      'totalMeals': 8,
      'isLowerBound': true,
    },
  ],
  'usualFoods': [
    {
      'name': '自建鸡胸肉',
      'servingGrams': 150,
      'kcal100': 165,
      'protein100': 31,
      'flavours': ['藤椒'],
    },
  ],
};
http.Response response(
  Map<String, dynamic> content, {
  bool anthropic = false,
}) => http.Response.bytes(
  utf8.encode(
    jsonEncode(
      anthropic
          ? {
              'content': [
                {'type': 'text', 'text': jsonEncode(content)},
              ],
            }
          : {
              'choices': [
                {
                  'message': {'content': jsonEncode(content)},
                },
              ],
            },
    ),
  ),
  200,
);
http.Response analysisResponse() => response({
  'score': 88,
  'headline': result.headline,
  'highlights': result.highlights,
  'gaps': result.gaps,
  'next_meal_advice': result.nextMealAdvice,
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  setUp(() async {
    temp = Directory.systemTemp.createTempSync('diet-upgrade-');
    Hive.init(temp.path);
    CnFoodDataSource.instance.resetForTest();
    FlutterSecureStorage.setMockInitialValues({});
    await locator.reset();
    locator.registerSingleton<AiCredentialStorage>(_Storage());
  });
  tearDown(() async {
    await TestWidgetsFlutterBinding.instance.runAsync(() async {
      await locator.reset();
      CnFoodDataSource.instance.resetForTest();
      await Hive.close();
      await temp.delete(recursive: true);
    });
  });
  test(
    'Context safely loads the real goal and at most ten custom foods',
    () async {
      locator.registerSingleton<GetUserUsecase>(_GetUser());
      for (var i = 0; i < 12; i++) {
        await CnFoodDataSource.instance.upsertCustomFood(
          FoodLibraryItem(
            id: 'user_food_$i',
            name: '我的食物$i',
            category: '自定义',
            kcal100: 100,
            protein100: 20,
            carbs100: 1,
            fat100: 1,
            servings: const [FoodServingOption(label: '1袋', grams: 150)],
          ),
        );
      }
      final context = await DailyDietAnalysisService.prepareContext(snapshot());
      expect(context['userGoal'], '减脂');
      expect((context['usualFoods'] as List).length, 10);
      expect((context['usualFoods'] as List).first['servingGrams'], 150);
      final partner = await DailyDietAnalysisService.prepareContext(
        snapshot(),
        partner: true,
      );
      expect(partner.containsKey('userGoal'), isFalse);
      expect(partner.containsKey('usualFoods'), isFalse);
    },
  );
  test(
    'Fingerprint is canonical, subject scoped, and changes with nutrition or snapshot',
    () {
      String key(
        DailyDietSnapshot s,
        Map<String, dynamic> n, {
        String subject = 'self',
      }) => DailyDietAnalysisCache.fingerprint(
        s,
        subjectKey: subject,
        dateKey: '2026-12-13',
        nutrition: n,
      );
      expect(
        key(snapshot(), {'a': 1, 'b': 2}),
        key(snapshot(), {'b': 2, 'a': 1}),
      );
      expect(key(snapshot(), {}), isNot(key(snapshot(water: 400), {})));
      expect(
        key(snapshot(), {}),
        isNot(key(snapshot(), {'micronutrients': []})),
      );
      expect(
        key(snapshot(), {}),
        isNot(key(snapshot(), {}, subject: 'partner:青')),
      );
    },
  );
  test(
    'Cache persists, misses changed fingerprints and retains latest ten',
    () async {
      final key = DailyDietAnalysisCache.fingerprint(
        snapshot(),
        subjectKey: 'self',
        dateKey: '2026-12-13',
        nutrition: nutrition,
      );
      await DailyDietAnalysisCache.write(key, result);
      await Hive.close();
      expect(
        (await DailyDietAnalysisCache.read(key))!.headline,
        result.headline,
      );
      expect(await DailyDietAnalysisCache.read('changed'), isNull);
      for (var i = 0; i < 11; i++) {
        await DailyDietAnalysisCache.write('key$i', result);
      }
      expect(await DailyDietAnalysisCache.read(key), isNull);
      expect(await DailyDietAnalysisCache.read('key0'), isNull);
      expect(await DailyDietAnalysisCache.read('key10'), isNotNull);
      expect((await Hive.openBox<String>('DailyDietAnalysisCache')).length, 10);
    },
  );
  test('ownServer normalizes roots, v1 and complete endpoints', () {
    for (final (input, expected) in [
      ('https://host', 'https://host/v1/chat/completions'),
      ('https://host/v1/', 'https://host/v1/chat/completions'),
      ('https://host/v1/chat/completions', 'https://host/v1/chat/completions'),
    ]) {
      expect(
        DailyDietAnalysisService.normalizeEndpoint(input).toString(),
        expected,
      );
    }
  });
  test(
    'Analysis includes goal, weekly coverage and foods without inventing zeroes',
    () async {
      final client = MockClient((request) async {
        final body = jsonDecode(request.body);
        final user = body['messages'][1]['content'] as String;
        final system = body['messages'][0]['content'] as String;
        for (final text in [
          '减脂',
          '近 7 天',
          '≥100mg',
          '2/8',
          '自建鸡胸肉',
          '藤椒',
          '钙：未知',
        ]) {
          expect(user, contains(text));
        }
        expect(system, contains('不得据此扣分'));
        expect(system, contains('next_meal_advice 优先用常吃自建食物'));
        return analysisResponse();
      });
      addTearDown(client.close);
      expect(
        (await DailyDietAnalysisService.analyzeWithAi(
          snapshot(),
          nutrition: Future.value(nutrition),
          client: client,
        )).isFromAi,
        isTrue,
      );
      expect(
        await DailyDietAnalysisService.prepareContext(snapshot()),
        isA<Map<String, dynamic>>(),
      );
    },
  );
  test(
    'formatCleanNumber and formatNutrition strip IEEE-754 noise and trailing zeroes',
    () {
      for (final (input, expected) in [
        (7.240000000000001, '7.24'),
        (80.40000000000002, '80.4'),
        (83.99999999999999, '84'),
        (6.989999999999999, '6.99'),
        (25.0, '25'),
        (2000.0, '2000'),
        (5.0, '5'),
        (2200, '2200'),
        (0.018, '0.018'),
      ]) {
        expect(DailyDietAnalysisService.formatCleanNumber(input), expected);
      }

      final formatted = DailyDietAnalysisService.formatNutrition({
        'micronutrients': [
          {
            'label': '饱和脂肪',
            'value': 7.240000000000001,
            'reference': 20.0,
            'isLimit': true,
            'unit': 'g',
            'coveredMeals': 4,
            'totalMeals': 11,
          },
          {
            'label': '镁',
            'value': 80.40000000000002,
            'reference': 330.0,
            'unit': 'mg',
            'coveredMeals': 2,
            'totalMeals': 11,
          },
          {
            'label': '膳食纤维',
            'value': 25.0,
            'reference': 25.0,
            'unit': 'g',
            'coveredMeals': 11,
            'totalMeals': 11,
          },
        ],
        'activeSupplements': [
          {'name': '叶酸', 'value': 83.99999999999999, 'unit': 'μg'},
          {'name': '烟酸', 'value': 6.989999999999999, 'unit': 'mg'},
          {'name': '肌酸', 'value': 5.0, 'reference': 5.0, 'unit': 'g'},
          {'name': '维生素B12', 'value': 0.018, 'unit': 'mg'},
        ],
      });
      final all = [...formatted.micros, ...formatted.supplements].join('\n');
      expect(all, contains('饱和脂肪：≥7.24g'));
      expect(all, contains('/ 上限 20g'));
      expect(all, contains('镁：≥80.4mg'));
      expect(all, contains('/ 参考 330mg'));
      expect(all, contains('膳食纤维：25g'));
      expect(all, contains('叶酸：84μg'));
      expect(all, contains('烟酸：6.99mg'));
      expect(all, contains('肌酸：5g / 参考 5g'));
      expect(all, contains('维生素B12：0.018mg'));
      expect(all, isNot(contains('000000')));
      expect(all, isNot(contains('999999')));
    },
  );
  test(
    'Local assessment uses time of day and preserves explicit sodium warnings',
    () {
      final morning = DailyDietAnalysisService.buildLocalFallback(
        snapshot(),
        nutrition: nutrition,
        nowOverride: DateTime(2026, 12, 13, 9),
      );
      final evening = DailyDietAnalysisService.buildLocalFallback(
        snapshot(),
        nutrition: nutrition,
        nowOverride: DateTime(2026, 12, 13, 21),
      );
      expect(morning.gaps.any((s) => s.contains('补水')), isFalse);
      expect(evening.gaps.any((s) => s.contains('补水')), isTrue);
      expect(morning.gaps.any((s) => s.contains('钠已达上限')), isTrue);
      expect(morning.gaps.any((s) => s.contains('钙')), isFalse);
    },
  );
  test(
    'Follow-up uses each protocol and handles missing configuration',
    () async {
      for (final provider in [
        AiProvider.openai,
        AiProvider.anthropic,
        AiProvider.ownServer,
      ]) {
        await locator.unregister<AiCredentialStorage>();
        locator.registerSingleton<AiCredentialStorage>(_Storage(provider));
        final client = MockClient((request) async {
          if (provider == AiProvider.ownServer) {
            expect(request.url.path, '/v1/chat/completions');
          }
          return response({
            'answer': '可以选择鸡胸肉和蔬菜，搭配少量米饭。',
          }, anthropic: provider == AiProvider.anthropic);
        });
        try {
          expect(
            await DailyDietAnalysisService.askFollowUp(
              snapshot(),
              question: '晚饭吃什么',
              nutrition: nutrition,
              client: client,
            ),
            contains('鸡胸肉'),
          );
        } finally {
          client.close();
        }
      }
      await locator.unregister<AiCredentialStorage>();
      await expectLater(
        DailyDietAnalysisService.askFollowUp(
          snapshot(),
          question: '能加餐吗',
          nutrition: nutrition,
        ),
        throwsA(
          isA<DailyDietAiException>().having(
            (e) => e.missingConfig,
            'missingConfig',
            isTrue,
          ),
        ),
      );
    },
  );

  Future<void> open(
    WidgetTester tester,
    http.Client client, {
    bool partner = false,
    void Function(BulkAddScreenArguments)? onRoute,
  }) async {
    await Hive.openBox<String>('DailyDietAnalysisCache', bytes: Uint8List(0));
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        onGenerateRoute: (settings) {
          if (settings.name == NavigationOptions.bulkAddRoute) {
            onRoute?.call(settings.arguments as BulkAddScreenArguments);
            return MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('记餐页')),
            );
          }
          return null;
        },
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDailyDietAnalysisSheet(
                context,
                snapshot: snapshot(),
                startWithPartner: partner,
                analysisClient: client,
                partnerSnapshotLoader: () async => snapshot(),
                contextLoader: (_, _) async => nutrition,
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pump();
  }

  Future<void> flush(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  testWidgets(
    'Local result appears before AI completes and advice precedes folded nutrition',
    (tester) async {
      final gate = Completer<http.Response>();
      final client = MockClient((_) => gate.future);
      addTearDown(client.close);
      await open(tester, client);
      expect(find.text('本地即时评估'), findsOneWidget);
      await flush(tester);
      expect(find.text('AI 营养师深度分析中…'), findsOneWidget);
      await tester.runAsync(() async {
        gate.complete(analysisResponse());
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await flush(tester);
      expect(find.text(result.headline), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('下一餐建议')).dy,
        lessThan(tester.getTopLeft(find.text('微量元素与补剂')).dy),
      );
      expect(find.text('钠'), findsNothing);
      expect(find.textContaining('2200'), findsNothing);
      await tester.ensureVisible(find.text('微量元素与补剂'));
      await tester.tap(find.text('微量元素与补剂'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.text('钠'), findsOneWidget);
      expect(find.textContaining('2200'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'Cached analysis makes no request, refresh forces one, and advice opens logging',
    (tester) async {
      final key = DailyDietAnalysisCache.fingerprint(
        snapshot(),
        subjectKey: 'self',
        dateKey: '2026-12-13',
        nutrition: nutrition,
      );
      await Hive.openBox<String>('DailyDietAnalysisCache', bytes: Uint8List(0));
      await DailyDietAnalysisCache.write(key, result);
      var calls = 0;
      final client = MockClient((_) async {
        calls++;
        return analysisResponse();
      });
      addTearDown(client.close);
      BulkAddScreenArguments? args;
      await open(tester, client, onRoute: (value) => args = value);
      await flush(tester);
      expect(find.text('已缓存'), findsOneWidget);
      expect(calls, 0);
      await tester.tap(find.byTooltip('重新分析'));
      await flush(tester);
      expect(calls, 1);
      await tester.ensureVisible(find.text('去一句话记'));
      await tester.tap(find.text('去一句话记'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(args!.initialText, result.nextMealAdvice.first);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('Cloud-only partner labels use the cloud nickname', (
    tester,
  ) async {
    await CloudSyncConfigStorage.save(
      const CloudSyncConfig(
        serverUrl: 'https://example.com',
        accountId: 'self-test',
        passphrase: 'test-placeholder',
        partnerAccountId: 'partner-test',
        partnerCode: 'test-placeholder',
        partnerDisplayName: '阿青',
      ),
    );
    final client = MockClient((_) async => analysisResponse());
    addTearDown(client.close);
    await open(tester, client, partner: true);
    await flush(tester);
    expect(find.text('阿青的今日饮食'), findsOneWidget);
    expect(find.text('给阿青的贴心建议'), findsOneWidget);
    expect(find.textContaining('对象的'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
