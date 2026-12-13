import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opennutritracker/features/add_meal/data/model_meal_photo_interpreter.dart';
import 'package:opennutritracker/features/add_meal/data/model_meal_text_interpreter.dart';
import 'package:opennutritracker/features/add_meal/data/openai_compatible_meal_items_api.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_nutriments_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/meal_items_api.dart';
import 'package:opennutritracker/features/add_meal/domain/meal_photo_interpreter.dart';
import 'package:opennutritracker/features/add_meal/domain/usecase/read_meal_photo_usecase.dart';
import 'package:opennutritracker/features/add_meal/domain/usecase/read_meal_text_usecase.dart';
import 'package:opennutritracker/features/add_meal/domain/usecase/resolve_parsed_meals_usecase.dart';
import 'package:opennutritracker/features/add_meal/presentation/bloc/bulk_add_bloc.dart';
import 'package:opennutritracker/features/add_meal/util/meal_text_parser.dart';
import 'package:opennutritracker/features/add_meal/util/resolver_relevance.dart';
import 'package:opennutritracker/features/food_library/data/nutrition_label_ai_service.dart';
import 'package:opennutritracker/features/home/data/daily_diet_analysis_service.dart';
import 'package:opennutritracker/features/home/data/pending_meal_photo_store.dart';

class _FakeResolveUseCase extends Fake implements ResolveParsedMealsUseCase {}

class _FakeReadTextUseCase extends Fake implements ReadMealTextUseCase {}

class _FakeReadPhotoUseCase extends Fake implements ReadMealPhotoUseCase {}

class _CapturingApi implements MealItemsApi {
  String? lastSystem;
  @override
  Future<MealTextParseResult> requestItems({
    required MealContent content,
    required String system,
  }) async {
    lastSystem = system;
    return const MealTextParseResult(items: [], errors: []);
  }
}

MealEntity _meal(
  String name, {
  String? code,
  MealSourceEntity source = MealSourceEntity.fdc,
  String mealUnit = 'g',
  double? servingQuantity,
  String? servingUnit,
  double kcal100 = 150,
}) => MealEntity(
  code: code ?? name,
  name: name,
  url: null,
  mealQuantity: '100',
  mealUnit: mealUnit,
  servingQuantity: servingQuantity,
  servingUnit: servingUnit,
  servingSize: null,
  nutriments: MealNutrimentsEntity(
    energyKcal100: kcal100,
    carbohydrates100: 10,
    fat100: 5,
    proteins100: 10,
    sugars100: 1,
    saturatedFat100: 1,
    fiber100: 1,
  ),
  source: source,
);

void main() {
  group('P0-1 AI 食物候选排序', () {
    test('低匹配自定义食物不会抢占精确标准食物', () {
      final standard = _meal('鸡蛋', code: 'std_egg', servingQuantity: 50);
      final customWeak = _meal(
        '我的减脂鸡蛋饼早餐',
        code: 'custom_weak',
        source: MealSourceEntity.custom,
      );

      final ranked = rankForResolution([customWeak, standard], '鸡蛋');
      expect(ranked.first.code, 'std_egg');
    });

    test('计数类优先选择带单份克重的标准条目，避免无单份重自定义抢占', () {
      final stdWithServing = _meal(
        '鸡蛋',
        code: 'std_egg',
        servingQuantity: 50,
        servingUnit: 'g',
      );
      final customNoServing = _meal(
        '鸡蛋',
        code: 'custom_egg_no_serving',
        source: MealSourceEntity.custom,
      );

      final ranked = rankForResolution(
        [customNoServing, stdWithServing],
        '鸡蛋',
        counted: true,
      );
      expect(ranked.first.code, 'std_egg');
    });

    test('中文别名精确匹配高于弱匹配，烹饪/生熟冲突降权', () {
      final steamed = _meal('清蒸鸡胸肉', code: 'steamed');
      final fried = _meal('油炸鸡胸肉', code: 'fried');
      final ranked = rankForResolution([fried, steamed], '清蒸鸡胸肉');
      expect(ranked.first.code, 'steamed');

      final alias = _meal('番茄（西红柿）', code: 'tomato_alias');
      final dish = _meal('西红柿鸡蛋面套餐', code: 'tomato_noodle');
      final aliasRanked = rankForResolution([dish, alias], '西红柿');
      expect(aliasRanked.first.code, 'tomato_alias');
    });

    test('标准名、括号别名、自定义记录按统一分数排序', () {
      final ranked = rankForResolution([
        _meal('西红柿', source: MealSourceEntity.custom),
        _meal('番茄（西红柿）', servingQuantity: 100),
        _meal('西红柿', servingQuantity: 100),
      ], '西红柿');
      expect(ranked.first.source, MealSourceEntity.fdc);
      expect(ranked.first.name, '西红柿');
      expect(ranked[1].name, '番茄（西红柿）');
    });

    test('同名生熟、干湿冲突不能靠别名抢占', () {
      for (final (query, other) in [('熟鸡胸肉','生鸡胸肉'), ('鲜香菇','干制香菇')]) {
        final wrong = _meal('$other［$query］');
        expect(scoreMealForResolution(wrong,query),
            lessThan(scoreMealForResolution(_meal(query),query)));
      }
    });

    test('前两名分差过小时标记 closeMatch 供用户核对', () {
      final a = _meal('全麦吐司A', code: 'a');
      final b = _meal('全麦吐司B', code: 'b');
      final item = ResolvedMealItem(
        parsed: const ParsedMealItem(query: '全麦吐司', quantity: 100, unit: 'g'),
        candidates: [a, b],
        selectedIndex: 0,
        confidence: 0.9,
      );
      expect(item.closeMatch, isTrue);
    });
  });

  group('P0-2 份量与单位兼容校验', () {
    test('两份从 50g 换到 80g 时阻止直接保存，确认后保留总重', () async {
      final bloc = BulkAddBloc(_FakeResolveUseCase(), _FakeReadTextUseCase(),
          _FakeReadPhotoUseCase());
      addTearDown(bloc.close);
      final row = BulkAddRow(
        resolved: ResolvedMealItem(
          parsed: const ParsedMealItem(query: '鸡蛋', quantity: 2),
          candidates: [_meal('鸡蛋', servingQuantity: 50), _meal('大鸡蛋', servingQuantity: 80)],
          selectedIndex: 0, confidence: 1,
        ),
        selectedIndex: 0, amountText: '2', unit: 'serving',
      );
      bloc.emit(BulkAddLoadedState(rows:[row],parseErrors:const [],usesImperialUnits:false));
      Future<BulkAddRow> change(BulkAddEvent event) async {
        final result = bloc.stream.first;
        bloc.add(event);
        return (await result as BulkAddLoadedState).rows.single;
      }
      final moved = await change(const ChangeRowCandidateEvent(0,1));
      expect(moved.willBeLogged, isFalse);
      expect(moved.previousTotal, 100);
      final confirmed = await change(const ChangeRowUnitEvent(0,'g',keepTotal:true));
      expect(confirmed.willBeLogged, isTrue);
      expect(confirmed.amountText, '100');
      expect(confirmed.unit, 'g');
    });

    test('食用油等敏感固体食物用 ml 标记为不安全并阻止静默写入', () {
      final oil = _meal('橄榄油', mealUnit: 'g');
      final row = BulkAddRow(
        resolved: ResolvedMealItem(
          parsed: const ParsedMealItem(query: '橄榄油', quantity: 15, unit: 'ml'),
          candidates: [oil],
          selectedIndex: 0,
          confidence: 0.95,
        ),
        selectedIndex: 0,
        amountText: '15',
        unit: 'ml',
      );
      expect(row.unsafeVolume, isTrue);
      expect(row.amountWouldBeWrong, isTrue);
    });

    test('无单份克重时使用份数单位标记 invalidServing 并阻止保存', () {
      final noServing = _meal('手工鸡蛋', servingQuantity: null);
      final row = BulkAddRow(
        resolved: ResolvedMealItem(
          parsed: const ParsedMealItem(query: '鸡蛋', quantity: 2),
          candidates: [noServing],
          selectedIndex: 0,
          confidence: 0.95,
        ),
        selectedIndex: 0,
        amountText: '2',
        unit: 'serving',
      );
      expect(row.invalidServing, isTrue);
      expect(row.amountWouldBeWrong, isTrue);
    });

    test('替换食物后单位不兼容触发 replacementNeedsCheck 并阻止静默写入', () async {
      final soyMilk = _meal(
        '无糖豆浆',
        code: 'soy',
        mealUnit: 'ml',
        servingQuantity: 250,
        servingUnit: 'ml',
      );
      final solidFood = _meal(
        '豆浆粉',
        code: 'powder',
        mealUnit: 'g',
        servingQuantity: 30,
        servingUnit: 'g',
      );
      final resolved = ResolvedMealItem(
        parsed: const ParsedMealItem(query: '豆浆', quantity: 300, unit: 'ml'),
        candidates: [soyMilk, solidFood],
        selectedIndex: 0,
        confidence: 0.95,
      );
      final bloc = BulkAddBloc(
        _FakeResolveUseCase(),
        _FakeReadTextUseCase(),
        _FakeReadPhotoUseCase(),
      );
      addTearDown(bloc.close);
      final initialRow = BulkAddRow(
        resolved: resolved,
        selectedIndex: 0,
        amountText: '300',
        unit: 'ml',
        amountEditedByUser: true,
        unitChosenByUser: true,
      );
      bloc.emit(
        BulkAddLoadedState(
          rows: [initialRow],
          parseErrors: const [],
          usesImperialUnits: false,
          source: BulkAddReadSource.photo,
        ),
      );
      final nextStateFuture = bloc.stream.first;
      bloc.add(const ChangeRowCandidateEvent(0, 1));
      final nextState = await nextStateFuture as BulkAddLoadedState;
      final r = nextState.rows.single;
      expect(r.selectedIndex, 1);
      expect(r.replacementNeedsCheck, isTrue);
      expect(r.amountWouldBeWrong, isTrue);
    });
  });

  group('P0-3 先拍后记持久化闭环', () {
    late Directory temp;

    setUp(() async {
      temp = Directory.systemTemp.createTempSync('pending-photo-');
      Hive.init(temp.path);
    });

    tearDown(() async {
      await Hive.close();
      await temp.delete(recursive: true);
    });

    test('取消、未完成及路径不匹配时保留文件，不写入错误队列', () async {
      final file = File('${temp.path}/original.jpg')..writeAsBytesSync([1]);
      final box = await Hive.openBox<String>('PendingMealPhotoBox');
      await box.put('id', jsonEncode({'id':'id','imagePath':file.path}));
      Future<void> attempt(String path, List<String> keys) =>
          PendingMealPhotoStore.saveBatch(id:'id',imagePath:path,keys:keys,
            complete:false,write: (_) async => fail('不应写入'));
      await attempt(file.path, []);
      await expectLater(attempt('other.jpg',['a']), throwsStateError);
      expect(file.existsSync(), isTrue);
      expect(box.containsKey('id'), isTrue);
    });

    test('部分保存失败保留原图，重试跳过已保存项，全部保存成功后自动移出队列', () async {
      final src = File('${temp.path}/meal.jpg')..writeAsBytesSync([1, 2, 3, 4]);
      final box = await Hive.openBox<String>('PendingMealPhotoBox');
      const id = 'photo_1';
      await box.put(
        id,
        '{"id":"$id","imagePath":"${src.path.replaceAll('\\', '\\\\')}","capturedAt":"2026-12-13T08:00:00.000","intakeType":"breakfast"}',
      );

      final written = <int>[];
      var failSecond = true;

      await expectLater(
        PendingMealPhotoStore.saveBatch(
          id: id,
          imagePath: src.path,
          keys: const ['item_0', 'item_1'],
          complete: true,
          write: (i) async {
            if (i == 1 && failSecond) throw Exception('disk error');
            written.add(i);
          },
        ),
        throwsException,
      );

      // 失败后暂存记录仍在队列中，且记录了第 0 项已保存
      expect(box.containsKey(id), isTrue);
      expect(written, [0]);
      expect(src.existsSync(), isTrue);

      // 第二次重试自动跳过第 0 项，只写第 1 项，全部完成后移出队列
      failSecond = false;
      await PendingMealPhotoStore.saveBatch(
        id: id,
        imagePath: src.path,
        keys: const ['item_0', 'item_1'],
        complete: true,
        write: (i) async => written.add(i),
      );
      expect(written, [0, 1]);
      expect(src.existsSync(), isFalse);
      expect(box.containsKey(id), isFalse);
    });
  });

  group('P0-4 本地与云端快照营养上下文统一', () {
    test('明确零值与未知补剂经云端 JSON 往返后语义不变', () async {
      final data = {
        'micronutrients': [
          {'label':'钠','unit':'mg','value':0,'coveredMeals':1,'totalMeals':1},
        ],
        'activeSupplements': [{'name':'肌酸','unit':'g','value':null}],
      };
      final cloud = DailyDietSnapshot.fromSyncJson(jsonDecode(jsonEncode(data)));
      final prompt = DailyDietAnalysisService.nutritionPrompt(await cloud.nutritionContext());
      expect(prompt, DailyDietAnalysisService.nutritionPrompt(data));
      expect(prompt, contains('钠：0mg'));
      expect(prompt, contains('肌酸：未知'));
    });

    test('完整保留覆盖率与下界语义，缺失绝不补零，并提示缺值不扣分', () {
      final ctx = {
        'micronutrients': [
          {
            'key': 'calcium',
            'label': '钙',
            'value': 200,
            'unit': 'mg',
            'reference': 800,
            'coveredMeals': 2,
            'totalMeals': 8,
            'isLowerBound': true,
          },
          {
            'key': 'iron',
            'label': '铁',
            'value': null,
            'unit': 'mg',
            'reference': 12,
            'coveredMeals': 0,
            'totalMeals': 8,
            'isLowerBound': true,
          },
          {
            'key': 'vitaminC',
            'label': '维生素C',
            'value': 2500,
            'unit': 'mg',
            'reference': 100,
            'ul': 2000,
            'exceedsUl': true,
            'coveredMeals': 8,
            'totalMeals': 8,
            'isLowerBound': false,
          },
        ],
        'activeSupplements': [
          {'name': '鱼油 EPA+DHA', 'value': 1000, 'unit': 'mg'},
        ],
      };

      final info = DailyDietAnalysisService.formatNutrition(ctx);
      expect(info.incomplete, isTrue);
      expect(info.micros[0], contains('钙：≥200mg（2/8 项有数据）'));
      expect(info.micros[1], contains('铁：未知（0/8 项有数据）'));
      expect(info.micros[1], isNot(contains('0mg')));
      expect(info.micros[2], contains('已超过 UL'));
      expect(info.supplements.single, contains('鱼油 EPA+DHA：1000mg'));

      final prompt = DailyDietAnalysisService.nutritionPrompt(ctx);
      expect(prompt, contains('不得据此扣分'));
      expect(prompt, contains('今日补剂与活性成分'));
    });
  });

  group('P1-1 & P1-2 Prompt 与总超时预算', () {
    test('中餐拍照 Prompt 与一句话快记 Prompt 包含关键约束与中文样例', () async {
      final photoApi = _CapturingApi();
      await ModelMealPhotoInterpreter(photoApi).interpret(
        MealPhoto(bytes: Uint8List.fromList([1, 2, 3]), mediaType: 'image/jpeg'),
      );
      expect(photoApi.lastSystem, contains('番茄炒蛋'));
      expect(photoApi.lastSystem, contains('红烧'));
      expect(photoApi.lastSystem, contains('never both'));

      final textApi = _CapturingApi();
      await ModelMealTextInterpreter(textApi).interpret('半碗米饭');
      expect(textApi.lastSystem, contains('半碗米饭'));
      expect(textApi.lastSystem, contains('一杯无糖豆浆'));
      expect(textApi.lastSystem, contains('三分之一盒牛奶'));
    });

    test('OpenAiCompatibleMealItemsApi 工具降级共享同一总超时预算', () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        expect(jsonDecode(request.body).containsKey('tools'), calls == 1);
        await Future<void>.delayed(const Duration(milliseconds: 180));
        return http.Response('{"error":"tools unsupported"}', 400);
      });
      final api = OpenAiCompatibleMealItemsApi(
        client,
        () => 'test-key',
        endpoint: Uri.parse('https://api.example.com/v1/chat/completions'),
        model: 'vision-test',
        timeout: const Duration(milliseconds: 300),
        timeoutFailure: MealInterpreterFailure.timeout,
      );
      await expectLater(
        api.requestItems(content: const MealPhotoContent(
          mediaType:'image/jpeg',base64Data:'AQ=='), system:'sys'),
        throwsA(
          isA<MealInterpreterException>().having(
            (e) => e.failure,
            'failure',
            MealInterpreterFailure.timeout,
          ),
        ),
      );
      expect(calls, 2);
    });
  });

  group('P1-4 营养标签识图解析', () {
    test('准确换算每份基准、kJ→kcal、盐→钠，并保留未标注字段为空', () {
      final item = NutritionLabelAiService.parseLabel('''
      {
        "name": "纯牛奶",
        "brand": "测试牧场",
        "category": "肉蛋奶",
        "base_unit": "ml",
        "basis": "serving",
        "serving_label": "1盒",
        "serving_grams": 250,
        "kj": 690,
        "protein": 8.0,
        "carbs": 12.0,
        "fat": 9.0,
        "salt_g": 0.375,
        "fiber": null,
        "sugars": null
      }
      ''');

      expect(item.baseUnit, 'ml');
      // 690 kJ / 250ml * 100ml / 4.184 ≈ 66.0 kcal/100ml
      expect(item.kcal100, closeTo(66.0, 0.2));
      expect(item.protein100, closeTo(3.2, 0.05));
      expect(item.carbs100, closeTo(4.8, 0.05));
      expect(item.fat100, closeTo(3.6, 0.05));
      // 0.375g salt / 250ml * 100ml * 400 = 60 mg sodium/100ml
      expect(item.sodiumMg100, closeTo(60.0, 0.5));
      expect(item.fiber100, isNull);
      expect(item.sugars100, isNull);
      expect(item.servings.single.label, '1盒');
      expect(item.servings.single.grams, 250);
    });

    test('每100g和每100ml均优先使用标签直接标明的钠，明确零值保留', () {
      for (final unit in ['g','ml']) {
        final item = NutritionLabelAiService.parseLabel(jsonEncode({
          'basis':'100$unit','name':'测试','kcal':0,'kj':418.4,
          'protein':0,'carbs':0,'fat':0,'sodium_mg':12,'salt_g':1,
        }));
        expect(item.baseUnit, unit);
        expect(item.sodiumMg100, 12);
        expect(item.kcal100, 0);
        expect(item.sugars100, isNull);
      }
    });

    test('每份基准缺少每份克数时抛出明确中文异常', () {
      expect(
        () => NutritionLabelAiService.parseLabel('''
        {
          "name": "神秘零食",
          "base_unit": "g",
          "basis": "serving",
          "kcal": 100,
          "protein": 2,
          "carbs": 10,
          "fat": 5
        }
        '''),
        throwsA(
          isA<NutritionLabelAiException>().having(
            (e) => e.message,
            'message',
            contains('缺少每份克数或毫升数'),
          ),
        ),
      );
    });
  });
}
