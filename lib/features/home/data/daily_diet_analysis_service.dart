import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_activity_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_usecase.dart';
import 'package:opennutritracker/core/utils/ai_credential_storage.dart';
import 'package:opennutritracker/core/utils/ai_model_catalogue.dart';
import 'package:opennutritracker/core/utils/calc/dri_reference.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/diary/presentation/widgets/daily_nutrient_panel.dart';

class DailyDietSnapshot {
  final double totalKcalDaily;
  final double totalKcalLeft;
  final double totalKcalSupplied;
  final double totalKcalBurned;
  final double carbsIntake;
  final double carbsGoal;
  final double fatIntake;
  final double fatGoal;
  final double proteinIntake;
  final double proteinGoal;
  final int waterMlToday;
  final int waterGoalMl;
  final List<IntakeEntity> breakfast;
  final List<IntakeEntity> lunch;
  final List<IntakeEntity> dinner;
  final List<IntakeEntity> snack;
  final List<UserActivityEntity> activities;

  /// 以下字段用于 WebDAV / 轻数云端同步快照（跨设备 JSON 还原，不依赖 Hive 实体）。
  final Map<String, List<String>>? syncedMealGroups;
  final List<String>? syncedActivities;
  final List<Map<String, dynamic>>? syncedMicronutrients;
  final List<Map<String, dynamic>>? syncedActiveSupplements;
  final String? displayName;
  final String? dateKey;
  final String? updatedAtIso;

  const DailyDietSnapshot({
    required this.totalKcalDaily,
    required this.totalKcalLeft,
    required this.totalKcalSupplied,
    required this.totalKcalBurned,
    required this.carbsIntake,
    required this.carbsGoal,
    required this.fatIntake,
    required this.fatGoal,
    required this.proteinIntake,
    required this.proteinGoal,
    required this.waterMlToday,
    required this.waterGoalMl,
    this.breakfast = const [],
    this.lunch = const [],
    this.dinner = const [],
    this.snack = const [],
    this.activities = const [],
    this.syncedMealGroups,
    this.syncedActivities,
    this.syncedMicronutrients,
    this.syncedActiveSupplements,
    this.displayName,
    this.dateKey,
    this.updatedAtIso,
  });

  int get totalMealCount {
    if (syncedMealGroups != null) {
      return syncedMealGroups!.values.fold<int>(0, (a, b) => a + b.length);
    }
    return breakfast.length + lunch.length + dinner.length + snack.length;
  }

  int get totalActivityCount => syncedActivities?.length ?? activities.length;

  Map<String, List<String>> get mealGroupsForDisplay {
    if (syncedMealGroups != null) return syncedMealGroups!;
    List<String> fmt(List<IntakeEntity> list) => list.map((e) {
          final name = e.meal.name?.trim() ?? '未知食物';
          final amt = e.amount == e.amount.roundToDouble()
              ? e.amount.round().toString()
              : e.amount.toStringAsFixed(1);
          return '$name $amt${e.unit}（${e.totalKcal.round()}千卡，蛋白${e.totalProteinsGram.toStringAsFixed(1)}g）';
        }).toList();
    return {
      '早餐': fmt(breakfast),
      '午餐': fmt(lunch),
      '晚餐': fmt(dinner),
      '加餐': fmt(snack),
    };
  }

  List<String> get activityLinesForDisplay {
    if (syncedActivities != null) return syncedActivities!;
    return activities
        .map(
          (a) =>
              '${a.physicalActivityEntity.specificActivity}（消耗${a.effectiveBurnedKcal.round()}千卡）',
        )
        .toList();
  }

  Map<String, dynamic> toSyncJson({String? ownerDisplayName}) {
    final now = DateTime.now();
    final todayKey =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    return {
      'version': 1,
      'displayName': ownerDisplayName ?? displayName ?? '',
      'dateKey': dateKey ?? todayKey,
      'updatedAtIso': now.toIso8601String(),
      'totalKcalDaily': totalKcalDaily,
      'totalKcalLeft': totalKcalLeft,
      'totalKcalSupplied': totalKcalSupplied,
      'totalKcalBurned': totalKcalBurned,
      'carbsIntake': carbsIntake,
      'carbsGoal': carbsGoal,
      'fatIntake': fatIntake,
      'fatGoal': fatGoal,
      'proteinIntake': proteinIntake,
      'proteinGoal': proteinGoal,
      'waterMlToday': waterMlToday,
      'waterGoalMl': waterGoalMl,
      'meals': mealGroupsForDisplay,
      'activities': activityLinesForDisplay,
      if (syncedMicronutrients != null) 'micronutrients': syncedMicronutrients,
      if (syncedActiveSupplements != null)
        'activeSupplements': syncedActiveSupplements,
    };
  }

  static Future<UserEntity?> _tryLoadUser() async {
    try {
      return await locator<GetUserUsecase>().getUserData();
    } catch (_) {
      return null;
    }
  }

  static List<({
    String key,
    String label,
    double val,
    double ref,
    double? ul,
    String unit,
    bool isLimit,
  })> _buildCnMicroDefs(NutrientPanelTotals totals, UserEntity? user) {
    double cnRef(String key, double fallback) =>
        DailyNutrientPanel.defaultReferenceFor(
          key,
          user,
          fallback,
          standard: DriStandard.cn2023,
        );
    double? cnUl(String key) =>
        getUpperLimitFor(key, standard: DriStandard.cn2023);

    return [
      (key: NutrientPanelKeys.fiber, label: '膳食纤维', val: totals.fiberG, ref: cnRef(NutrientPanelKeys.fiber, 25.0), ul: null, unit: 'g', isLimit: false),
      (key: NutrientPanelKeys.sodium, label: '钠', val: totals.sodiumMg, ref: cnRef(NutrientPanelKeys.sodium, 2000.0), ul: null, unit: 'mg', isLimit: true),
      (key: NutrientPanelKeys.saturatedFat, label: '饱和脂肪', val: totals.saturatedFatG, ref: DailyNutrientPanel.defaultSaturatedFatRefG, ul: null, unit: 'g', isLimit: true),
      (key: NutrientPanelKeys.sugar, label: '糖', val: totals.sugarG, ref: DailyNutrientPanel.defaultSugarRefG, ul: null, unit: 'g', isLimit: true),
      (key: NutrientPanelKeys.calcium, label: '钙', val: totals.calciumMg, ref: cnRef(NutrientPanelKeys.calcium, 800.0), ul: cnUl(NutrientPanelKeys.calcium), unit: 'mg', isLimit: false),
      (key: NutrientPanelKeys.iron, label: '铁', val: totals.ironMg, ref: cnRef(NutrientPanelKeys.iron, 12.0), ul: cnUl(NutrientPanelKeys.iron), unit: 'mg', isLimit: false),
      (key: NutrientPanelKeys.zinc, label: '锌', val: totals.zincMg, ref: cnRef(NutrientPanelKeys.zinc, 12.5), ul: cnUl(NutrientPanelKeys.zinc), unit: 'mg', isLimit: false),
      (key: NutrientPanelKeys.potassium, label: '钾', val: totals.potassiumMg, ref: cnRef(NutrientPanelKeys.potassium, 2000.0), ul: null, unit: 'mg', isLimit: false),
      (key: NutrientPanelKeys.magnesium, label: '镁', val: totals.magnesiumMg, ref: cnRef(NutrientPanelKeys.magnesium, 330.0), ul: null, unit: 'mg', isLimit: false),
      (key: NutrientPanelKeys.vitaminC, label: '维生素C', val: totals.vitaminCMg, ref: cnRef(NutrientPanelKeys.vitaminC, 100.0), ul: cnUl(NutrientPanelKeys.vitaminC), unit: 'mg', isLimit: false),
      (key: NutrientPanelKeys.vitaminD, label: '维生素D', val: totals.vitaminDMcg, ref: cnRef(NutrientPanelKeys.vitaminD, 10.0), ul: cnUl(NutrientPanelKeys.vitaminD), unit: 'µg', isLimit: false),
      (key: NutrientPanelKeys.vitaminB12, label: '维生素B12', val: totals.vitaminB12Mcg, ref: cnRef(NutrientPanelKeys.vitaminB12, 2.4), ul: null, unit: 'µg', isLimit: false),
    ];
  }

  static Future<List<IntakeEntity>> _tryLoadLastSevenDaysIntakes() async {
    try {
      final getIntake = locator<GetIntakeUsecase>();
      int offsetH = 0;
      int offsetM = 0;
      try {
        final cfg = await locator<GetConfigUsecase>().getConfig();
        offsetH = cfg.dayStartOffsetHours;
        offsetM = cfg.dayStartOffsetMinutes;
      } catch (_) {}
      final now = DateTime.now();
      final futures = <Future<List<IntakeEntity>>>[];
      for (int d = 0; d < 7; d++) {
        final day = DateTime(now.year, now.month, now.day)
            .subtract(Duration(days: d));
        futures.add(getIntake.getBreakfastIntakeByDay(day, dayStartOffsetHours: offsetH, dayStartOffsetMinutes: offsetM));
        futures.add(getIntake.getLunchIntakeByDay(day, dayStartOffsetHours: offsetH, dayStartOffsetMinutes: offsetM));
        futures.add(getIntake.getDinnerIntakeByDay(day, dayStartOffsetHours: offsetH, dayStartOffsetMinutes: offsetM));
        futures.add(getIntake.getSnackIntakeByDay(day, dayStartOffsetHours: offsetH, dayStartOffsetMinutes: offsetM));
      }
      final lists = await Future.wait(futures);
      return [for (final l in lists) ...l];
    } catch (_) {
      return const [];
    }
  }

  static List<Map<String, dynamic>> _serializeMicros(
    NutrientPanelTotals totals,
    UserEntity? user,
  ) {
    final defs = _buildCnMicroDefs(totals, user);
    final list = <Map<String, dynamic>>[];
    for (final m in defs) {
      if (m.val <= 0) continue;
      final sources = totals.contributorsByKey[m.key] ?? const [];
      final covered = totals.coveredMealCountByKey[m.key] ?? 0;
      final total = totals.totalMealCount;
      final exceedsUl = m.ul != null && m.ul! > 0 && m.val > m.ul!;
      list.add({
        'key': m.key,
        'label': m.label,
        'value': double.parse(m.val.toStringAsFixed(2)),
        'reference': m.ref,
        if (m.ul != null) 'ul': m.ul,
        'exceedsUl': exceedsUl,
        'unit': m.unit,
        'isLimit': m.isLimit,
        'coveredMeals': covered,
        'totalMeals': total,
        'isLowerBound': total > 0 && covered < total,
        'sources': sources
            .map((c) => {
                  'name': c.name,
                  'amount': double.parse(c.amount.toStringAsFixed(2)),
                })
            .toList(),
      });
    }
    return list;
  }

  /// 构造包含「今日微量元素汇总（中国 DRIs 2023 + UL 红线 + 逐项覆盖度）」「7日均值」与
  /// 「今日补剂活性成分」的完整云端同步 JSON。
  Future<Map<String, dynamic>> toSyncJsonWithMicronutrients({
    String? ownerDisplayName,
  }) async {
    final base = toSyncJson(ownerDisplayName: ownerDisplayName);
    final allIntakes = [...breakfast, ...lunch, ...dinner, ...snack];
    if (allIntakes.isEmpty) {
      base['micronutrients'] = syncedMicronutrients ?? const [];
      base['activeSupplements'] = syncedActiveSupplements ?? const [];
      return base;
    }

    final user = await _tryLoadUser();
    final fallbacks = await DailyNutrientPanel.loadCustomFallbackMaps();
    final activeItems = await DailyNutrientPanel.loadActiveIngredientMaps();
    final totals = NutrientPanelTotals.fromIntakes(
      allIntakes,
      fallbackByCode: fallbacks.byCode,
      fallbackByName: fallbacks.byName,
      activeItemByCode: activeItems.byCode,
      activeItemByName: activeItems.byName,
    );

    final supList = <Map<String, dynamic>>[];
    for (final sup in totals.activeSupplements) {
      if (sup.amount <= 0) continue;
      supList.add({
        'name': sup.name,
        'value': double.parse(sup.amount.toStringAsFixed(2)),
        'reference': sup.reference,
        'unit': sup.unit,
        'isLimit': sup.isLimit,
        'sources': sup.contributors
            .map((c) => {
                  'name': c.name,
                  'amount': double.parse(c.amount.toStringAsFixed(2)),
                })
            .toList(),
      });
    }

    base['driStandard'] = 'CN_DRIs_2023';
    base['micronutrients'] = _serializeMicros(totals, user);
    base['activeSupplements'] = supList;
    base['annotatedMealCount'] = totals.annotatedMealCount;
    base['totalMealCount'] = totals.totalMealCount;

    final weekIntakes = await _tryLoadLastSevenDaysIntakes();
    if (weekIntakes.isNotEmpty) {
      final weeklyTotals = NutrientPanelTotals.fromIntakes(
        weekIntakes,
        weekly: true,
        fallbackByCode: fallbacks.byCode,
        fallbackByName: fallbacks.byName,
        activeItemByCode: activeItems.byCode,
        activeItemByName: activeItems.byName,
      );
      base['weeklyMicronutrients'] = _serializeMicros(weeklyTotals, user);
    }
    return base;
  }

  factory DailyDietSnapshot.fromSyncJson(Map<String, dynamic> map) {
    double d(String k) => (map[k] as num?)?.toDouble() ?? 0.0;
    int i(String k) => (map[k] as num?)?.round() ?? 0;

    final meals = <String, List<String>>{};
    final rawMeals = map['meals'];
    if (rawMeals is Map) {
      for (final entry in rawMeals.entries) {
        final key = entry.key.toString();
        final list = entry.value is List
            ? (entry.value as List)
                .map((e) => e?.toString().trim() ?? '')
                .where((s) => s.isNotEmpty)
                .toList()
            : <String>[];
        meals[key] = list;
      }
    }

    final acts = <String>[];
    if (map['activities'] is List) {
      for (final a in map['activities'] as List) {
        final s = a?.toString().trim() ?? '';
        if (s.isNotEmpty) acts.add(s);
      }
    }

    final syncedMicros = <Map<String, dynamic>>[];
    if (map['micronutrients'] is List) {
      for (final item in map['micronutrients'] as List) {
        if (item is Map<String, dynamic>) syncedMicros.add(item);
      }
    }

    final syncedSups = <Map<String, dynamic>>[];
    if (map['activeSupplements'] is List) {
      for (final item in map['activeSupplements'] as List) {
        if (item is Map<String, dynamic>) syncedSups.add(item);
      }
    }

    return DailyDietSnapshot(
      totalKcalDaily: d('totalKcalDaily'),
      totalKcalLeft: d('totalKcalLeft'),
      totalKcalSupplied: d('totalKcalSupplied'),
      totalKcalBurned: d('totalKcalBurned'),
      carbsIntake: d('carbsIntake'),
      carbsGoal: d('carbsGoal'),
      fatIntake: d('fatIntake'),
      fatGoal: d('fatGoal'),
      proteinIntake: d('proteinIntake'),
      proteinGoal: d('proteinGoal'),
      waterMlToday: i('waterMlToday'),
      waterGoalMl: i('waterGoalMl'),
      syncedMealGroups: meals,
      syncedActivities: acts,
      syncedMicronutrients: syncedMicros.isEmpty ? null : syncedMicros,
      syncedActiveSupplements: syncedSups.isEmpty ? null : syncedSups,
      displayName: map['displayName']?.toString(),
      dateKey: map['dateKey']?.toString(),
      updatedAtIso: map['updatedAtIso']?.toString(),
    );
  }

  String toPromptSummary({String? subjectName}) {
    final now = DateTime.now();
    final period = now.hour < 10
        ? '上午'
        : now.hour < 14
            ? '中午'
            : now.hour < 18
                ? '下午'
                : '晚上';

    final groups = mealGroupsForDisplay;
    String fmtGroup(String label) {
      final list = groups[label] ?? const [];
      if (list.isEmpty) return '$label：未记录';
      return '$label：${list.join('、')}';
    }

    final actLines = activityLinesForDisplay;
    final actText = actLines.isEmpty ? '暂无运动记录' : actLines.join('、');
    final who = (subjectName != null && subjectName.trim().isNotEmpty)
        ? '分析对象：我的结伴对象（${subjectName.trim()}）\n'
        : '';
    final dateLine = (dateKey != null && dateKey!.isNotEmpty)
        ? '数据日期：$dateKey\n'
        : '';

    return '''
$who$dateLine当前时间：${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}（$period）
热量预算：今日可吃 ${totalKcalDaily.round()} 千卡，已摄入 ${totalKcalSupplied.round()} 千卡，剩余 ${totalKcalLeft.round()} 千卡，运动消耗 ${totalKcalBurned.round()} 千卡
三大营养素：
- 蛋白质：${proteinIntake.round()}g / 目标 ${proteinGoal.round()}g
- 碳水化合物：${carbsIntake.round()}g / 目标 ${carbsGoal.round()}g
- 脂肪：${fatIntake.round()}g / 目标 ${fatGoal.round()}g
饮水：${waterMlToday}ml / 目标 ${waterGoalMl}ml
今日餐食明细：
- ${fmtGroup('早餐')}
- ${fmtGroup('午餐')}
- ${fmtGroup('晚餐')}
- ${fmtGroup('加餐')}
今日运动：$actText
''';
  }
}

class DailyDietAnalysisResult {
  final int score;
  final String headline;
  final List<String> highlights;
  final List<String> gaps;
  final List<String> nextMealAdvice;
  final bool isFromAi;
  final String sourceLabel;

  const DailyDietAnalysisResult({
    required this.score,
    required this.headline,
    required this.highlights,
    required this.gaps,
    required this.nextMealAdvice,
    required this.isFromAi,
    required this.sourceLabel,
  });
}

class DailyDietAiException implements Exception {
  final String message;
  final bool missingConfig;

  const DailyDietAiException(this.message, {this.missingConfig = false});

  @override
  String toString() => message;
}

/// 今日饮食分析服务：优先调用用户已配置的 AI 模型（DeepSeek / OpenAI / Anthropic / 自建等）
/// 给出结构化中文营养点评与下一餐建议；未配置 AI 时提供本地即时评估兜底。
class DailyDietAnalysisService {
  static const _systemPrompt = '''
你是一位务实、贴心的中文注册营养师与运动饮食顾问。
请根据用户今日的饮食记录、热量剩余、三大营养素（蛋白质/碳水/脂肪）、已记录微量元素（膳食纤维/钠/饱和脂肪/糖/钙/铁/锌/钾/镁/维生素C/维生素D/维生素B12）、补剂活性成分（如肌酸/Omega-3/咖啡因等）、饮水与运动情况，输出简洁、可执行、符合中国日常饮食习惯的点评。
若数据标注了「分析对象：我的结伴对象」，请在点评与下一餐建议里兼顾伴侣关心视角（例如我可以顺手帮她准备/点什么、提醒她补水或补蛋白）。
严格只输出一段合法的 JSON（不要任何 markdown 之外的多余解释）：
{
  "score": 82,
  "headline": "一句话总结今天整体吃得怎么样（20-36字，温和客观有重点）",
  "highlights": ["做得不错的地方1（简短具体）", "做得不错的地方2"],
  "gaps": ["需要注意或欠缺的地方1（如蛋白缺口/高钠或高糖/纤维偏低/喝水少/微量元素缺口）", "需要注意的地方2"],
  "next_meal_advice": ["结合当前时间、剩余热量与微量元素缺口的具体下一餐或补给建议1（给出真实常见中式食物与大概份量）", "具体建议2"]
}
要求：
1. score 为 0-100 整数；若今天还没记录任何餐食，score 给 60 左右并给出开餐建议。
2. 若提供了「今日已记录微量元素」或「今日补剂与活性成分」，请结合高钠/高糖/高饱和脂肪、膳食纤维、维C/维D/钙/铁/锌/镁以及肌酸/Omega-3/咖啡因上限等实际有数值的项目做精准点评；未列出或未标注的微量元素可能只是普通家常菜未记录，切勿武断判为严重缺乏。
3. 每条建议控制在 18-45 字，直接讲重点，不要空泛说教。
4. highlights、gaps、next_meal_advice 各给 2-3 条。
''';

  static Future<String> _buildMicronutrientPromptSection(
    DailyDietSnapshot snapshot,
  ) async {
    final allIntakes = [
      ...snapshot.breakfast,
      ...snapshot.lunch,
      ...snapshot.dinner,
      ...snapshot.snack,
    ];
    if (allIntakes.isEmpty) {
      // 结伴云端快照场景：直接复用已同步过来的微量元素与补剂汇总
      final syncedM = snapshot.syncedMicronutrients ?? const [];
      final syncedS = snapshot.syncedActiveSupplements ?? const [];
      if (syncedM.isEmpty && syncedS.isEmpty) return '';
      String fmtSynced(num v, String unit) =>
          '${v.toDouble().toStringAsFixed(v >= 10 ? 0 : 1)}$unit';
      final buf = StringBuffer();
      if (syncedM.isNotEmpty) {
        final lines = syncedM.map((m) {
          final label = (m['label'] ?? m['key'] ?? '微量元素').toString();
          final unit = (m['unit'] ?? '').toString();
          final val = (m['value'] as num?) ?? 0;
          final ref = m['reference'] as num?;
          final refPrefix = m['isLimit'] == true ? '上限' : '参考';
          final refStr = ref != null ? ' / $refPrefix ${fmtSynced(ref, unit)}' : '';
          return '- $label：${fmtSynced(val, unit)}$refStr';
        }).join('\n');
        buf.write('\n今日已记录微量元素：\n$lines\n');
      }
      if (syncedS.isNotEmpty) {
        final supLines = syncedS.map((s) {
          final name = (s['name'] ?? '补剂').toString();
          final unit = (s['unit'] ?? '').toString();
          final val = (s['value'] as num?) ?? 0;
          final ref = s['reference'] as num?;
          final refPrefix = s['isLimit'] == true ? '上限' : '参考';
          final refStr = (ref != null && ref > 0)
              ? ' / $refPrefix ${fmtSynced(ref, unit)}'
              : '';
          return '- $name：${fmtSynced(val, unit)}$refStr';
        }).join('\n');
        buf.write('\n今日补剂与活性成分：\n$supLines\n');
      }
      return buf.toString();
    }
    final user = await DailyDietSnapshot._tryLoadUser();
    final fallbacks = await DailyNutrientPanel.loadCustomFallbackMaps();
    final activeItems = await DailyNutrientPanel.loadActiveIngredientMaps();
    final totals = NutrientPanelTotals.fromIntakes(
      allIntakes,
      fallbackByCode: fallbacks.byCode,
      fallbackByName: fallbacks.byName,
      activeItemByCode: activeItems.byCode,
      activeItemByName: activeItems.byName,
    );

    String fmtVal(double v, String unit) =>
        '${v.toStringAsFixed(v >= 10 ? 0 : 1)}$unit';

    final items = DailyDietSnapshot._buildCnMicroDefs(totals, user);

    final lines = <String>[];
    for (final item in items) {
      if (item.val <= 0) continue;
      final refPrefix = item.isLimit ? '上限' : '中国DRIs参考';
      final covered = totals.coveredMealCountByKey[item.key] ?? 0;
      final total = totals.totalMealCount;
      final lowerPrefix = (total > 0 && covered < total) ? '≥' : '';
      final covText = (total > 0 && covered < total)
          ? ' [仅$covered/$total项有数据]'
          : '';
      final ulText = (item.ul != null && item.val > item.ul!)
          ? ' 【已超UL上限 ${fmtVal(item.ul!, item.unit)}】'
          : '';
      final sources = totals.contributorsByKey[item.key];
      final sourceText = (sources != null && sources.isNotEmpty)
          ? '（主要来源：${sources.map((c) => '${c.name} ${fmtVal(c.amount, item.unit)}').join('、')}）'
          : '';
      lines.add(
        '- ${item.label}：$lowerPrefix${fmtVal(item.val, item.unit)} / $refPrefix ${fmtVal(item.ref, item.unit)}$ulText$covText$sourceText',
      );
    }

    final supLines = <String>[];
    for (final sup in totals.activeSupplements) {
      if (sup.amount <= 0) continue;
      final refText = (sup.reference != null && sup.reference! > 0)
          ? ' / ${sup.isLimit ? '上限' : '参考'} ${fmtVal(sup.reference!, sup.unit)}'
          : '';
      final sourceText = sup.contributors.isNotEmpty
          ? '（来源：${sup.contributors.map((c) => '${c.name} ${fmtVal(c.amount, sup.unit)}').join('、')}）'
          : '';
      supLines.add(
        '- ${sup.name}：${fmtVal(sup.amount, sup.unit)}$refText$sourceText',
      );
    }

    final buf = StringBuffer();
    if (lines.isNotEmpty) {
      buf.write(
        '\n今日已记录微量元素（已匹配 ${totals.annotatedMealCount}/${totals.totalMealCount} 项餐食，未列出项代表暂未标注）：\n${lines.join('\n')}\n',
      );
    }
    if (supLines.isNotEmpty) {
      buf.write('\n今日补剂与活性成分：\n${supLines.join('\n')}\n');
    }
    return buf.toString();
  }

  static Future<DailyDietAnalysisResult> analyzeWithAi(
    DailyDietSnapshot snapshot, {
    String? subjectName,
  }) async {
    final storage = locator<AiCredentialStorage>();
    final selection = await storage.readSelection();
    if (selection == null) {
      throw const DailyDietAiException(
        '尚未配置 AI 引擎，前往「我的 → AI 识餐引擎」填入 Key 即可开启深度点评',
        missingConfig: true,
      );
    }
    if (selection.provider != AiProvider.ownServer &&
        (selection.apiKey == null || selection.apiKey!.trim().isEmpty)) {
      throw const DailyDietAiException(
        '当前 AI 引擎未填写 API Key，配置后即可获得个性化饮食分析',
        missingConfig: true,
      );
    }

    final resolvedModel =
        AiModelCatalogue.resolve(selection.provider, selection.modelId);
    final modelId = resolvedModel?.id ?? selection.modelId;
    if (modelId == null || modelId.isEmpty) {
      throw const DailyDietAiException(
        '未找到可用的 AI 模型，请检查 AI 设置',
        missingConfig: true,
      );
    }

    final targetDesc = (subjectName != null && subjectName.trim().isNotEmpty)
        ? '我对象（${subjectName.trim()}）今天'
        : '我今天';
    final microSection = await _buildMicronutrientPromptSection(snapshot);
    final userPrompt =
        '请分析$targetDesc的饮食数据并按 JSON 格式返回：\n\n${snapshot.toPromptSummary(subjectName: subjectName)}$microSection';
    final raw = selection.provider == AiProvider.anthropic
        ? await _callAnthropic(selection, modelId, userPrompt)
        : await _callOpenAiCompatible(selection, modelId, userPrompt);

    final providerLabel = switch (selection.provider) {
      AiProvider.deepseek => 'DeepSeek 营养分析',
      AiProvider.openai => 'OpenAI 营养分析',
      AiProvider.anthropic => 'Claude 营养分析',
      AiProvider.openrouter => 'OpenRouter 营养分析',
      AiProvider.ownServer => '自建 AI 营养分析',
    };

    return _parseAiJson(raw, providerLabel);
  }

  static DailyDietAnalysisResult buildLocalFallback(
    DailyDietSnapshot s, {
    String? subjectName,
  }) {
    final who = (subjectName != null && subjectName.trim().isNotEmpty)
        ? subjectName.trim()
        : '今天';
    final highlights = <String>[];
    final gaps = <String>[];
    final advice = <String>[];

    final kcalRatio =
        s.totalKcalDaily <= 0 ? 0.0 : s.totalKcalSupplied / s.totalKcalDaily;
    final proteinRatio =
        s.proteinGoal <= 0 ? 0.0 : s.proteinIntake / s.proteinGoal;
    final carbsRatio = s.carbsGoal <= 0 ? 0.0 : s.carbsIntake / s.carbsGoal;
    final fatRatio = s.fatGoal <= 0 ? 0.0 : s.fatIntake / s.fatGoal;
    final waterRatio =
        s.waterGoalMl <= 0 ? 0.0 : s.waterMlToday / s.waterGoalMl;

    int score = 78;

    if (s.totalMealCount == 0) {
      return DailyDietAnalysisResult(
        score: 60,
        headline: '$who还没有饮食记录，先从一顿优质蛋白加复合碳水开始吧',
        highlights: const ['今日热量预算充足，可以按节奏稳步安排三餐'],
        gaps: [
          if (waterRatio < 0.3)
            '当前饮水 ${s.waterMlToday}ml，记得先喝一杯温水唤醒代谢'
          else
            '目前饮水进度不错，别忘了同步记录第一餐',
        ],
        nextMealAdvice: [
          '推荐组合：2 个水煮蛋 + 1 盒无糖豆浆/牛奶 + 1 个全麦包或燕麦，约 400 千卡',
          '今日蛋白质目标 ${s.proteinGoal.round()}g，建议平均分摊到三餐每餐 25–35g',
        ],
        isFromAi: false,
        sourceLabel: '本地即时评估',
      );
    }

    if (s.totalKcalLeft >= 0 && kcalRatio >= 0.4 && kcalRatio <= 1.05) {
      highlights.add(
        '热量节奏控制平稳，已摄入 ${s.totalKcalSupplied.round()} 千卡，剩余 ${s.totalKcalLeft.round()} 千卡',
      );
      score += 6;
    } else if (s.totalKcalLeft < 0) {
      gaps.add('今日热量已超出预算 ${s.totalKcalLeft.abs().round()} 千卡，晚间尽量清淡收口');
      score -= 10;
    }

    if (proteinRatio >= 0.75) {
      highlights.add(
        '蛋白质摄入扎实（${s.proteinIntake.round()}g / ${s.proteinGoal.round()}g），有助于维持肌肉与饱腹感',
      );
      score += 6;
    } else {
      final proteinGap = (s.proteinGoal - s.proteinIntake).clamp(0, 300).round();
      gaps.add('蛋白质还差约 ${proteinGap}g 达标，当前完成 ${(proteinRatio * 100).round()}%');
      score -= 4;
    }

    if (fatRatio > 1.05) {
      gaps.add('脂肪已达目标的 ${(fatRatio * 100).round()}%，下一餐减少油炸、坚果和浓酱');
      score -= 6;
    } else if (fatRatio >= 0.35 && fatRatio <= 0.95) {
      highlights.add('脂肪比例克制，没有明显油腻负担');
    }

    if (waterRatio >= 0.75) {
      highlights.add('饮水达标度很好（${s.waterMlToday}ml / ${s.waterGoalMl}ml）');
      score += 4;
    } else {
      final waterGap = (s.waterGoalMl - s.waterMlToday).clamp(0, 5000);
      gaps.add('今日饮水还差 ${waterGap}ml，分次小口补水更舒服');
    }

    if (s.totalKcalBurned > 0) {
      highlights.add('已完成运动消耗 ${s.totalKcalBurned.round()} 千卡，代谢状态很赞');
      score += 4;
    }

    if (highlights.isEmpty) {
      highlights.add('已坚持记录 ${s.totalMealCount} 条饮食数据，持续记录就是最好的掌控');
    }
    if (gaps.isEmpty) {
      gaps.add('三大营养素整体均衡，注意搭配足量深色绿叶蔬菜补充膳食纤维');
    }

    final remKcal = s.totalKcalLeft.round();
    final proteinGap = (s.proteinGoal - s.proteinIntake).clamp(0, 300).round();
    if (remKcal <= 0) {
      advice.add('热量已满额，若饿了优先选黄瓜、圣女果或无糖茶，避免额外高油碳水');
      advice.add('晚饭后可轻松散步 20–30 分钟帮助消化并平稳血糖');
    } else if (proteinGap >= 25 && remKcal >= 300) {
      advice.add(
        '还剩 $remKcal 千卡与约 ${proteinGap}g 蛋白空间：建议选 150g 鸡胸/瘦牛肉/虾仁 + 200g 清炒时蔬 + 半拳杂粮饭',
      );
      if (carbsRatio < 0.6) {
        advice.add('碳水还有余量，可搭配 1 根玉米或 150g 红薯提升饱腹感');
      }
    } else if (remKcal < 300) {
      advice.add(
        '剩余 $remKcal 千卡适合轻加餐：1 杯无糖希腊酸奶 / 1 勺乳清蛋白 / 2 个鸡蛋白都很合适',
      );
    } else {
      advice.add(
        '剩余 $remKcal 千卡：推荐一份均衡正餐（1 掌心优质蛋白 + 2 拳蔬菜 + 1 拳主食）',
      );
    }

    final clampedScore = score.clamp(45, 96);
    final headline = s.totalKcalLeft < 0
        ? '$who热量略有超标，晚间以高蛋白轻蔬菜收尾更稳妥'
        : proteinRatio >= 0.8
            ? '$who营养结构不错，热量与蛋白质节奏都在轨道上'
            : '$who热量控制平稳，下一餐重点补足优质蛋白质就更均衡了';

    return DailyDietAnalysisResult(
      score: clampedScore,
      headline: headline,
      highlights: highlights.take(3).toList(),
      gaps: gaps.take(3).toList(),
      nextMealAdvice: advice.take(3).toList(),
      isFromAi: false,
      sourceLabel: '本地即时评估',
    );
  }

  static Future<String> _callOpenAiCompatible(
    AiSelection selection,
    String modelId,
    String userPrompt,
  ) async {
    final uri = switch (selection.provider) {
      AiProvider.deepseek =>
        Uri.parse('https://api.deepseek.com/v1/chat/completions'),
      AiProvider.openai =>
        Uri.parse('https://api.openai.com/v1/chat/completions'),
      AiProvider.openrouter =>
        Uri.parse('https://openrouter.ai/api/v1/chat/completions'),
      AiProvider.ownServer => Uri.parse(selection.endpoint ?? ''),
      AiProvider.anthropic => throw StateError('handled separately'),
    };

    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (selection.apiKey != null && selection.apiKey!.trim().isNotEmpty)
        'Authorization': 'Bearer ${selection.apiKey!.trim()}',
    };

    final body = jsonEncode({
      'model': modelId,
      'temperature': 0.4,
      'messages': [
        {'role': 'system', 'content': _systemPrompt},
        {'role': 'user', 'content': userPrompt},
      ],
    });

    final resp = await http
        .post(uri, headers: headers, body: body)
        .timeout(const Duration(seconds: 35));

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw DailyDietAiException(
        'AI 分析请求失败（HTTP ${resp.statusCode}），请检查 API Key 或网络',
      );
    }

    final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
    final content = decoded['choices']?[0]?['message']?['content'];
    if (content is String && content.trim().isNotEmpty) {
      return content;
    }
    throw const DailyDietAiException('AI 未返回有效内容，请稍后重试');
  }

  static Future<String> _callAnthropic(
    AiSelection selection,
    String modelId,
    String userPrompt,
  ) async {
    final uri = Uri.parse('https://api.anthropic.com/v1/messages');
    final resp = await http
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'x-api-key': selection.apiKey!.trim(),
            'anthropic-version': '2023-06-01',
          },
          body: jsonEncode({
            'model': modelId,
            'max_tokens': 1024,
            'system': _systemPrompt,
            'messages': [
              {'role': 'user', 'content': userPrompt},
            ],
          }),
        )
        .timeout(const Duration(seconds: 35));

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw DailyDietAiException(
        'AI 分析请求失败（HTTP ${resp.statusCode}），请检查 API Key 或网络',
      );
    }

    final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
    final list = decoded['content'];
    if (list is List && list.isNotEmpty) {
      final text = list.first['text'];
      if (text is String && text.trim().isNotEmpty) return text;
    }
    throw const DailyDietAiException('AI 未返回有效内容，请稍后重试');
  }

  static DailyDietAnalysisResult _parseAiJson(
    String raw,
    String providerLabel,
  ) {
    final cleaned = raw.trim();
    final start = cleaned.indexOf('{');
    final end = cleaned.lastIndexOf('}');
    if (start == -1 || end <= start) {
      throw const DailyDietAiException('无法解析 AI 返回内容，请点击重新分析');
    }

    final map =
        jsonDecode(cleaned.substring(start, end + 1)) as Map<String, dynamic>;

    List<String> strList(dynamic v) {
      if (v is! List) return const [];
      return v
          .map((e) => e?.toString().trim() ?? '')
          .where((s) => s.isNotEmpty)
          .toList();
    }

    final rawScore = map['score'];
    final score = rawScore is num
        ? rawScore.round().clamp(0, 100)
        : (int.tryParse('$rawScore') ?? 80).clamp(0, 100);

    final headline = (map['headline'] ?? '今日饮食结构已分析完成').toString().trim();
    return DailyDietAnalysisResult(
      score: score,
      headline: headline.isEmpty ? '今日饮食结构已分析完成' : headline,
      highlights: strList(map['highlights']),
      gaps: strList(map['gaps']),
      nextMealAdvice: strList(map['next_meal_advice']),
      isFromAi: true,
      sourceLabel: providerLabel,
    );
  }
}
