import 'dart:convert';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_portion_entity.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_nutriments_entity.dart';
import 'package:opennutritracker/features/add_meal/util/meal_relevance_ranker.dart';
import 'package:opennutritracker/features/food_library/data/food_addon_option.dart';
import 'package:opennutritracker/features/food_library/data/food_meal_slot_store.dart';
import 'package:opennutritracker/features/food_library/data/food_photo_store.dart';
import 'package:opennutritracker/features/food_library/data/food_visual_lookup.dart';

/// 食物常用份量选项（如 1勺=30g、1碗=200g、1袋=40g）。
class FoodServingOption {
  final String label;
  final double grams;

  const FoodServingOption({required this.label, required this.grams});

  Map<String, dynamic> toMap() => {'l': label, 'g': grams};

  factory FoodServingOption.fromMap(Map<String, dynamic> map) =>
      FoodServingOption(
        label: (map['l'] ?? '1份').toString(),
        grams: (map['g'] as num?)?.toDouble() ?? 100.0,
      );
}

/// 结构化微量元素解析与按比例放缩工具（兼容千分位逗号与中文前缀如「约1,000mg」）。
class MicroDoseParser {
  static final _numPattern = RegExp(
    r'(\d+(?:,\d+)*(?:\.\d+)?)\s*([a-zA-Zμµ%]+|[\u4e00-\u9fa5]+)?',
  );

  static ({double value, String unit})? parse(String raw) {
    final cleaned = raw.trim();
    final m = _numPattern.firstMatch(cleaned);
    if (m == null) return null;
    final numStr = m.group(1)!.replaceAll(',', '');
    final value = double.tryParse(numStr);
    if (value == null) return null;
    final unit = (m.group(2) ?? '').trim();
    return (value: value, unit: unit);
  }

  static String format(double value, String unit) {
    final v = value < 0 ? 0.0 : value;
    String numText;
    if ((v - v.roundToDouble()).abs() < 0.005) {
      numText = v.round().toString();
    } else if (v >= 10) {
      numText = v.toStringAsFixed(1).replaceFirst(RegExp(r'\.?0+$'), '');
    } else if (v >= 0.1) {
      numText = v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
    } else {
      numText = v.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');
    }
    return unit.isEmpty ? numText : '$numText $unit';
  }

  static String normalize(String raw) {
    final p = parse(raw);
    if (p == null) return raw.trim();
    return format(p.value, p.unit);
  }

  static String scale(String raw, double factor) {
    final p = parse(raw);
    if (p == null) return raw.trim();
    return format(p.value * factor, p.unit);
  }
}

/// 食物库单条模型（统一表示内置《中国食物成分表》、高频中餐、运动补给品与用户详细自建食物）。
class FoodLibraryItem {
  final String id;
  final String name;
  final String category;
  final String? brand;
  final String? barcode;
  final String baseUnit; // 'g' 或 'ml'
  final double kcal100;
  final double protein100;
  final double carbs100;
  final double fat100;
  final double? fiber100;
  final double? sugars100;
  final double? saturatedFat100;
  final double? sodiumMg100;
  final double? potassiumMg100;
  final double? magnesiumMg100;
  final double? calciumMg100;
  final double? ironMg100;
  final double? zincMg100;
  final double? vitaminCMg100;
  final double? vitaminDUg100;
  final double? vitaminB12Ug100;
  final List<FoodServingOption> servings;
  final List<FoodAddonOption> addons; // 可选口味 / 调料包变体（如泡面料包、酱料包、蛋白粉口味）
  final Map<String, String>
  micronutrients; // 补给品微量元素/核心成分（如 维D: 2000 IU, Omega-3: 1000 mg）
  final double? microBaseGrams; // 显式记录 micronutrients 对应的基准克数（不随常用份量改动而漂移）
  final String? timingTag; // 补给品服用时机：练前/练中/练后/随餐/睡前
  final String? notes;
  final bool isUserCustom;
  final bool isCurated;
  final bool isSupplement;

  const FoodLibraryItem({
    required this.id,
    required this.name,
    required this.category,
    this.brand,
    this.barcode,
    this.baseUnit = 'g',
    required this.kcal100,
    required this.protein100,
    required this.carbs100,
    required this.fat100,
    this.fiber100,
    this.sugars100,
    this.saturatedFat100,
    this.sodiumMg100,
    this.potassiumMg100,
    this.magnesiumMg100,
    this.calciumMg100,
    this.ironMg100,
    this.zincMg100,
    this.vitaminCMg100,
    this.vitaminDUg100,
    this.vitaminB12Ug100,
    this.servings = const [],
    this.addons = const [],
    this.micronutrients = const {},
    this.microBaseGrams,
    this.timingTag,
    this.notes,
    this.isUserCustom = false,
    this.isCurated = false,
    this.isSupplement = false,
  });

  FoodLibraryItem copyWith({
    String? id,
    String? name,
    String? category,
    String? brand,
    String? barcode,
    String? baseUnit,
    double? kcal100,
    double? protein100,
    double? carbs100,
    double? fat100,
    double? fiber100,
    double? sugars100,
    double? saturatedFat100,
    double? sodiumMg100,
    double? potassiumMg100,
    double? magnesiumMg100,
    double? calciumMg100,
    double? ironMg100,
    double? zincMg100,
    double? vitaminCMg100,
    double? vitaminDUg100,
    double? vitaminB12Ug100,
    List<FoodServingOption>? servings,
    List<FoodAddonOption>? addons,
    Map<String, String>? micronutrients,
    double? microBaseGrams,
    String? timingTag,
    String? notes,
    bool? isUserCustom,
    bool? isCurated,
    bool? isSupplement,
  }) {
    return FoodLibraryItem(
      id: id ?? this.id,
      name: name ?? this.name,
      category: category ?? this.category,
      brand: brand ?? this.brand,
      barcode: barcode ?? this.barcode,
      baseUnit: baseUnit ?? this.baseUnit,
      kcal100: kcal100 ?? this.kcal100,
      protein100: protein100 ?? this.protein100,
      carbs100: carbs100 ?? this.carbs100,
      fat100: fat100 ?? this.fat100,
      fiber100: fiber100 ?? this.fiber100,
      sugars100: sugars100 ?? this.sugars100,
      saturatedFat100: saturatedFat100 ?? this.saturatedFat100,
      sodiumMg100: sodiumMg100 ?? this.sodiumMg100,
      potassiumMg100: potassiumMg100 ?? this.potassiumMg100,
      magnesiumMg100: magnesiumMg100 ?? this.magnesiumMg100,
      calciumMg100: calciumMg100 ?? this.calciumMg100,
      ironMg100: ironMg100 ?? this.ironMg100,
      zincMg100: zincMg100 ?? this.zincMg100,
      vitaminCMg100: vitaminCMg100 ?? this.vitaminCMg100,
      vitaminDUg100: vitaminDUg100 ?? this.vitaminDUg100,
      vitaminB12Ug100: vitaminB12Ug100 ?? this.vitaminB12Ug100,
      servings: servings ?? this.servings,
      addons: addons ?? this.addons,
      micronutrients: micronutrients ?? this.micronutrients,
      microBaseGrams: microBaseGrams ?? this.microBaseGrams,
      timingTag: timingTag ?? this.timingTag,
      notes: notes ?? this.notes,
      isUserCustom: isUserCustom ?? this.isUserCustom,
      isCurated: isCurated ?? this.isCurated,
      isSupplement: isSupplement ?? this.isSupplement,
    );
  }

  bool get isBrandItem =>
      !isUserCustom &&
      !isSupplement &&
      (id.startsWith('kfc_') || (brand != null && brand!.trim().isNotEmpty));

  /// 食物来源短标签（用于食物库列表卡片区分标准库 / 品牌 / 自建 / 补剂）。
  String get sourceBadgeLabel {
    if (isUserCustom) return '自建';
    if (isSupplement) return '补剂';
    if (isBrandItem) {
      final b = brand?.trim();
      return (b != null && b.isNotEmpty) ? b : '品牌';
    }
    return '标准库';
  }

  bool get hasAnyMicronutrient =>
      fiber100 != null ||
      sugars100 != null ||
      saturatedFat100 != null ||
      sodiumMg100 != null ||
      potassiumMg100 != null ||
      magnesiumMg100 != null ||
      calciumMg100 != null ||
      ironMg100 != null ||
      zincMg100 != null ||
      vitaminCMg100 != null ||
      vitaminDUg100 != null ||
      vitaminB12Ug100 != null ||
      micronutrients.isNotEmpty;

  FoodServingOption? get primaryServing =>
      servings.isNotEmpty ? servings.first : null;

  double? get servingGrams => primaryServing?.grams;
  String? get servingLabel => primaryServing?.label;

  /// 微量元素对应的有效基准重量：优先显式 [microBaseGrams]，其次主份量，最后 100g/ml。
  double get effectiveMicroBaseGrams =>
      (microBaseGrams != null && microBaseGrams! > 0)
      ? microBaseGrams!
      : ((primaryServing != null && primaryServing!.grams > 0)
            ? primaryServing!.grams
            : 100.0);

  /// 按当前食用量 [currentGrams] 与显式基准重量精确缩放微量元素剂量。
  Map<String, String> scaledMicronutrients(double currentGrams) {
    if (micronutrients.isEmpty) return const {};
    final base = effectiveMicroBaseGrams;
    final factor = base <= 0 ? 1.0 : (currentGrams / base);
    return {
      for (final entry in micronutrients.entries)
        entry.key: MicroDoseParser.scale(entry.value, factor),
    };
  }

  static final _microParenPattern = RegExp(r'[（(\[【].*?[）)\]】]');

  /// 提取微量元素键的主名称（去掉括号里的来源说明，如「维生素D3（来源于胆钙化醇）」→「维生素d3」），
  /// 避免「胆钙化醇」「麦角钙化醇」「泛酸钙」等括号/化学名被误匹配为「钙」。
  static String _normalizeMicroBaseKey(String rawKey) {
    final stripped = rawKey.replaceAll(_microParenPattern, '').trim();
    final target = stripped.isNotEmpty ? stripped : rawKey.trim();
    return target.toLowerCase().replaceAll(RegExp(r'\s+'), '');
  }

  /// 将 [micronutrients] 中的微量元素（如 `维D: 2000 IU`、`钙: 600mg`、`钾: 150mg`）
  /// 换算为每 100g 对应的标准数值（矿物质 mg、维D/维B12 µg），供打卡页「今日营养素」统计。
  double? _extractMicroPer100(
    List<String> keyKeywords, {
    List<String> exactSymbols = const [],
    List<String> excludeSubstrings = const [],
    required bool targetIsUg,
    bool isVitaminD = false,
  }) {
    if (micronutrients.isEmpty) return null;
    final baseG = effectiveMicroBaseGrams;
    if (baseG <= 0) return null;
    for (final entry in micronutrients.entries) {
      final k = _normalizeMicroBaseKey(entry.key);
      if (k.isEmpty) continue;
      if (excludeSubstrings.any((ex) => k.contains(ex))) continue;
      var matched = exactSymbols.contains(k);
      if (!matched) {
        for (final kw in keyKeywords) {
          if (k == kw || k.contains(kw)) {
            matched = true;
            break;
          }
        }
      }
      if (!matched) continue;
      final parsed = MicroDoseParser.parse(entry.value);
      if (parsed == null || parsed.value <= 0) continue;
      final u = parsed.unit.toLowerCase();
      double amountInTargetUnit;
      if (targetIsUg) {
        if (isVitaminD && (u == 'iu' || u == '国际单位')) {
          amountInTargetUnit = parsed.value * 0.025; // 1 IU 维D = 0.025 µg
        } else if (u == 'mg' || u == '毫克') {
          amountInTargetUnit = parsed.value * 1000.0;
        } else if (u == 'g' || u == '克') {
          amountInTargetUnit = parsed.value * 1000000.0;
        } else {
          amountInTargetUnit = parsed.value; // 默认 µg / ug / mcg
        }
      } else {
        // 目标单位 mg
        if (u == 'g' || u == '克') {
          amountInTargetUnit = parsed.value * 1000.0;
        } else if (u == 'ug' ||
            u == 'µg' ||
            u == 'μg' ||
            u == 'mcg' ||
            u == '微克') {
          amountInTargetUnit = parsed.value / 1000.0;
        } else {
          amountInTargetUnit = parsed.value; // 默认 mg
        }
      }
      return amountInTargetUnit * (100.0 / baseG);
    }
    return null;
  }

  MealEntity toMealEntity() {
    final primary = primaryServing;
    final hasServing = primary != null && primary.grams > 0;
    final brandLabel = (brand != null && brand!.isNotEmpty)
        ? '$brand · $category'
        : (isUserCustom
              ? '我的食物库 · $category'
              : (isSupplement ? '运动补给品 · $category' : '中国食物成分表 · $category'));
    final resolvedSodiumMg100 =
        sodiumMg100 ??
        _extractMicroPer100(
          const ['钠', 'sodium'],
          exactSymbols: const ['na'],
          targetIsUg: false,
        );
    return MealEntity(
      code: id,
      name: name,
      brands: brandLabel,
      url: null,
      thumbnailImageUrl: null,
      mainImageUrl: null,
      mealQuantity: '100',
      mealUnit: baseUnit,
      servingQuantity: hasServing ? primary.grams : 100,
      servingUnit: baseUnit,
      portions: [
        for (final serving in servings)
          if (serving.grams.isFinite && serving.grams > 0)
            MealPortionEntity(
              label: serving.label,
              gramWeight: serving.grams,
              localized: true,
            ),
      ],
      servingSize: hasServing
          ? '${primary.label} (${primary.grams.round()}$baseUnit)'
          : '100$baseUnit',
      nutriments: MealNutrimentsEntity(
        energyKcal100: kcal100,
        proteins100: protein100,
        fat100: fat100,
        carbohydrates100: carbs100,
        sugars100: sugars100,
        saturatedFat100: saturatedFat100,
        fiber100: fiber100,
        // MealNutrimentsEntity.sodium100 的存储单位即为 mg/100g，不可再除以 1000
        sodium100: resolvedSodiumMg100,
        potassium100:
            potassiumMg100 ??
            _extractMicroPer100(
              const ['钾', 'potassium'],
              exactSymbols: const ['k'],
              targetIsUg: false,
            ),
        magnesium100:
            magnesiumMg100 ??
            _extractMicroPer100(
              const ['镁', 'magnesium'],
              exactSymbols: const ['mg'],
              targetIsUg: false,
            ),
        calcium100:
            calciumMg100 ??
            _extractMicroPer100(
              const ['钙', 'calcium'],
              exactSymbols: const ['ca'],
              excludeSubstrings: const ['胆钙化醇', '麦角钙化醇', '泛酸钙'],
              targetIsUg: false,
            ),
        iron100:
            ironMg100 ??
            _extractMicroPer100(
              const ['铁', 'iron'],
              exactSymbols: const ['fe'],
              targetIsUg: false,
            ),
        zinc100:
            zincMg100 ??
            _extractMicroPer100(
              const ['锌', 'zinc'],
              exactSymbols: const ['zn'],
              targetIsUg: false,
            ),
        vitaminC100:
            vitaminCMg100 ??
            _extractMicroPer100(const [
              '维c',
              '维生素c',
              'vc',
              'vitaminc',
            ], targetIsUg: false),
        vitaminD100:
            vitaminDUg100 ??
            _extractMicroPer100(
              const ['维d', '维生素d', 'vd', 'vitamind'],
              targetIsUg: true,
              isVitaminD: true,
            ),
        vitaminB12100:
            vitaminB12Ug100 ??
            _extractMicroPer100(const [
              '维b12',
              '维生素b12',
              'vb12',
              'b12',
              'vitaminb12',
            ], targetIsUg: true),
      ),
      source: MealSourceEntity.custom,
    );
  }

  Map<String, dynamic> toMap() => {
    'id': id,
    'n': name,
    'c': category,
    if (brand != null && brand!.isNotEmpty) 'b': brand,
    if (barcode != null && barcode!.isNotEmpty) 'bc': barcode,
    'u': baseUnit,
    'k': kcal100,
    'p': protein100,
    'ch': carbs100,
    'f': fat100,
    if (fiber100 != null) 'fb': fiber100,
    if (sugars100 != null) 'su': sugars100,
    if (saturatedFat100 != null) 'sf': saturatedFat100,
    if (sodiumMg100 != null) 'na': sodiumMg100,
    if (servings.isNotEmpty) 'sv': servings.map((s) => s.toMap()).toList(),
    if (addons.isNotEmpty) 'ad': addons.map((a) => a.toMap()).toList(),
    if (micronutrients.isNotEmpty) 'mi': micronutrients,
    if (microBaseGrams != null && microBaseGrams! > 0) 'mb': microBaseGrams,
    if (timingTag != null && timingTag!.isNotEmpty) 'tt': timingTag,
    if (notes != null && notes!.isNotEmpty) 'nt': notes,
    if (isSupplement) 'sup': true,
  };

  factory FoodLibraryItem.fromCustomMap(Map<String, dynamic> map) {
    final svRaw = map['sv'];
    final parsedServings = <FoodServingOption>[];
    if (svRaw is List) {
      for (final s in svRaw) {
        if (s is Map<String, dynamic>) {
          parsedServings.add(FoodServingOption.fromMap(s));
        }
      }
    } else if (map['sg'] is num) {
      parsedServings.add(
        FoodServingOption(
          label: (map['sl'] ?? '1份').toString(),
          grams: (map['sg'] as num).toDouble(),
        ),
      );
    }
    final adRaw = map['ad'];
    final parsedAddons = <FoodAddonOption>[];
    if (adRaw is List) {
      for (final a in adRaw) {
        if (a is Map<String, dynamic>) {
          final parsed = FoodAddonOption.fromMap(a);
          if (parsed.name.isNotEmpty) parsedAddons.add(parsed);
        }
      }
    }
    final miRaw = map['mi'];
    final parsedMicros = <String, String>{};
    if (miRaw is Map) {
      miRaw.forEach((k, v) {
        if (k != null && v != null) parsedMicros[k.toString()] = v.toString();
      });
    }
    final cat = (map['c'] ?? '自定义').toString();
    return FoodLibraryItem(
      id: (map['id'] ?? '').toString(),
      name: (map['n'] ?? '').toString(),
      category: cat,
      brand: map['b']?.toString(),
      barcode: map['bc']?.toString(),
      baseUnit: (map['u'] ?? 'g').toString(),
      kcal100: (map['k'] as num?)?.toDouble() ?? 0.0,
      protein100: (map['p'] as num?)?.toDouble() ?? 0.0,
      carbs100: (map['ch'] as num?)?.toDouble() ?? 0.0,
      fat100: (map['f'] as num?)?.toDouble() ?? 0.0,
      fiber100: (map['fb'] as num?)?.toDouble(),
      sugars100: (map['su'] as num?)?.toDouble(),
      saturatedFat100: (map['sf'] as num?)?.toDouble(),
      sodiumMg100: (map['na'] as num?)?.toDouble(),
      servings: parsedServings,
      addons: parsedAddons,
      micronutrients: parsedMicros,
      microBaseGrams: (map['mb'] as num?)?.toDouble(),
      timingTag: map['tt']?.toString(),
      notes: map['nt']?.toString(),
      isUserCustom: true,
      isSupplement: (map['sup'] == true) || cat == '补给品',
    );
  }
}

/// 离线《中国食物成分表（第6版）》+ 高频中餐（1,676 项）+ 内置运动补给品 + 用户自建食物库（Hive 持久化）。
class CnFoodDataSource {
  CnFoodDataSource._();

  static final CnFoodDataSource instance = CnFoodDataSource._();
  static const _assetPath = 'assets/food/cn_food_db.json';
  static const _customBoxName = 'CustomFoodLibraryBox';
  static const _favBoxName = 'FoodLibraryFavoritesBox';
  static const _prefSortInitialKey = '__pref_custom_sort_initial__';

  /// 开箱即用的高频运动补给品预设
  static const List<FoodLibraryItem> builtInSupplements = [
    FoodLibraryItem(
      id: 'cn_sup_whey',
      name: '乳清蛋白粉 (WPC)',
      category: '补给品',
      brand: '常见补剂',
      kcal100: 400,
      protein100: 78,
      carbs100: 9,
      fat100: 5.5,
      sodiumMg100: 210,
      servings: [
        FoodServingOption(label: '1勺', grams: 30),
        FoodServingOption(label: '1.5勺', grams: 45),
        FoodServingOption(label: '2勺', grams: 60),
      ],
      timingTag: '练后',
      isSupplement: true,
      isCurated: true,
    ),
    FoodLibraryItem(
      id: 'cn_sup_isolate',
      name: '分离乳清蛋白粉 (WPI)',
      category: '补给品',
      brand: '常见补剂',
      kcal100: 373,
      protein100: 88,
      carbs100: 2,
      fat100: 1,
      sodiumMg100: 180,
      servings: [
        FoodServingOption(label: '1勺', grams: 30),
        FoodServingOption(label: '2勺', grams: 60),
      ],
      timingTag: '练后',
      isSupplement: true,
      isCurated: true,
    ),
    FoodLibraryItem(
      id: 'cn_sup_bar',
      name: '高蛋白能量棒',
      category: '补给品',
      brand: '常见补剂',
      kcal100: 350,
      protein100: 33,
      carbs100: 34,
      fat100: 9.5,
      fiber100: 8,
      servings: [
        FoodServingOption(label: '1根', grams: 60),
        FoodServingOption(label: '半根', grams: 30),
      ],
      timingTag: '练后',
      isSupplement: true,
      isCurated: true,
    ),
    FoodLibraryItem(
      id: 'cn_sup_gel',
      name: '马拉松运动能量胶',
      category: '补给品',
      brand: '耐力补给',
      kcal100: 250,
      protein100: 0,
      carbs100: 62.5,
      fat100: 0,
      sodiumMg100: 150,
      servings: [
        FoodServingOption(label: '1袋', grams: 40),
        FoodServingOption(label: '2袋', grams: 80),
      ],
      timingTag: '练中',
      isSupplement: true,
      isCurated: true,
    ),
    FoodLibraryItem(
      id: 'cn_sup_electrolyte',
      name: '运动电解质冲剂 (无糖)',
      category: '补给品',
      brand: '耐力补给',
      kcal100: 120,
      protein100: 0,
      carbs100: 30,
      fat100: 0,
      sodiumMg100: 3000,
      servings: [FoodServingOption(label: '1袋', grams: 10)],
      micronutrients: {'钠': '300mg', '钾': '150mg', '镁': '60mg'},
      timingTag: '练中',
      isSupplement: true,
      isCurated: true,
    ),
    FoodLibraryItem(
      id: 'cn_sup_creatine',
      name: '一水肌酸',
      category: '补给品',
      brand: '常见补剂',
      kcal100: 0,
      protein100: 0,
      carbs100: 0,
      fat100: 0,
      servings: [FoodServingOption(label: '1勺', grams: 5)],
      micronutrients: {'肌酸': '5g'},
      microBaseGrams: 5,
      timingTag: '随餐',
      isSupplement: true,
      isCurated: true,
    ),
    FoodLibraryItem(
      id: 'cn_sup_bcaa',
      name: 'BCAA 支链氨基酸',
      category: '补给品',
      brand: '常见补剂',
      kcal100: 340,
      protein100: 85,
      carbs100: 0,
      fat100: 0,
      servings: [FoodServingOption(label: '1勺', grams: 7)],
      micronutrients: {'BCAA': '5g'},
      microBaseGrams: 7,
      timingTag: '练中',
      isSupplement: true,
      isCurated: true,
    ),
    FoodLibraryItem(
      id: 'cn_sup_preworkout',
      name: '氮泵练前补剂',
      category: '补给品',
      brand: '常见补剂',
      kcal100: 100,
      protein100: 0,
      carbs100: 25,
      fat100: 0,
      servings: [
        FoodServingOption(label: '1勺', grams: 10),
        FoodServingOption(label: '半勺', grams: 5),
      ],
      micronutrients: {'咖啡因': '200mg', 'β-丙氨酸': '2g', '瓜氨酸': '4g'},
      microBaseGrams: 10,
      timingTag: '练前',
      isSupplement: true,
      isCurated: true,
    ),
    FoodLibraryItem(
      id: 'cn_sup_fishoil',
      name: '高纯度鱼油软胶囊',
      category: '补给品',
      brand: '日常补剂',
      kcal100: 714,
      protein100: 14,
      carbs100: 0,
      fat100: 71,
      servings: [
        FoodServingOption(label: '1粒', grams: 1.4),
        FoodServingOption(label: '2粒', grams: 2.8),
      ],
      micronutrients: {'Omega-3': '1000mg', 'EPA': '600mg', 'DHA': '400mg'},
      microBaseGrams: 1.4,
      timingTag: '随餐',
      isSupplement: true,
      isCurated: true,
    ),
    FoodLibraryItem(
      id: 'cn_sup_vitd',
      name: '维生素D3 软胶囊 (2000 IU)',
      category: '补给品',
      brand: '日常补剂',
      kcal100: 0,
      protein100: 0,
      carbs100: 0,
      fat100: 0,
      servings: [FoodServingOption(label: '1粒', grams: 0.5)],
      micronutrients: {'维D': '2000 IU'},
      microBaseGrams: 0.5,
      timingTag: '随餐',
      isSupplement: true,
      isCurated: true,
    ),
    FoodLibraryItem(
      id: 'cn_sup_magnesium',
      name: '甘氨酸镁片',
      category: '补给品',
      brand: '日常补剂',
      kcal100: 0,
      protein100: 0,
      carbs100: 0,
      fat100: 0,
      servings: [
        FoodServingOption(label: '1粒', grams: 1),
        FoodServingOption(label: '2粒', grams: 2),
      ],
      micronutrients: {'镁': '200mg'},
      microBaseGrams: 1,
      timingTag: '睡前',
      isSupplement: true,
      isCurated: true,
    ),
    FoodLibraryItem(
      id: 'cn_sup_multivit',
      name: '复合维生素矿物质片',
      category: '补给品',
      brand: '日常补剂',
      kcal100: 0,
      protein100: 0,
      carbs100: 0,
      fat100: 0,
      servings: [FoodServingOption(label: '1片', grams: 1.2)],
      micronutrients: {
        '维C': '100mg',
        '维D': '400 IU',
        '钙': '200mg',
        '铁': '10mg',
        '锌': '10mg',
        '镁': '100mg',
        '维B12': '2.4µg',
      },
      microBaseGrams: 1.2,
      timingTag: '随餐',
      isSupplement: true,
      isCurated: true,
    ),
    FoodLibraryItem(
      id: 'cn_sup_casein',
      name: '缓释酪蛋白粉',
      category: '补给品',
      brand: '常见补剂',
      kcal100: 365,
      protein100: 76,
      carbs100: 10,
      fat100: 2.5,
      servings: [FoodServingOption(label: '1勺', grams: 32)],
      timingTag: '睡前',
      isSupplement: true,
      isCurated: true,
    ),
  ];

  /// 高频日常水果预设（带常见按个/根份量及权威微量元素，避免搜「香蕉」等常见水果时被品种变体干扰）
  static const List<FoodLibraryItem> builtInCommonFruits = [
    FoodLibraryItem(
      id: 'cn_cur_banana',
      name: '香蕉',
      category: '蔬菜水果',
      kcal100: 93,
      protein100: 1.4,
      carbs100: 22.0,
      fat100: 0.2,
      fiber100: 1.2,
      potassiumMg100: 256,
      magnesiumMg100: 43,
      calciumMg100: 7,
      ironMg100: 0.4,
      vitaminCMg100: 8,
      servings: [
        FoodServingOption(label: '1根(中)', grams: 120),
        FoodServingOption(label: '1根(小)', grams: 90),
        FoodServingOption(label: '半根', grams: 60),
      ],
      isCurated: true,
    ),
    FoodLibraryItem(
      id: 'cn_cur_apple',
      name: '苹果',
      category: '蔬菜水果',
      kcal100: 53,
      protein100: 0.4,
      carbs100: 13.7,
      fat100: 0.2,
      fiber100: 1.7,
      potassiumMg100: 119,
      magnesiumMg100: 4,
      calciumMg100: 4,
      ironMg100: 0.6,
      vitaminCMg100: 4,
      servings: [
        FoodServingOption(label: '1个(中)', grams: 200),
        FoodServingOption(label: '半个', grams: 100),
      ],
      isCurated: true,
    ),
    FoodLibraryItem(
      id: 'cn_cur_blueberry',
      name: '蓝莓',
      category: '蔬菜水果',
      kcal100: 57,
      protein100: 0.7,
      carbs100: 14.5,
      fat100: 0.3,
      fiber100: 2.4,
      potassiumMg100: 77,
      magnesiumMg100: 6,
      calciumMg100: 6,
      ironMg100: 0.3,
      vitaminCMg100: 9.7,
      servings: [
        FoodServingOption(label: '1小盒', grams: 125),
        FoodServingOption(label: '1把', grams: 50),
      ],
      isCurated: true,
    ),
    FoodLibraryItem(
      id: 'cn_cur_avocado',
      name: '牛油果',
      category: '蔬菜水果',
      kcal100: 160,
      protein100: 2.0,
      carbs100: 8.5,
      fat100: 14.7,
      fiber100: 6.7,
      potassiumMg100: 485,
      magnesiumMg100: 29,
      calciumMg100: 12,
      ironMg100: 0.6,
      vitaminCMg100: 10,
      servings: [
        FoodServingOption(label: '半个', grams: 75),
        FoodServingOption(label: '1个', grams: 150),
      ],
      isCurated: true,
    ),
    FoodLibraryItem(
      id: 'cn_cur_strawberry',
      name: '草莓',
      category: '蔬菜水果',
      kcal100: 32,
      protein100: 1.0,
      carbs100: 7.1,
      fat100: 0.2,
      fiber100: 1.1,
      potassiumMg100: 131,
      magnesiumMg100: 12,
      calciumMg100: 18,
      ironMg100: 1.8,
      vitaminCMg100: 47,
      servings: [FoodServingOption(label: '1碗(约10颗)', grams: 150)],
      isCurated: true,
    ),
    FoodLibraryItem(
      id: 'cn_cur_cherry_tomato',
      name: '圣女果（小番茄）',
      category: '蔬菜水果',
      kcal100: 25,
      protein100: 0.9,
      carbs100: 5.8,
      fat100: 0.2,
      fiber100: 1.8,
      potassiumMg100: 237,
      magnesiumMg100: 11,
      calciumMg100: 10,
      ironMg100: 0.4,
      vitaminCMg100: 19,
      servings: [
        FoodServingOption(label: '10颗', grams: 100),
        FoodServingOption(label: '1把', grams: 150),
      ],
      isCurated: true,
    ),
    FoodLibraryItem(
      id: 'cn_cur_orange',
      name: '橙子',
      category: '蔬菜水果',
      kcal100: 48,
      protein100: 0.8,
      carbs100: 11.1,
      fat100: 0.2,
      fiber100: 0.6,
      potassiumMg100: 159,
      magnesiumMg100: 14,
      calciumMg100: 20,
      ironMg100: 0.4,
      vitaminCMg100: 33,
      servings: [FoodServingOption(label: '1个(去皮)', grams: 180)],
      isCurated: true,
    ),
    FoodLibraryItem(
      id: 'cn_cur_kiwi',
      name: '猕猴桃（奇异果）',
      category: '蔬菜水果',
      kcal100: 61,
      protein100: 0.8,
      carbs100: 14.5,
      fat100: 0.6,
      fiber100: 2.6,
      potassiumMg100: 144,
      magnesiumMg100: 12,
      calciumMg100: 27,
      ironMg100: 1.2,
      vitaminCMg100: 62,
      servings: [FoodServingOption(label: '1个(去皮)', grams: 85)],
      isCurated: true,
    ),
    FoodLibraryItem(
      id: 'cn_cur_niangao',
      name: '年糕',
      category: '常见主食',
      kcal100: 154,
      protein100: 3.3,
      carbs100: 34.7,
      fat100: 0.6,
      fiber100: 0.5,
      servings: [
        FoodServingOption(label: '1条', grams: 30),
        FoodServingOption(label: '1份', grams: 100),
      ],
      isCurated: true,
    ),
  ];

  static const int _maskStaple = 1 << 0;
  static const int _maskProtein = 1 << 1;
  static const int _maskVeggie = 1 << 2;
  static const int _maskDrink = 1 << 3;

  static int _computeFilterMask(String category) {
    var mask = 0;
    if (_containsAny(category, const ['谷', '薯', '主食', '面', '米', '豆'])) {
      mask |= _maskStaple;
    }
    if (_containsAny(category, const [
      '肉',
      '禽',
      '蛋',
      '奶',
      '乳',
      '鱼',
      '虾',
      '水产',
    ])) {
      mask |= _maskProtein;
    }
    if (_containsAny(category, const ['菜', '果', '菌', '藻', '蔬'])) {
      mask |= _maskVeggie;
    }
    if (_containsAny(category, const ['饮', '茶', '零食', '坚果', '甜', '小吃'])) {
      mask |= _maskDrink;
    }
    return mask;
  }

  static _CnFoodEntry _buildEntry(FoodLibraryItem item) {
    final nameLower = item.name.toLowerCase();
    final baseName = nameLower.replaceFirst(_aliasSuffixPattern, '').trim();
    final categoryLower =
        '${item.category} ${item.brand ?? ''} ${item.timingTag ?? ''}'
            .toLowerCase();
    return _CnFoodEntry(
      nameLower: nameLower,
      baseName: baseName,
      categoryLower: categoryLower,
      nameCodeUnits: nameLower.codeUnits,
      filterMask: _computeFilterMask(item.category),
      item: item,
      meal: item.toMealEntity(),
    );
  }

  static final List<_CnFoodEntry> _builtInSupplementEntries = builtInSupplements
      .map(_buildEntry)
      .toList(growable: false);
  static final List<_CnFoodEntry> _builtInFruitEntries = builtInCommonFruits
      .map(_buildEntry)
      .toList(growable: false);

  List<_CnFoodEntry>? _assetEntries;
  Map<int, List<int>> _assetCharIndex = const {};
  Future<List<_CnFoodEntry>>? _loadingAsset;
  Box<String>? _customBox;
  Box<bool>? _favBox;
  List<FoodLibraryItem>? _customCache;
  List<_CnFoodEntry>? _customEntryCache;
  Set<String>? _favIdsCache;

  final ValueNotifier<int> _visualVersion = ValueNotifier<int>(0);
  Map<String, FoodVisualMeta>? _visualByCode;
  Map<String, FoodVisualMeta>? _visualByName;
  Map<String, FoodVisualMeta>? _visualByBaseName;
  Future<void>? _prewarmVisualFuture;
  bool _visualPrewarmed = false;

  /// 内置库或自建库加载/增删改完成后自增，供首页 `IntakeCard` 等同步视觉查询监听。
  ValueListenable<int> get visualVersion => _visualVersion;

  void _rebuildVisualIndex({bool notify = true}) {
    final byCode = <String, FoodVisualMeta>{};
    final byName = <String, FoodVisualMeta>{};
    final byBaseName = <String, FoodVisualMeta>{};

    void indexItem(FoodLibraryItem item) {
      final id = item.id.trim();
      if (id.isEmpty) return;
      final meta = FoodVisualMeta(
        foodId: id,
        category: item.category,
        isSupplement: item.isSupplement || item.category == '补给品',
      );
      byCode.putIfAbsent(id, () => meta);
      final normName = normalizeFoodName(item.name);
      if (normName.isNotEmpty) {
        byName.putIfAbsent(normName, () => meta);
        final base = normName.replaceFirst(_aliasSuffixPattern, '').trim();
        if (base.isNotEmpty) {
          byBaseName.putIfAbsent(base, () => meta);
        }
      }
    }

    // 优先级：用户自建 > 内置补给品 > 内置精选水果 > 离线全量中文食物库
    final customs = _customCache;
    if (customs != null) {
      for (final item in customs) {
        indexItem(item);
      }
    }
    for (final s in _builtInSupplementEntries) {
      indexItem(s.item);
    }
    for (final f in _builtInFruitEntries) {
      indexItem(f.item);
    }
    final assets = _assetEntries;
    if (assets != null) {
      for (final a in assets) {
        indexItem(a.item);
      }
    }

    _visualByCode = byCode;
    _visualByName = byName;
    _visualByBaseName = byBaseName;
    if (notify) {
      _visualVersion.value++;
    }
  }

  /// 幂等、防并发重入地预热视觉索引：并行确保内置库、自建库与 `FoodPhotoStore` 均就绪。
  Future<void> prewarmVisualIndex() {
    if (_visualPrewarmed &&
        _assetEntries != null &&
        _customCache != null &&
        FoodPhotoStore.instance.isLoaded) {
      return Future<void>.value();
    }
    final inFlight = _prewarmVisualFuture;
    if (inFlight != null) return inFlight;
    final future = _doPrewarmVisualIndex();
    _prewarmVisualFuture = future;
    return future;
  }

  Future<void> _doPrewarmVisualIndex() async {
    try {
      await Future.wait([
        _ensureAssetLoaded(),
        getCustomFoods(),
        FoodPhotoStore.instance.ensureLoaded(),
      ]);
      _rebuildVisualIndex(notify: true);
      _visualPrewarmed = true;
    } finally {
      _prewarmVisualFuture = null;
    }
  }

  /// 同步 O(1) 解析食物视觉元数据：
  /// 1. 优先按 `code`（`foodId`）精确匹配（覆盖内置食物与用户自建食物/补剂）
  /// 2. 未命中时兜底按 `name` 规范匹配（兼容历史记录与 AI 识餐）
  FoodVisualMeta? resolveVisualMetaSync({String? code, String? name}) {
    if (_visualByCode == null) {
      _rebuildVisualIndex(notify: false);
    }
    final trimmedCode = code?.trim();
    if (trimmedCode != null && trimmedCode.isNotEmpty) {
      final hit = _visualByCode?[trimmedCode];
      if (hit != null) return hit;
    }
    if (name != null) {
      final norm = normalizeFoodName(name);
      if (norm.isNotEmpty) {
        final exact = _visualByName?[norm] ?? _visualByBaseName?[norm];
        if (exact != null) return exact;
        final base = norm.replaceFirst(_aliasSuffixPattern, '').trim();
        if (base.isNotEmpty && base != norm) {
          return _visualByName?[base] ?? _visualByBaseName?[base];
        }
      }
    }
    return null;
  }

  Future<List<_CnFoodEntry>> _ensureAssetLoaded() {
    if (_assetEntries != null) return Future.value(_assetEntries!);
    return _loadingAsset ??= _loadFromAsset();
  }

  ({
    Map<String, MealNutrimentsEntity> byCode,
    Map<String, MealNutrimentsEntity> byName,
  })?
  _builtInNutrientMapsCache;

  /// 返回全量内置食物库（含中国食物成分表第6版 + 吃有数 + 精选水果 + 补给品）的微量元素回溯表，
  /// 按 ID 与规范名称缓存索引，供打卡页「今日营养素」和「今日饮食分析」零延迟补全历史餐食微量元素。
  Future<
    ({
      Map<String, MealNutrimentsEntity> byCode,
      Map<String, MealNutrimentsEntity> byName,
    })
  >
  getBuiltInNutrientMaps() async {
    if (_builtInNutrientMapsCache != null) return _builtInNutrientMapsCache!;
    final assets = await _ensureAssetLoaded();
    final byCode = <String, MealNutrimentsEntity>{};
    final byName = <String, MealNutrimentsEntity>{};
    for (final entry in [
      ..._builtInSupplementEntries,
      ..._builtInFruitEntries,
      ...assets,
    ]) {
      if (!entry.item.hasAnyMicronutrient) continue;
      final nut = entry.meal.nutriments;
      if (entry.item.id.isNotEmpty) {
        byCode.putIfAbsent(entry.item.id, () => nut);
      }
      if (entry.nameLower.isNotEmpty) {
        byName.putIfAbsent(entry.nameLower, () => nut);
      }
      if (entry.baseName.isNotEmpty) {
        byName.putIfAbsent(entry.baseName, () => nut);
      }
    }
    _builtInNutrientMapsCache = (byCode: byCode, byName: byName);
    return _builtInNutrientMapsCache!;
  }

  /// 返回含自定义成分/活性成分（`micronutrients` 非空）的食物库条目映射表（用户自建优先于内置补给品），
  /// 供「今日营养素」与「今日饮食分析」汇总肌酸、Omega-3、咖啡因等非标准补剂活性成分。
  Future<
    ({Map<String, FoodLibraryItem> byCode, Map<String, FoodLibraryItem> byName})
  >
  getActiveIngredientItemMaps() async {
    final byCode = <String, FoodLibraryItem>{};
    final byName = <String, FoodLibraryItem>{};
    final customs = await getCustomFoods();
    for (final item in customs) {
      if (item.micronutrients.isEmpty) continue;
      if (item.id.isNotEmpty) byCode.putIfAbsent(item.id, () => item);
      final key = item.name.trim().toLowerCase();
      if (key.isNotEmpty) byName.putIfAbsent(key, () => item);
    }
    for (final entry in _builtInSupplementEntries) {
      final item = entry.item;
      if (item.micronutrients.isEmpty) continue;
      if (item.id.isNotEmpty) byCode.putIfAbsent(item.id, () => item);
      if (entry.nameLower.isNotEmpty) {
        byName.putIfAbsent(entry.nameLower, () => item);
      }
      if (entry.baseName.isNotEmpty) {
        byName.putIfAbsent(entry.baseName, () => item);
      }
    }
    return (byCode: byCode, byName: byName);
  }

  Future<Box<String>> _openCustomBox() async {
    if (_customBox != null && _customBox!.isOpen) return _customBox!;
    _customBox = await Hive.openBox<String>(_customBoxName);
    return _customBox!;
  }

  Future<Box<bool>> _openFavBox() async {
    if (_favBox != null && _favBox!.isOpen) return _favBox!;
    _favBox = await Hive.openBox<bool>(_favBoxName);
    return _favBox!;
  }

  Future<Set<String>> getFavoriteIds() async {
    if (_favIdsCache != null) return _favIdsCache!;
    try {
      final box = await _openFavBox();
      final ids = <String>{};
      for (final key in box.keys) {
        final k = key.toString();
        if (k == _prefSortInitialKey) continue;
        if (box.get(key) == true) ids.add(k);
      }
      _favIdsCache = ids;
      return ids;
    } catch (_) {
      return const {};
    }
  }

  Future<bool> getCustomSortByInitial() async {
    try {
      final box = await _openFavBox();
      return box.get(_prefSortInitialKey) == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> setCustomSortByInitial(bool value) async {
    try {
      final box = await _openFavBox();
      await box.put(_prefSortInitialKey, value);
    } catch (_) {}
  }

  Future<bool> toggleFavorite(String id) async {
    final box = await _openFavBox();
    final current = box.get(id) == true;
    final next = !current;
    if (next) {
      await box.put(id, true);
    } else {
      await box.delete(id);
    }
    _favIdsCache = null;
    return next;
  }

  /// 批量覆盖/恢复食物库收藏 ID 集合（用于云端同步与全量备份恢复），保留排序偏好键。
  Future<void> setFavoriteIds(Set<String> ids) async {
    final box = await _openFavBox();
    final keepSortInitial = box.get(_prefSortInitialKey) == true;
    await box.clear();
    if (ids.isNotEmpty) {
      await box.putAll({for (final id in ids) id: true});
    }
    if (keepSortInitial) {
      await box.put(_prefSortInitialKey, true);
    }
    _favIdsCache = Set<String>.from(ids);
  }

  /// 标准化食物名称，用于同名检测与分组（去除首尾空白、折叠内部空格、忽略英文字母大小写）。
  static String normalizeFoodName(String name) =>
      name.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

  @visibleForTesting
  void resetForTest({Box<String>? customBox, Box<bool>? favBox}) {
    _customBox = customBox;
    _favBox = favBox;
    _customCache = null;
    _customEntryCache = null;
    _favIdsCache = null;
    _visualByCode = null;
    _visualByName = null;
    _visualByBaseName = null;
    _prewarmVisualFuture = null;
    _visualPrewarmed = false;
    _visualVersion.value++;
  }

  Future<List<FoodLibraryItem>> getCustomFoods() async {
    if (_customCache != null) return _customCache!;
    try {
      final box = await _openCustomBox();
      final items = <FoodLibraryItem>[];
      for (final entry in box.toMap().entries) {
        try {
          final decoded = jsonDecode(entry.value);
          if (decoded is Map<String, dynamic>) {
            final item = FoodLibraryItem.fromCustomMap(decoded);
            if (item.id.isNotEmpty && item.name.isNotEmpty) {
              items.add(item);
            }
          }
        } catch (_) {
          // 单条损坏数据跳过，避免整库无法读取
        }
      }
      _customCache = items.reversed.toList();
      _rebuildVisualIndex(notify: true);
      return _customCache!;
    } catch (_) {
      return const [];
    }
  }

  Future<List<_CnFoodEntry>> _getCustomEntries() async {
    if (_customEntryCache != null) return _customEntryCache!;
    final items = await getCustomFoods();
    _customEntryCache = items.map(_buildEntry).toList(growable: false);
    return _customEntryCache!;
  }

  Future<void> upsertCustomFood(FoodLibraryItem item) async {
    final box = await _openCustomBox();
    await box.put(item.id, jsonEncode(item.toMap()));
    _customCache = null;
    _customEntryCache = null;
    await getCustomFoods();
  }

  /// 严格按唯一 ID 删除单条自建食物（绝不按名称误删同名条目），并同步清理该 ID 的收藏标记。
  Future<void> deleteCustomFood(String id) async {
    final trimmed = id.trim();
    if (trimmed.isEmpty) return;
    final box = await _openCustomBox();
    if (box.containsKey(trimmed)) {
      await box.delete(trimmed);
    } else {
      // 兼容极少数历史键与载荷 id 不一致的记录：仅删除匹配该 id 的单条记录
      for (final entry in box.toMap().entries) {
        try {
          final decoded = jsonDecode(entry.value);
          if (decoded is Map<String, dynamic> &&
              (decoded['id'] ?? '').toString() == trimmed) {
            await box.delete(entry.key);
            break;
          }
        } catch (_) {}
      }
    }
    try {
      final favBox = await _openFavBox();
      if (favBox.containsKey(trimmed)) {
        await favBox.delete(trimmed);
      }
      _favIdsCache = null;
    } catch (_) {}
    await FoodPhotoStore.instance.remove(trimmed);
    await FoodMealSlotStore.instance.remove(trimmed);
    _customCache = null;
    _customEntryCache = null;
    await getCustomFoods();
  }

  /// 查找自建食物库中与 [name] 标准化同名的条目（可通过 [excludeId] 排除正在编辑的条目自身）。
  Future<List<FoodLibraryItem>> findCustomFoodsByName(
    String name, {
    String? excludeId,
  }) async {
    final key = normalizeFoodName(name);
    if (key.isEmpty) return const [];
    final customs = await getCustomFoods();
    return customs
        .where(
          (item) => item.id != excludeId && normalizeFoodName(item.name) == key,
        )
        .toList(growable: false);
  }

  /// 返回所有存在 2 条及以上同名自建食物的分组（key 为标准化名称）。
  Future<Map<String, List<FoodLibraryItem>>>
  findDuplicateCustomNameGroups() async {
    final customs = await getCustomFoods();
    final grouped = <String, List<FoodLibraryItem>>{};
    for (final item in customs) {
      final key = normalizeFoodName(item.name);
      if (key.isEmpty) continue;
      (grouped[key] ??= <FoodLibraryItem>[]).add(item);
    }
    grouped.removeWhere((_, list) => list.length < 2);
    return grouped;
  }

  /// 基于品牌、主份量或序号自动生成不与现有自建食物重名的推荐名称。
  Future<String> suggestUniqueCustomName(
    String baseName, {
    String? brand,
    String? servingLabel,
    String? excludeId,
  }) async {
    final trimmed = baseName.trim();
    if (trimmed.isEmpty) return trimmed;
    final customs = await getCustomFoods();
    final used = <String>{
      for (final item in customs)
        if (item.id != excludeId) normalizeFoodName(item.name),
    };
    if (!used.contains(normalizeFoodName(trimmed))) return trimmed;

    final cleanBrand = brand?.trim() ?? '';
    if (cleanBrand.isNotEmpty &&
        !trimmed.toLowerCase().contains(cleanBrand.toLowerCase())) {
      final candidate = '$trimmed（$cleanBrand）';
      if (!used.contains(normalizeFoodName(candidate))) return candidate;
    }

    final cleanServing = servingLabel?.trim() ?? '';
    if (cleanServing.isNotEmpty &&
        cleanServing != '1份' &&
        !trimmed.toLowerCase().contains(cleanServing.toLowerCase())) {
      final candidate = '$trimmed（$cleanServing）';
      if (!used.contains(normalizeFoodName(candidate))) return candidate;
    }

    for (var n = 2; n <= 99; n++) {
      final candidate = '$trimmed（$n）';
      if (!used.contains(normalizeFoodName(candidate))) return candidate;
    }
    return '$trimmed（新）';
  }

  /// 合并同名自建条目：保留 [keepId]，继承被删条目的收藏标记，并仅删除 [removeIds]。
  Future<int> mergeDuplicateCustomFood({
    required String keepId,
    required Iterable<String> removeIds,
  }) async {
    final targetKeep = keepId.trim();
    if (targetKeep.isEmpty) return 0;
    final customs = await getCustomFoods();
    final keepExists = customs.any((item) => item.id == targetKeep);
    if (!keepExists) return 0;

    final toRemove = <String>{
      for (final id in removeIds)
        if (id.trim().isNotEmpty && id.trim() != targetKeep) id.trim(),
    };
    if (toRemove.isEmpty) return 0;

    final keep = customs.firstWhere((item) => item.id == targetKeep);
    final labels = {
      for (final serving in keep.servings) serving.label.trim().toLowerCase(),
    };
    final additions = <FoodServingOption>[];
    final addonNames = {
      for (final addon in keep.addons) normalizeFoodName(addon.name),
    };
    final addonAdditions = <FoodAddonOption>[];
    for (final item in customs) {
      if (!toRemove.contains(item.id)) continue;
      if (item.baseUnit == keep.baseUnit) {
        for (final serving in item.servings) {
          final label = serving.label.trim().toLowerCase();
          if (label.isEmpty || !serving.grams.isFinite || serving.grams <= 0) {
            continue;
          }
          if (labels.add(label)) additions.add(serving);
        }
      }
      for (final addon in item.addons) {
        final normAddon = normalizeFoodName(addon.name);
        if (normAddon.isEmpty) continue;
        if (addonNames.add(normAddon)) addonAdditions.add(addon);
      }
    }
    if (additions.isNotEmpty || addonAdditions.isNotEmpty) {
      final box = await _openCustomBox();
      final raw = box.get(targetKeep);
      if (raw == null) return 0;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      if (additions.isNotEmpty) {
        data['sv'] = [
          for (final serving in [...keep.servings, ...additions])
            serving.toMap(),
        ];
        // Adding a first serving must not rescale existing nutrient doses.
        if (keep.servings.isEmpty && keep.micronutrients.isNotEmpty) {
          data['mb'] = keep.effectiveMicroBaseGrams;
        }
      }
      if (addonAdditions.isNotEmpty) {
        data['ad'] = [
          for (final addon in [...keep.addons, ...addonAdditions])
            addon.toMap(),
        ];
      }
      await box.put(targetKeep, jsonEncode(data));
      _customCache = null;
      _customEntryCache = null;
    }

    final favs = await getFavoriteIds();
    final shouldKeepFav =
        favs.contains(targetKeep) || toRemove.any(favs.contains);
    if (shouldKeepFav && !favs.contains(targetKeep)) {
      await toggleFavorite(targetKeep);
    }

    await FoodPhotoStore.instance.inheritIfMissing(
      keepId: targetKeep,
      removeIds: toRemove,
    );
    await FoodMealSlotStore.instance.mergeInto(
      keepId: targetKeep,
      removeIds: toRemove,
    );

    var removed = 0;
    for (final rid in toRemove) {
      await deleteCustomFood(rid);
      removed++;
    }
    return removed;
  }

  /// 仅修改指定自建食物的名称（保留原 ID、营养素数据、收藏与日用绑定，不触碰其他字段）。
  Future<bool> renameCustomFood(String id, String newName) async {
    final trimmedId = id.trim();
    final trimmedName = newName.trim();
    if (trimmedId.isEmpty || trimmedName.isEmpty) return false;
    final box = await _openCustomBox();
    final raw = box.get(trimmedId);
    if (raw == null) return false;
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) return false;
    decoded['n'] = trimmedName;
    await box.put(trimmedId, jsonEncode(decoded));
    _customCache = null;
    _customEntryCache = null;
    await getCustomFoods();
    return true;
  }

  Future<List<_CnFoodEntry>> _loadFromAsset() async {
    try {
      final raw = await rootBundle.loadString(_assetPath);
      final list = jsonDecode(raw) as List<dynamic>;
      final parsed = <_CnFoodEntry>[];
      final charIndex = <int, List<int>>{};
      for (final item in list) {
        if (item is! Map<String, dynamic>) continue;
        final id = (item['id'] ?? '').toString();
        final name = (item['n'] ?? '').toString();
        if (id.isEmpty || name.isEmpty) continue;
        final category = (item['c'] ?? '中国食物成分表').toString();
        final baseUnit = (item['u'] ?? 'g').toString();
        final sg = (item['sg'] as num?)?.toDouble();
        final uc = (item['uc'] as num?)?.toInt() ?? 0;
        final isCys = id.startsWith('cys_');
        final isKfc = id.startsWith('kfc_');
        final foodItem = FoodLibraryItem(
          id: id,
          name: name,
          category: category,
          brand: item['b']?.toString(),
          baseUnit: baseUnit == 'ml' ? 'ml' : 'g',
          kcal100: (item['k'] as num?)?.toDouble() ?? 0.0,
          protein100: (item['p'] as num?)?.toDouble() ?? 0.0,
          fat100: (item['f'] as num?)?.toDouble() ?? 0.0,
          carbs100: (item['ch'] as num?)?.toDouble() ?? 0.0,
          fiber100: (item['fb'] as num?)?.toDouble(),
          sugars100: (item['su'] as num?)?.toDouble(),
          sodiumMg100: (item['na'] as num?)?.toDouble(),
          potassiumMg100: (item['po'] as num?)?.toDouble(),
          magnesiumMg100: (item['mg'] as num?)?.toDouble(),
          calciumMg100: (item['ca'] as num?)?.toDouble(),
          ironMg100: (item['fe'] as num?)?.toDouble(),
          zincMg100: (item['zn'] as num?)?.toDouble(),
          vitaminCMg100: (item['vc'] as num?)?.toDouble(),
          vitaminDUg100: (item['vd'] as num?)?.toDouble(),
          vitaminB12Ug100: (item['vb12'] as num?)?.toDouble(),
          servings: (sg != null && sg > 0)
              ? [FoodServingOption(label: '1份', grams: sg)]
              : const [],
          notes: item['nt']?.toString(),
          // 吃有数高热度高频食物、肯德基定版与内置精选项同等加权，搜索与拍照识餐优先命中
          isCurated: id.startsWith('cn_cur_') || isKfc || (isCys && uc >= 500),
        );
        final idx = parsed.length;
        final entry = _buildEntry(foodItem);
        parsed.add(entry);

        final seenChars = <int>{};
        for (final u in entry.nameCodeUnits) {
          if (seenChars.add(u)) {
            (charIndex[u] ??= <int>[]).add(idx);
          }
        }
        for (final u in entry.categoryLower.codeUnits) {
          if (seenChars.add(u)) {
            (charIndex[u] ??= <int>[]).add(idx);
          }
        }
      }
      _assetEntries = parsed;
      _assetCharIndex = charIndex;
      _rebuildVisualIndex(notify: true);
      return parsed;
    } catch (_) {
      _assetEntries = const [];
      _assetCharIndex = const {};
      return const [];
    }
  }

  /// 利用倒排字符索引，将 1,676 条内置食物的全表扫描缩减为极小候选集（数学无损超集）。
  List<int>? _candidateAssetIndices(List<int> qUnits) {
    if (qUnits.isEmpty) return null;
    List<int>? smallest;
    List<int>? secondSmallest;
    for (var i = 0; i < qUnits.length; i++) {
      final posting = _assetCharIndex[qUnits[i]];
      if (posting == null) return const [];
      if (smallest == null || posting.length < smallest.length) {
        secondSmallest = smallest;
        smallest = posting;
      } else if (secondSmallest == null ||
          (!identical(posting, smallest) &&
              posting.length < secondSmallest.length)) {
        secondSmallest = posting;
      }
    }
    if (smallest == null) return const [];
    if (secondSmallest == null || identical(smallest, secondSmallest)) {
      return smallest;
    }
    final merged = <int>[];
    var i = 0;
    var j = 0;
    while (i < smallest.length && j < secondSmallest.length) {
      final a = smallest[i];
      final b = secondSmallest[j];
      if (a == b) {
        merged.add(a);
        i++;
        j++;
      } else if (a < b) {
        i++;
      } else {
        j++;
      }
    }
    return merged;
  }

  static bool _matchFilterEntry(
    _CnFoodEntry entry,
    String filterKey,
    Set<String> favs,
  ) {
    final item = entry.item;
    return switch (filterKey) {
      'favorite' => favs.contains(item.id),
      'custom' => item.isUserCustom,
      'supplement' => item.isSupplement || item.category == '补给品',
      'curated' => item.isCurated || item.isUserCustom,
      'staple' => (entry.filterMask & _maskStaple) != 0,
      'protein' => (entry.filterMask & _maskProtein) != 0,
      'veggie' => (entry.filterMask & _maskVeggie) != 0,
      'drink' => (entry.filterMask & _maskDrink) != 0,
      _ => true,
    };
  }

  /// 个人饮食频次缓存（由食物库/记餐侧注入），用于搜索排序「匹配度 × 使用频次」。
  Map<String, int> _usageCountsById = const {};
  Map<String, int> _usageCountsByName = const {};

  void updateUsageCounts({
    required Map<String, int> byId,
    required Map<String, int> byName,
  }) {
    _usageCountsById = byId;
    _usageCountsByName = byName;
  }

  Map<String, int> get customUsageCounts => {
    for (final item in _customCache ?? const <FoodLibraryItem>[])
      item.id:
          (_usageCountsById[item.id] ?? 0) >
              (_usageCountsByName[item.name.trim().toLowerCase()] ?? 0)
          ? _usageCountsById[item.id]!
          : _usageCountsByName[item.name.trim().toLowerCase()] ?? 0,
  };

  int _usageBoost(FoodLibraryItem item) {
    final byId = _usageCountsById[item.id] ?? 0;
    final byName = _usageCountsByName[item.name.trim().toLowerCase()] ?? 0;
    final count = byId > byName ? byId : byName;
    if (count <= 0) return 0;
    return (count * 4).clamp(0, 22);
  }

  /// 判断补剂服用时机 [timingTag] 是否适配目标餐次 [mealType]：
  /// - `随餐` 适配早/午/晚三餐
  /// - `睡前` 在 21:00 后（含凌晨 04:00 前）或「加餐」优先浮出
  /// - `练前/练中/练后` 在「加餐」优先浮出
  static bool matchesTimingTagForMeal(
    String? timingTag,
    IntakeTypeEntity mealType, {
    DateTime? now,
  }) {
    final tag = timingTag?.trim();
    if (tag == null || tag.isEmpty) return false;
    final hour = (now ?? DateTime.now()).hour;
    final isLateEvening = hour >= 21 || hour < 4;
    return switch (tag) {
      '随餐' =>
        mealType == IntakeTypeEntity.breakfast ||
            mealType == IntakeTypeEntity.lunch ||
            mealType == IntakeTypeEntity.dinner,
      '睡前' =>
        mealType == IntakeTypeEntity.snack ||
            (isLateEvening && mealType == IntakeTypeEntity.dinner),
      '练前' || '练中' || '练后' => mealType == IntakeTypeEntity.snack,
      _ => false,
    };
  }

  /// 根据近期饮食记录解析「常用层」：
  /// - `favorites`: 手动收藏（用于顶部紧凑横滑条）
  /// - `recent`: 最近用过（按最新时间倒序，最多 [recentLimit] 条）
  /// - `frequent`: 高频常吃（自动去重，剔除已在 `recent` 展示的条目，避免同屏大面积重复）
  /// - `useCounts`: 每条食物近 30 天使用次数（用于卡片轻量角标）
  /// - `byMealType`: 按早/午/晚/加餐分组的常吃榜单（手动打标置顶 + 该餐次历史高频 + 补剂 `timingTag` 适配）
  Future<
    ({
      List<FoodLibraryItem> recent,
      List<FoodLibraryItem> frequent,
      List<FoodLibraryItem> favorites,
      Map<String, int> useCounts,
      Map<IntakeTypeEntity, List<FoodLibraryItem>> byMealType,
    })
  >
  buildCommonLayer(
    List<({String? code, String name, DateTime at})> history, {
    List<({String? code, String name, DateTime at, IntakeTypeEntity mealType})>?
    mealHistory,
    Map<String, Set<IntakeTypeEntity>> manualMealSlots = const {},
    DateTime? now,
    int recentLimit = 8,
    int frequentLimit = 12,
    int mealSlotLimit = 12,
  }) async {
    final customEntries = await _getCustomEntries();
    final assets = await _ensureAssetLoaded();
    final favs = await getFavoriteIds();
    final effectiveNow = now ?? DateTime.now();

    final byId = <String, FoodLibraryItem>{};
    final byName = <String, FoodLibraryItem>{};
    void indexItem(FoodLibraryItem item) {
      if (item.id.isNotEmpty) byId.putIfAbsent(item.id, () => item);
      final k = item.name.trim().toLowerCase();
      if (k.isNotEmpty) byName.putIfAbsent(k, () => item);
    }

    for (final c in customEntries) {
      indexItem(c.item);
    }
    for (final s in _builtInSupplementEntries) {
      indexItem(s.item);
    }
    for (final f in _builtInFruitEntries) {
      indexItem(f.item);
    }
    for (final a in assets) {
      indexItem(a.item);
    }

    final countsById = <String, int>{};
    final countsByName = <String, int>{};
    final latestByItemId = <String, DateTime>{};
    final countByItemId = <String, int>{};
    final matchedItems = <String, FoodLibraryItem>{};

    final slotCounts = <IntakeTypeEntity, Map<String, int>>{
      for (final t in IntakeTypeEntity.values) t: <String, int>{},
    };
    final slotLatest = <IntakeTypeEntity, Map<String, DateTime>>{
      for (final t in IntakeTypeEntity.values) t: <String, DateTime>{},
    };

    void recordHistory({
      required String? code,
      required String name,
      required DateTime at,
      IntakeTypeEntity? mealType,
    }) {
      final trimmedCode = code?.trim();
      final nameKey = name.trim().toLowerCase();
      if (trimmedCode != null && trimmedCode.isNotEmpty) {
        countsById[trimmedCode] = (countsById[trimmedCode] ?? 0) + 1;
      }
      if (nameKey.isNotEmpty) {
        countsByName[nameKey] = (countsByName[nameKey] ?? 0) + 1;
      }
      final hit =
          (trimmedCode != null && trimmedCode.isNotEmpty
              ? byId[trimmedCode]
              : null) ??
          (nameKey.isNotEmpty ? byName[nameKey] : null);
      if (hit == null) return;
      matchedItems[hit.id] = hit;
      countByItemId[hit.id] = (countByItemId[hit.id] ?? 0) + 1;
      final prev = latestByItemId[hit.id];
      if (prev == null || at.isAfter(prev)) {
        latestByItemId[hit.id] = at;
      }
      if (mealType != null) {
        final sc = slotCounts[mealType]!;
        final sl = slotLatest[mealType]!;
        sc[hit.id] = (sc[hit.id] ?? 0) + 1;
        final prevSlotAt = sl[hit.id];
        if (prevSlotAt == null || at.isAfter(prevSlotAt)) {
          sl[hit.id] = at;
        }
      }
    }

    if (mealHistory != null) {
      for (final h in mealHistory) {
        recordHistory(
          code: h.code,
          name: h.name,
          at: h.at,
          mealType: h.mealType,
        );
      }
    } else {
      for (final h in history) {
        recordHistory(code: h.code, name: h.name, at: h.at);
      }
    }

    updateUsageCounts(byId: countsById, byName: countsByName);

    final recentIds = latestByItemId.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final recent = recentIds
        .take(recentLimit)
        .map((e) => matchedItems[e.key]!)
        .toList(growable: false);
    final recentIdSet = {for (final item in recent) item.id};

    final freqIds = countByItemId.entries.toList()
      ..sort((a, b) {
        final cmp = b.value.compareTo(a.value);
        if (cmp != 0) return cmp;
        final ta = latestByItemId[a.key] ?? DateTime(2000);
        final tb = latestByItemId[b.key] ?? DateTime(2000);
        return tb.compareTo(ta);
      });
    final frequent = freqIds
        .where((e) => e.value >= 2 && !recentIdSet.contains(e.key))
        .take(frequentLimit)
        .map((e) => matchedItems[e.key]!)
        .toList(growable: false);

    final favorites = <FoodLibraryItem>[];
    for (final id in favs) {
      final item = byId[id];
      if (item != null) favorites.add(item);
    }

    // 参与补剂 timingTag 自动浮出的候选集合：仅限用户自建、收藏或近 30 天实际用过的补剂
    final relevantSupplements = <String, FoodLibraryItem>{};
    for (final c in customEntries) {
      if (c.item.isSupplement &&
          (c.item.timingTag?.trim().isNotEmpty ?? false)) {
        relevantSupplements[c.item.id] = c.item;
      }
    }
    for (final item in [...favorites, ...matchedItems.values]) {
      if (item.isSupplement && (item.timingTag?.trim().isNotEmpty ?? false)) {
        relevantSupplements.putIfAbsent(item.id, () => item);
      }
    }

    final isLateEvening = effectiveNow.hour >= 21 || effectiveNow.hour < 4;
    final byMealType = <IntakeTypeEntity, List<FoodLibraryItem>>{};

    for (final slot in IntakeTypeEntity.values) {
      final sc = slotCounts[slot]!;
      final sl = slotLatest[slot]!;
      final seen = <String>{};
      final result = <FoodLibraryItem>[];

      // 1) 手动打标置顶（自建/内置均支持，即便近期未吃过也保留在顶部）
      final pinned = <FoodLibraryItem>[];
      for (final entry in manualMealSlots.entries) {
        if (!entry.value.contains(slot)) continue;
        final item = byId[entry.key];
        if (item != null) pinned.add(item);
      }
      pinned.sort((a, b) {
        final cCmp = (sc[b.id] ?? 0).compareTo(sc[a.id] ?? 0);
        if (cCmp != 0) return cCmp;
        final totalCmp = (countByItemId[b.id] ?? 0).compareTo(
          countByItemId[a.id] ?? 0,
        );
        if (totalCmp != 0) return totalCmp;
        final ta = sl[a.id] ?? latestByItemId[a.id] ?? DateTime(2000);
        final tb = sl[b.id] ?? latestByItemId[b.id] ?? DateTime(2000);
        final tCmp = tb.compareTo(ta);
        return tCmp != 0 ? tCmp : a.name.compareTo(b.name);
      });
      for (final item in pinned) {
        if (seen.add(item.id)) result.add(item);
      }

      // 2) 近 30 天该餐次历史高频/最近
      final slotHistoryIds = sc.entries.toList()
        ..sort((a, b) {
          final cCmp = b.value.compareTo(a.value);
          if (cCmp != 0) return cCmp;
          final aTag = matchesTimingTagForMeal(
            matchedItems[a.key]?.timingTag,
            slot,
            now: effectiveNow,
          );
          final bTag = matchesTimingTagForMeal(
            matchedItems[b.key]?.timingTag,
            slot,
            now: effectiveNow,
          );
          if (aTag != bTag) return bTag ? 1 : -1;
          final ta = sl[a.key] ?? DateTime(2000);
          final tb = sl[b.key] ?? DateTime(2000);
          final tCmp = tb.compareTo(ta);
          if (tCmp != 0) return tCmp;
          return (countByItemId[b.key] ?? 0).compareTo(
            countByItemId[a.key] ?? 0,
          );
        });
      for (final entry in slotHistoryIds) {
        final item = matchedItems[entry.key];
        if (item != null && seen.add(item.id)) {
          result.add(item);
        }
      }

      // 3) 兼容补剂 timingTag 智能浮出（如睡前在 21:00 后/加餐、随餐在早午晚、练前练后在加餐）
      final taggedSupplements =
          <FoodLibraryItem>[
            for (final item in relevantSupplements.values)
              if (!seen.contains(item.id) &&
                  matchesTimingTagForMeal(
                    item.timingTag,
                    slot,
                    now: effectiveNow,
                  ))
                item,
          ]..sort((a, b) {
            if (isLateEvening) {
              final aBed = a.timingTag?.trim() == '睡前';
              final bBed = b.timingTag?.trim() == '睡前';
              if (aBed != bBed) return bBed ? 1 : -1;
            }
            final aFav = favs.contains(a.id);
            final bFav = favs.contains(b.id);
            if (aFav != bFav) return bFav ? 1 : -1;
            final cCmp = (countByItemId[b.id] ?? 0).compareTo(
              countByItemId[a.id] ?? 0,
            );
            if (cCmp != 0) return cCmp;
            if (a.isUserCustom != b.isUserCustom) {
              return b.isUserCustom ? 1 : -1;
            }
            return a.name.compareTo(b.name);
          });
      for (final item in taggedSupplements) {
        if (seen.add(item.id)) result.add(item);
      }

      byMealType[slot] = result.take(mealSlotLimit).toList(growable: false);
    }

    return (
      recent: recent,
      frequent: frequent,
      favorites: favorites,
      useCounts: countByItemId,
      byMealType: byMealType,
    );
  }

  /// 食物库页面检索与分类浏览：搜索按「匹配度 + 个人使用频次」排序，自定义库不再越级抢标准库精确命中。
  Future<List<FoodLibraryItem>> browse({
    String query = '',
    String filterKey = 'all',
    int limit = 100,
  }) async {
    final customEntries = await _getCustomEntries();
    final assets = await _ensureAssetLoaded();
    final favs = await getFavoriteIds();
    final q = query.trim().toLowerCase();

    if (q.isEmpty) {
      if (filterKey == 'supplement') {
        final allSupplements = [
          ...customEntries
              .where((c) => c.item.isSupplement || c.item.category == '补给品')
              .map((c) => c.item),
          ...builtInSupplements,
        ];
        return allSupplements.take(limit).toList();
      }
      final result = <FoodLibraryItem>[];
      final seen = <String>{};
      void addIfMatch(_CnFoodEntry entry) {
        if (result.length >= limit) return;
        if (!seen.contains(entry.item.id) &&
            _matchFilterEntry(entry, filterKey, favs)) {
          seen.add(entry.item.id);
          result.add(entry.item);
        }
      }

      // 1. 收藏置顶
      for (final c in customEntries) {
        if (favs.contains(c.item.id)) addIfMatch(c);
      }
      for (final s in _builtInSupplementEntries) {
        if (favs.contains(s.item.id)) addIfMatch(s);
      }
      for (final f in _builtInFruitEntries) {
        if (favs.contains(f.item.id)) addIfMatch(f);
      }
      for (final e in assets) {
        if (favs.contains(e.item.id)) addIfMatch(e);
      }
      // 2. 自建食物
      for (final c in customEntries) {
        addIfMatch(c);
      }
      // 3. 补给品 + 精选水果 + 精选常见中餐
      if (filterKey != 'custom') {
        for (final s in _builtInSupplementEntries) {
          addIfMatch(s);
        }
        for (final f in _builtInFruitEntries) {
          addIfMatch(f);
        }
        for (final e in assets) {
          if (e.item.isCurated) addIfMatch(e);
        }
        for (final e in assets) {
          if (!e.item.isCurated) addIfMatch(e);
        }
      }
      return result;
    }

    final scored = <({FoodLibraryItem item, int score})>[];
    final qCompact = q.replaceAll(RegExp(r'\s+'), '');
    final qUnits = qCompact.codeUnits;

    void scoreEntry(_CnFoodEntry entry) {
      if (!_matchFilterEntry(entry, filterKey, favs)) return;
      var score = _scoreQueryEntry(entry, q, qUnits);
      if (score > 0) {
        final item = entry.item;
        // 匹配度为主，叠加个人使用频次加权（0~22）与轻量收藏/自建平局加权，
        // 避免自建模糊条目越级抢跑标准库精确命中。
        score += _usageBoost(item);
        if (favs.contains(item.id)) score += 12;
        if (item.isUserCustom) score += 6;
        if (item.isSupplement) score += 8;
        if (item.isCurated) score += 8;
        scored.add((item: item, score: score));
      }
    }

    for (final c in customEntries) {
      scoreEntry(c);
    }
    if (filterKey != 'custom') {
      for (final s in _builtInSupplementEntries) {
        scoreEntry(s);
      }
      for (final f in _builtInFruitEntries) {
        scoreEntry(f);
      }
      final candidateIds = _candidateAssetIndices(qUnits);
      if (candidateIds != null) {
        for (var i = 0; i < candidateIds.length; i++) {
          scoreEntry(assets[candidateIds[i]]);
        }
      } else {
        for (final e in assets) {
          scoreEntry(e);
        }
      }
    }

    scored.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      if (byScore != 0) return byScore;
      final byLength = a.item.name.length.compareTo(b.item.name.length);
      return byLength != 0 ? byLength : a.item.id.compareTo(b.item.id);
    });
    return scored.take(limit).map((e) => e.item).toList();
  }

  static final _zhModifierPattern = RegExp(
    r'五常|东北|泰国|香米|去骨|带皮|原味|红烧|清炒|爆炒|香煎|水煮|清蒸|酱卤|麻辣|香辣|蒜蓉|黑椒|'
    r'中(?=[翅腿])|[段条块片丝丁粒糯嫩鲜香卤烤煎煮炖蒸炒]',
  );

  /// 全局餐食检索（供 AddMealScreen 与 AI 识餐调用）：用户自建 > 运动补给品 > 精选高频中餐 > 中国食物成分表。
  Future<List<MealEntity>> search(String query, {int limit = 25}) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final firstPass = await _searchCore(q, limit: limit);
    if (firstPass.isNotEmpty) return firstPass;

    // 针对中文复合词（如「鸡中翅」「糯鸡爪」「玉米段」「年糕条」「土豆块」「五常大米」），
    // 剥离部位/切法/产地修饰词后再检索一次，避免命中不到本土食材库而误落回无关远端调味料（如「鸡粉」）。
    final stripped = q.replaceAll(_zhModifierPattern, '').trim();
    if (stripped.length >= 2 && stripped != q) {
      return _searchCore(stripped, limit: limit);
    }
    return const [];
  }

  Future<List<MealEntity>> _searchCore(String q, {required int limit}) async {
    final customEntries = await _getCustomEntries();
    final entries = await _ensureAssetLoaded();

    final scored = <({MealEntity meal, int score})>[];
    final qUnits = q.replaceAll(RegExp(r'\s+'), '').codeUnits;

    for (final c in customEntries) {
      final score = _scoreQueryEntry(c, q, qUnits);
      if (score > 0) {
        scored.add((meal: c.meal, score: score + 6 + _usageBoost(c.item)));
      }
    }

    for (final s in _builtInSupplementEntries) {
      final score = _scoreQueryEntry(s, q, qUnits);
      if (score > 0) {
        scored.add((meal: s.meal, score: score + 10 + _usageBoost(s.item)));
      }
    }

    for (final f in _builtInFruitEntries) {
      final score = _scoreQueryEntry(f, q, qUnits);
      if (score > 0) {
        scored.add((meal: f.meal, score: score + 10 + _usageBoost(f.item)));
      }
    }

    final candidateIds = _candidateAssetIndices(qUnits);
    if (candidateIds != null) {
      for (var i = 0; i < candidateIds.length; i++) {
        final e = entries[candidateIds[i]];
        var score = _scoreQueryEntry(e, q, qUnits);
        if (score > 0) {
          if (e.item.isCurated) score += 8;
          score += _usageBoost(e.item);
          scored.add((meal: e.meal, score: score));
        }
      }
    } else {
      for (final e in entries) {
        var score = _scoreQueryEntry(e, q, qUnits);
        if (score > 0) {
          if (e.item.isCurated) score += 8;
          score += _usageBoost(e.item);
          scored.add((meal: e.meal, score: score));
        }
      }
    }

    scored.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      if (byScore != 0) return byScore;
      final byLength = (a.meal.name ?? '').length.compareTo(
        (b.meal.name ?? '').length,
      );
      return byLength != 0
          ? byLength
          : (a.meal.code ?? '').compareTo(b.meal.code ?? '');
    });
    return scored.take(limit).map((e) => e.meal).toList();
  }

  static bool _containsAny(String source, List<String> keywords) {
    for (final k in keywords) {
      if (source.contains(k)) return true;
    }
    return false;
  }

  static final _aliasSuffixPattern = RegExp(r'[（(\[［].*$');

  static int _formPenalty(_CnFoodEntry entry, String q) {
    final name = entry.nameLower;
    final cat = entry.categoryLower;
    var penalty = 0;
    if (!q.contains('油') &&
        (name.endsWith('油') || cat.contains('植物油') || cat.contains('油脂'))) {
      penalty += 45;
    }
    if (!q.contains('粉') &&
        !q.contains('淀粉') &&
        !q.contains('精') &&
        (name.endsWith('粉') || name.endsWith('淀粉') || name.endsWith('精'))) {
      penalty += 30;
    }
    if (!q.contains('干') &&
        !q.contains('脱水') &&
        (name.contains('脱水') ||
            name.contains('，干') ||
            name.contains('、干') ||
            name.contains('（干'))) {
      penalty += 20;
    }
    return penalty;
  }

  static int _scoreQueryEntry(_CnFoodEntry entry, String q, List<int> qUnits) {
    final nameLower = entry.nameLower;
    final tier = mealMatchTier(nameLower, q, baseName: entry.baseName);
    int rawScore;
    if (tier > 0) {
      // Keep each tier separate even after form penalties and personal boosts.
      rawScore = tier * 1000;
    } else if (entry.categoryLower.contains(q)) {
      rawScore = 45;
    } else if (qUnits.length >= 2) {
      // 按顺序子序列匹配，直接比较 UTF-16 codeUnits 避免循环内 String.fromCharCode 分配
      final targetUnits = entry.nameCodeUnits;
      var pos = 0;
      for (var i = 0; i < qUnits.length; i++) {
        final wanted = qUnits[i];
        var found = false;
        while (pos < targetUnits.length) {
          if (targetUnits[pos] == wanted) {
            pos++;
            found = true;
            break;
          }
          pos++;
        }
        if (!found) return 0;
      }
      rawScore = 48 - nameLower.length.clamp(0, 15);
    } else {
      return 0;
    }
    final adjusted = rawScore - _formPenalty(entry, q);
    return adjusted > 0 ? adjusted : 1;
  }
}

class _CnFoodEntry {
  final String nameLower;
  final String baseName;
  final String categoryLower;
  final List<int> nameCodeUnits;
  final int filterMask;
  final FoodLibraryItem item;
  final MealEntity meal;

  const _CnFoodEntry({
    required this.nameLower,
    required this.baseName,
    required this.categoryLower,
    required this.nameCodeUnits,
    required this.filterMask,
    required this.item,
    required this.meal,
  });
}
