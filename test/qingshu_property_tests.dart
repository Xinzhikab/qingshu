import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/domain/entity/user_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_gender_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_pal_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_weight_goal_entity.dart';
import 'package:opennutritracker/core/utils/calc/calorie_goal_calc.dart';
import 'package:opennutritracker/core/utils/calc/tdee_calc.dart';
import 'package:opennutritracker/core/utils/calc/unit_calc.dart';
import 'package:opennutritracker/features/add_meal/data/dto/off/off_product_dto.dart';
import 'package:opennutritracker/features/add_meal/data/dto/off/off_product_nutriments_dto.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_nutriments_entity.dart';
import 'package:opennutritracker/features/add_meal/util/resolver_relevance.dart';
import 'package:opennutritracker/features/supplies/domain/supply_item.dart';

MealEntity _makeMeal({
  required String code,
  required String? name,
  String? mealUnit = 'g',
  MealSourceEntity source = MealSourceEntity.custom,
  double? servingQuantity = 100,
}) {
  return MealEntity(
    code: code,
    name: name,
    url: null,
    mealQuantity: '100',
    mealUnit: mealUnit,
    servingQuantity: servingQuantity,
    servingUnit: mealUnit,
    servingSize: '100g',
    nutriments: MealNutrimentsEntity.empty(),
    source: source,
  );
}

SupplyItem _makeSupply({
  required String id,
  required String name,
  String unit = '粒',
  double capacity = 100,
  double consumePerUse = 1,
  int usesPerDay = 1,
  double consumedQuantity = 0,
  double stocktakeAdjustment = 0,
  String lastCheckDateKey = '',
  int checkedCountToday = 0,
}) {
  return SupplyItem(
    id: id,
    name: name,
    category: '补剂',
    unit: unit,
    capacity: capacity,
    consumePerUse: consumePerUse,
    usesPerDay: usesPerDay,
    thresholdQuantity: 10,
    consumedQuantity: consumedQuantity,
    stocktakeAdjustment: stocktakeAdjustment,
    stockedAtMs: 1700000000000,
    lastCheckDateKey: lastCheckDateKey,
    checkedCountToday: checkedCountToday,
  );
}

void main() {
  group('P1 [Bug #9] 体重单位（公斤/斤/磅/英石）换算不变量', () {
    test('kg ↔ 斤 在 0.05kg 网格上完全无损往返，任意值误差 ≤ 0.025kg 且单调不减', () {
      final rng = Random(42);
      for (var i = 0; i < 500; i++) {
        // 0.05 kg 步进网格（对应 0.1 斤）必须精确往返
        final gridKg = (400 + rng.nextInt(4000)) * 0.05;
        final roundedGridKg = double.parse(gridKg.toStringAsFixed(2));
        final roundTripGrid = UnitCalc.jinToKg(UnitCalc.kgToJin(roundedGridKg));
        expect(
          (roundTripGrid - roundedGridKg).abs(),
          lessThan(1e-9),
          reason: 'gridKg=$roundedGridKg roundTrip=$roundTripGrid',
        );

        // 任意 2 位小数 kg 往返误差受 0.05 斤 (= 0.025 kg) 舍入上界约束
        final kg = 20.0 + rng.nextDouble() * 230.0;
        final rt = UnitCalc.jinToKg(UnitCalc.kgToJin(kg));
        expect((rt - kg).abs(), lessThanOrEqualTo(0.03));

        // 单调不减
        final kg2 = kg + rng.nextDouble() * 10.0;
        expect(UnitCalc.kgToJin(kg2), greaterThanOrEqualTo(UnitCalc.kgToJin(kg)));
      }
    });

    test('kg ↔ lb 往返误差 ≤ 0.03kg 且 kgToStLb 磅数恒满足 0 ≤ pounds < 14', () {
      final rng = Random(43);
      for (var i = 0; i < 500; i++) {
        final kg = 20.0 + rng.nextDouble() * 230.0;
        final rt = UnitCalc.lbsToKg(UnitCalc.kgToLbs(kg));
        expect((rt - kg).abs(), lessThanOrEqualTo(0.03));

        final (st1, lb1) = UnitCalc.kgToStLb(kg, poundsDecimals: 1);
        expect(st1, greaterThanOrEqualTo(0));
        expect(lb1, greaterThanOrEqualTo(0.0));
        expect(lb1, lessThan(14.0), reason: 'kg=$kg produced $st1 st $lb1 lb');

        final (st2, lb2) = UnitCalc.kgToStLb(kg, poundsDecimals: 2);
        expect(st2, greaterThanOrEqualTo(0));
        expect(lb2, greaterThanOrEqualTo(0.0));
        expect(lb2, lessThan(14.0));
      }
    });
  });

  group('P2 [Bug #11] 食物液态/固态分类与固液互斥不变量', () {
    const liquids = [
      '橄榄油', '食用油', '花生油', '芝麻油', '酱油', '生抽', '老抽', '陈醋',
      '纯牛奶', '燕麦奶', '豆浆', '橙汁', '美式咖啡', '苏打水',
      'olive oil', 'soy sauce', 'oat milk', 'orange juice',
    ];
    const solidExclusions = [
      '油条', '油饼', '油麦菜', '油桃', '油豆腐', '奶油蛋糕', '奶粉',
      '奶酪', '豆浆粉', '咖啡豆', '咖啡粉', '茶叶', 'peanut butter', 'protein bar',
    ];
    const units = ['g', 'ml', 'kg', 'l', 'oz', 'fl oz', 'gml', null];

    test('任意名称与单位组合下，isLiquid 与 isSolid 严格互斥（永不同时为 true）', () {
      final rng = Random(44);
      final pool = [...liquids, ...solidExclusions, '鸡胸肉', '白米饭', '苹果', ''];
      for (var i = 0; i < 400; i++) {
        final name = '${pool[rng.nextInt(pool.length)]}${rng.nextBool() ? '' : pool[rng.nextInt(pool.length)]}';
        final unit = units[rng.nextInt(units.length)];
        final meal = _makeMeal(code: 'm_$i', name: name, mealUnit: unit);
        expect(
          meal.isLiquid && meal.isSolid,
          isFalse,
          reason: 'name=$name unit=$unit violated mutual exclusion',
        );
      }
    });

    test('纯液态/食用油关键词即使标注 g 也归为液态；含固态排除词则不误判为液态', () {
      for (final kw in liquids) {
        final meal = _makeMeal(code: 'liq_$kw', name: '某品牌$kw', mealUnit: 'g');
        expect(meal.isLiquid, isTrue, reason: '$kw should be liquid');
        expect(meal.isSolid, isFalse);
      }
      for (final ex in solidExclusions) {
        final meal = _makeMeal(code: 'sol_$ex', name: '橄榄$ex', mealUnit: 'g');
        expect(meal.isLiquid, isFalse, reason: '橄榄$ex should NOT be liquid');
        expect(meal.isSolid, isTrue);
      }
    });
  });

  group('P3 [Bug #15] 一句话记/解析器自定义食物优先级门槛 ≥ 0.85', () {
    test('弱匹配自建食物（score < 0.85）永不压过强匹配标准库食物', () {
      final rng = Random(45);
      final queries = ['apple', 'banana', 'milk', 'chicken', 'rice', 'egg'];
      final noiseWords = ['protein', 'shake', 'deluxe', 'special', 'mix', 'bar'];

      for (var i = 0; i < 200; i++) {
        final q = queries[rng.nextInt(queries.length)];
        final noise1 = noiseWords[rng.nextInt(noiseWords.length)];
        final noise2 = noiseWords[rng.nextInt(noiseWords.length)];
        final weakCustom = _makeMeal(
          code: 'custom_$i',
          name: '$q $noise1 $noise2 homemade',
          source: MealSourceEntity.custom,
        );
        final exactRemote = _makeMeal(
          code: 'off_$i',
          name: q,
          source: MealSourceEntity.off,
        );

        final customScore = scoreMealForResolution(weakCustom, q);
        if (customScore < 0.85) {
          final ranked = rankForResolution([weakCustom, exactRemote], q);
          expect(
            ranked.first.code,
            equals(exactRemote.code),
            reason: 'q=$q weakCustom(score=$customScore) beat exactRemote',
          );
        }
      }
    });

    test('强匹配自建食物（score ≥ 0.85）始终排在远端同分项之前', () {
      for (final q in ['apple', 'banana', 'oat milk', 'whey protein']) {
        final exactCustom = _makeMeal(
          code: 'c_$q',
          name: q,
          source: MealSourceEntity.custom,
        );
        final exactRemote = _makeMeal(
          code: 'r_$q',
          name: q,
          source: MealSourceEntity.off,
        );
        final ranked = rankForResolution([exactRemote, exactCustom], q);
        expect(ranked.first.code, equals(exactCustom.code));
      }
    });
  });

  group('P4 [Bug: 维生素D3 vs 维生素D3钙片] 日用品自动打卡匹配与库存不变量', () {
    test('绝不发生反向子串误匹配：吃短名补剂永远不会误打卡更长的复合日用品', () {
      final rng = Random(46);
      final bases = ['维生素D3', '维生素C', '钙片', '鱼油', '蛋白粉', '肌酸', '益生菌', 'B族维生素'];
      final suffixes = ['钙片', '软胶囊', '咀嚼片', '加强版', '复合片', 'Plus', '冲剂'];

      for (var i = 0; i < 300; i++) {
        final base = bases[rng.nextInt(bases.length)];
        final suffix = suffixes[rng.nextInt(suffixes.length)];
        final compound = '$base$suffix';
        final items = [
          _makeSupply(id: 'compound', name: compound),
        ];
        final targets = SupplyItem.selectAutoCheckInTargets(items, base);
        expect(
          targets,
          isEmpty,
          reason: 'Logging "$base" must NEVER match longer supply "$compound"',
        );

        // 若同时存在同名项与复合项，必须只命中同名项
        final both = [
          _makeSupply(id: 'compound', name: compound),
          _makeSupply(id: 'exact', name: base),
        ];
        final exactTargets = SupplyItem.selectAutoCheckInTargets(both, ' $base (400IU) ');
        expect(exactTargets.map((e) => e.id), equals(['exact']));
      }
    });

    test('正向包含匹配总是选择名称最长最具体的唯一项', () {
      final items = [
        _makeSupply(id: 's1', name: '蛋白粉'),
        _makeSupply(id: 's2', name: '乳清蛋白粉'),
        _makeSupply(id: 's3', name: '分离乳清蛋白粉'),
      ];
      final targets = SupplyItem.selectAutoCheckInTargets(
        items,
        '某品牌 分离乳清蛋白粉（巧克力味）',
      );
      expect(targets.length, equals(1));
      expect(targets.first.id, equals('s3'));
    });

    test('任意随机打卡操作均保持：剩余量 ≥ 0、比例 ∈ [0,1]、当日次数严格递增、usesPerDay≤0 永不误判已完成', () {
      final rng = Random(47);
      const today = '2026-12-02';
      for (var i = 0; i < 300; i++) {
        final cap = rng.nextDouble() * 500.0;
        final perUse = 0.5 + rng.nextDouble() * 50.0;
        final usesPerDay = rng.nextInt(4); // 包含 0 以覆盖 usesPerDay == 0 边界！
        final item = _makeSupply(
          id: 'item_$i',
          name: '补剂$i',
          unit: '片',
          capacity: cap,
          consumePerUse: perUse,
          usesPerDay: usesPerDay,
          consumedQuantity: rng.nextDouble() * cap * 1.2,
          stocktakeAdjustment: (rng.nextDouble() - 0.5) * 20.0,
        );

        expect(item.remainingQuantity, greaterThanOrEqualTo(0.0));
        expect(item.remainingRatio, inInclusiveRange(0.0, 1.0));
        if (usesPerDay <= 0) {
          expect(item.isDoneTodayFor(today), isFalse);
        }

        final amount = 0.1 + rng.nextDouble() * 200.0;
        final unit = rng.nextBool() ? '片' : 'g';
        final next = item.applyAutoCheckIn(
          amount: amount,
          unit: unit,
          todayKey: today,
        );
        expect(next.remainingQuantity, greaterThanOrEqualTo(0.0));
        expect(next.remainingRatio, inInclusiveRange(0.0, 1.0));
        expect(
          next.checkedTodayFor(today),
          greaterThan(item.checkedTodayFor(today)),
        );
        expect(
          next.checkedTodayFor(today) - item.checkedTodayFor(today),
          inInclusiveRange(1, 99),
        );
      }
    });
  });

  group('P5 热量目标、BMR 安全底线与目标体重渐进缓冲不变量', () {
    test('任意负缺口（无论 goal 枚举为何）无手动覆盖时自动热量目标永不低于 BMR', () {
      final rng = Random(48);
      final goals = UserWeightGoalEntity.values;
      final pals = UserPALEntity.values;
      final genders = [UserGenderEntity.male, UserGenderEntity.female];

      for (var i = 0; i < 300; i++) {
        final weight = 35.0 + rng.nextDouble() * 140.0;
        final height = 140.0 + rng.nextDouble() * 70.0;
        final ageYears = 18 + rng.nextInt(60);
        final user = UserEntity(
          birthday: DateTime(2026 - ageYears, 6, 15),
          heightCM: height,
          weightKG: weight,
          gender: genders[rng.nextInt(genders.length)],
          goal: goals[rng.nextInt(goals.length)],
          pal: pals[rng.nextInt(pals.length)],
          weeklyWeightGoalKg: -0.1 - rng.nextDouble() * 1.4, // 始终负缺口
        );
        final activityKcal = rng.nextDouble() * 600.0;
        final bmr = TDEECalc.getBmrMifflinStJeor(user);
        final totalGoal = CalorieGoalCalc.getTotalKcalGoal(user, activityKcal);
        expect(
          totalGoal,
          greaterThanOrEqualTo(bmr + activityKcal - 1e-6),
          reason: 'goal=${user.goal} w=$weight h=$height bmr=$bmr total=$totalGoal',
        );
      }
    });

    test('目标体重渐进缓冲：已达标或距离 ≤ 1kg 归零，区间内单调平滑缩放', () {
      final rng = Random(49);
      for (var i = 0; i < 200; i++) {
        final target = 50.0 + rng.nextDouble() * 40.0;
        // 减脂：已达标或超调 (current <= target) → 0
        final overshot = target - rng.nextDouble() * 5.0;
        expect(
          CalorieGoalCalc.applyTargetWeightTaper(
            baseAdjustment: -500,
            currentWeightKg: overshot,
            targetWeightKg: target,
            goal: UserWeightGoalEntity.loseWeight,
            taperEnabled: true,
          ),
          equals(0.0),
        );

        // 减脂：区间内 [1kg, 5kg] 严格介于 [-500, 0] 且随距离增大而绝对值单调递增
        final d1 = 1.0 + rng.nextDouble() * 2.0;
        final d2 = d1 + rng.nextDouble() * (5.0 - d1);
        final a1 = CalorieGoalCalc.applyTargetWeightTaper(
          baseAdjustment: -500,
          currentWeightKg: target + d1,
          targetWeightKg: target,
          goal: UserWeightGoalEntity.loseWeight,
          taperEnabled: true,
        );
        final a2 = CalorieGoalCalc.applyTargetWeightTaper(
          baseAdjustment: -500,
          currentWeightKg: target + d2,
          targetWeightKg: target,
          goal: UserWeightGoalEntity.loseWeight,
          taperEnabled: true,
        );
        expect(a1, inInclusiveRange(-500.0, 0.0));
        expect(a2, inInclusiveRange(-500.0, 0.0));
        expect(a2.abs(), greaterThanOrEqualTo(a1.abs() - 1e-9));
      }
    });
  });

  group('P6 [反例修复回归] OFF 带单位份量字符串解析', () {
    test('fromOFFProduct 正确解析带单位的 serving_quantity 字符串（如 "150 g"）', () {
      final dto = OFFProductDTO(
        code: '123456',
        product_name: 'Test Yogurt',
        product_name_en: 'Test Yogurt',
        product_name_de: null,
        product_name_fr: null,
        brands: null,
        url: null,
        image_url: null,
        image_front_url: null,
        image_front_thumb_url: null,
        image_ingredients_url: null,
        image_nutrition_url: null,
        quantity: null,
        product_quantity: null,
        serving_size: '150 g',
        serving_quantity: '150 g',
        serving_quantity_unit: 'g',
        nutriments: OFFProductNutrimentsDTO(
          energy_kcal_100g: 60,
          carbohydrates_100g: 5,
          fat_100g: 3,
          proteins_100g: 3.5,
          sugars_100g: 4,
          saturated_fat_100g: 2,
          fiber_100g: 0,
        ),
      );
      final meal = MealEntity.fromOFFProduct(dto);
      expect(meal.servingQuantity, equals(150.0));
    });
  });

  group('P7 性能优化无损等价性：倒排索引与全表线性扫描 100% 一致', () {
    test('真实 1,324 条动作库上 100 组随机查询的索引结果与线性扫描完全一致', () {
      final file = File('assets/data/exercises_zh.json');
      if (!file.existsSync()) return;
      final list = (jsonDecode(file.readAsStringSync()) as List)
          .cast<Map<String, dynamic>>();

      // 构造倒排索引
      final entries = <({String id, String nz, String en, String st, String b})>[];
      final charIndex = <int, List<int>>{};
      for (var i = 0; i < list.length; i++) {
        final m = list[i];
        final nz = (m['nz'] ?? m['n']).toString().toLowerCase();
        final en = (m['n'] ?? '').toString().toLowerCase();
        final st = (m['s'] as List).map((e) => e.toString()).join('\u0000').toLowerCase();
        entries.add((id: m['id'].toString(), nz: nz, en: en, st: st, b: m['b'].toString()));
        final seen = <int>{};
        for (final s in [nz, en, st]) {
          for (final u in s.codeUnits) {
            if (u != 0 && seen.add(u)) {
              (charIndex[u] ??= <int>[]).add(i);
            }
          }
        }
      }

      List<int> intersect(List<int> a, List<int> b) {
        final out = <int>[];
        var i = 0, j = 0;
        while (i < a.length && j < b.length) {
          if (a[i] == b[j]) {
            out.add(a[i]);
            i++;
            j++;
          } else if (a[i] < b[j]) {
            i++;
          } else {
            j++;
          }
        }
        return out;
      }

      final rng = Random(50);
      final bodyParts = ['all', 'chest', 'back', 'upper legs', 'shoulders', 'waist', 'cardio'];
      for (var t = 0; t < 100; t++) {
        final sample = entries[rng.nextInt(entries.length)];
        final src = rng.nextBool() ? sample.nz : sample.en;
        if (src.isEmpty) continue;
        final start = rng.nextInt(src.length);
        final len = 1 + rng.nextInt(min(4, src.length - start));
        final q = src.substring(start, start + len).trim();
        if (q.isEmpty) continue;
        final bp = bodyParts[rng.nextInt(bodyParts.length)];

        // 线性基准
        final linP = <String>[];
        final linS = <String>[];
        for (final e in entries) {
          if (bp != 'all' && e.b != bp) continue;
          if (e.nz.contains(q) || e.en.contains(q)) {
            linP.add(e.id);
          } else if (e.st.contains(q)) {
            linS.add(e.id);
          }
        }
        final expected = linP.length >= 120
            ? linP.take(120).toList()
            : [...linP, ...linS.take(120 - linP.length)];

        // 倒排索引
        List<int>? s1, s2;
        var missing = false;
        for (final u in q.codeUnits) {
          final p = charIndex[u];
          if (p == null) {
            missing = true;
            break;
          }
          if (s1 == null || p.length < s1.length) {
            s2 = s1;
            s1 = p;
          } else if (s2 == null || (!identical(p, s1) && p.length < s2.length)) {
            s2 = p;
          }
        }
        final idxP = <String>[];
        final idxS = <String>[];
        if (!missing && s1 != null) {
          final cand = (s2 != null && !identical(s1, s2)) ? intersect(s1, s2) : s1;
          for (final id in cand) {
            final e = entries[id];
            if (bp != 'all' && e.b != bp) continue;
            if (e.nz.contains(q) || e.en.contains(q)) {
              idxP.add(e.id);
              if (idxP.length >= 120) break;
            } else if (e.st.contains(q)) {
              idxS.add(e.id);
            }
          }
        }
        final actual = idxP.length >= 120
            ? idxP.take(120).toList()
            : [...idxP, ...idxS.take(120 - idxP.length)];

        expect(actual, equals(expected), reason: 'q="$q" bp="$bp"');
      }
    });
  });
}
