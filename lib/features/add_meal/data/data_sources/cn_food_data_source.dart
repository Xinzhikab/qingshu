import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_nutriments_entity.dart';

/// 食物常用份量选项（如 1勺=30g、1碗=200g、1袋=40g）。
class FoodServingOption {
  final String label;
  final double grams;

  const FoodServingOption({required this.label, required this.grams});

  Map<String, dynamic> toMap() => {'l': label, 'g': grams};

  factory FoodServingOption.fromMap(Map<String, dynamic> map) => FoodServingOption(
        label: (map['l'] ?? '1份').toString(),
        grams: (map['g'] as num?)?.toDouble() ?? 100.0,
      );
}

/// 结构化微量元素解析与按比例放缩工具（兼容千分位逗号与中文前缀如「约1,000mg」）。
class MicroDoseParser {
  static final _numPattern = RegExp(r'(\d+(?:,\d+)*(?:\.\d+)?)\s*([a-zA-Zμµ%]+|[\u4e00-\u9fa5]+)?');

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
  final List<FoodServingOption> servings;
  final Map<String, String> micronutrients; // 补给品微量元素/核心成分（如 维D: 2000 IU, Omega-3: 1000 mg）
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
    this.servings = const [],
    this.micronutrients = const {},
    this.microBaseGrams,
    this.timingTag,
    this.notes,
    this.isUserCustom = false,
    this.isCurated = false,
    this.isSupplement = false,
  });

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

  MealEntity toMealEntity() {
    final primary = primaryServing;
    final hasServing = primary != null && primary.grams > 0;
    final brandLabel = (brand != null && brand!.isNotEmpty)
        ? '$brand · $category'
        : (isUserCustom
            ? '我的食物库 · $category'
            : (isSupplement ? '运动补给品 · $category' : '中国食物成分表 · $category'));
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
        sodium100: sodiumMg100 != null ? sodiumMg100! / 1000.0 : null,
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
      servings: [
        FoodServingOption(label: '1袋', grams: 10),
      ],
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
      servings: [
        FoodServingOption(label: '1勺', grams: 5),
      ],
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
      servings: [
        FoodServingOption(label: '1勺', grams: 7),
      ],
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
      servings: [
        FoodServingOption(label: '1勺', grams: 32),
      ],
      timingTag: '睡前',
      isSupplement: true,
      isCurated: true,
    ),
  ];

  /// 高频日常水果预设（带常见按个/根份量，避免搜「香蕉」等常见水果时被品种变体或「红香蕉苹果」干扰）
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
      servings: [
        FoodServingOption(label: '1碗(约10颗)', grams: 150),
      ],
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
      servings: [
        FoodServingOption(label: '1个(去皮)', grams: 180),
      ],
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
      servings: [
        FoodServingOption(label: '1个(去皮)', grams: 85),
      ],
      isCurated: true,
    ),
  ];

  List<_CnFoodEntry>? _assetEntries;
  Future<List<_CnFoodEntry>>? _loadingAsset;
  Box<String>? _customBox;
  Box<bool>? _favBox;
  List<FoodLibraryItem>? _customCache;
  Set<String>? _favIdsCache;

  Future<List<_CnFoodEntry>> _ensureAssetLoaded() {
    if (_assetEntries != null) return Future.value(_assetEntries!);
    return _loadingAsset ??= _loadFromAsset();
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
        if (box.get(key) == true) ids.add(key.toString());
      }
      _favIdsCache = ids;
      return ids;
    } catch (_) {
      return const {};
    }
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

  Future<List<FoodLibraryItem>> getCustomFoods() async {
    if (_customCache != null) return _customCache!;
    try {
      final box = await _openCustomBox();
      final items = <FoodLibraryItem>[];
      for (final raw in box.values) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          final item = FoodLibraryItem.fromCustomMap(decoded);
          if (item.id.isNotEmpty && item.name.isNotEmpty) {
            items.add(item);
          }
        }
      }
      _customCache = items.reversed.toList();
      return _customCache!;
    } catch (_) {
      return const [];
    }
  }

  Future<void> upsertCustomFood(FoodLibraryItem item) async {
    final box = await _openCustomBox();
    await box.put(item.id, jsonEncode(item.toMap()));
    _customCache = null;
  }

  Future<void> deleteCustomFood(String id) async {
    final box = await _openCustomBox();
    await box.delete(id);
    _customCache = null;
  }

  Future<List<_CnFoodEntry>> _loadFromAsset() async {
    try {
      final raw = await rootBundle.loadString(_assetPath);
      final list = jsonDecode(raw) as List<dynamic>;
      final parsed = <_CnFoodEntry>[];
      for (final item in list) {
        if (item is! Map<String, dynamic>) continue;
        final id = (item['id'] ?? '').toString();
        final name = (item['n'] ?? '').toString();
        if (id.isEmpty || name.isEmpty) continue;
        final category = (item['c'] ?? '中国食物成分表').toString();
        final foodItem = FoodLibraryItem(
          id: id,
          name: name,
          category: category,
          kcal100: (item['k'] as num?)?.toDouble() ?? 0.0,
          protein100: (item['p'] as num?)?.toDouble() ?? 0.0,
          fat100: (item['f'] as num?)?.toDouble() ?? 0.0,
          carbs100: (item['ch'] as num?)?.toDouble() ?? 0.0,
          isCurated: id.startsWith('cn_cur_'),
        );
        parsed.add(
          _CnFoodEntry(
            nameLower: name.toLowerCase(),
            categoryLower: category.toLowerCase(),
            item: foodItem,
            meal: foodItem.toMealEntity(),
          ),
        );
      }
      _assetEntries = parsed;
      return parsed;
    } catch (_) {
      _assetEntries = const [];
      return const [];
    }
  }

  /// 食物库页面检索与分类浏览：常用收藏 & 自建食物优先置顶。
  Future<List<FoodLibraryItem>> browse({
    String query = '',
    String filterKey = 'all',
    int limit = 100,
  }) async {
    final customs = await getCustomFoods();
    final assets = await _ensureAssetLoaded();
    final favs = await getFavoriteIds();
    final q = query.trim().toLowerCase();

    bool matchFilter(FoodLibraryItem item) {
      return switch (filterKey) {
        'favorite' => favs.contains(item.id),
        'custom' => item.isUserCustom,
        'supplement' => item.isSupplement || item.category == '补给品',
        'curated' => item.isCurated || item.isUserCustom,
        'staple' => _containsAny(item.category, const ['谷', '薯', '主食', '面', '米', '豆']),
        'protein' => _containsAny(item.category, const ['肉', '禽', '蛋', '奶', '乳', '鱼', '虾', '水产']),
        'veggie' => _containsAny(item.category, const ['菜', '果', '菌', '藻', '蔬']),
        'drink' => _containsAny(item.category, const ['饮', '茶', '零食', '坚果', '甜', '小吃']),
        _ => true,
      };
    }

    final allSupplements = [
      ...customs.where((c) => c.isSupplement || c.category == '补给品'),
      ...builtInSupplements,
    ];

    if (q.isEmpty) {
      if (filterKey == 'supplement') {
        return allSupplements.take(limit).toList();
      }
      final result = <FoodLibraryItem>[];
      final seen = <String>{};
      void addIfMatch(FoodLibraryItem item) {
        if (result.length >= limit) return;
        if (!seen.contains(item.id) && matchFilter(item)) {
          seen.add(item.id);
          result.add(item);
        }
      }

      // 1. 收藏置顶
      for (final c in customs) {
        if (favs.contains(c.id)) addIfMatch(c);
      }
      for (final s in builtInSupplements) {
        if (favs.contains(s.id)) addIfMatch(s);
      }
      for (final f in builtInCommonFruits) {
        if (favs.contains(f.id)) addIfMatch(f);
      }
      for (final e in assets) {
        if (favs.contains(e.item.id)) addIfMatch(e.item);
      }
      // 2. 自建食物
      for (final c in customs) {
        addIfMatch(c);
      }
      // 3. 补给品 + 精选水果 + 精选常见中餐
      if (filterKey != 'custom') {
        for (final s in builtInSupplements) {
          addIfMatch(s);
        }
        for (final f in builtInCommonFruits) {
          addIfMatch(f);
        }
        for (final e in assets) {
          if (e.item.isCurated) addIfMatch(e.item);
        }
        for (final e in assets) {
          if (!e.item.isCurated) addIfMatch(e.item);
        }
      }
      return result;
    }

    final scored = <({FoodLibraryItem item, int score})>[];
    final qChars = q.replaceAll(RegExp(r'\s+'), '').runes.toList();

    void scoreCandidate(FoodLibraryItem item) {
      if (!matchFilter(item)) return;
      final nameLower = item.name.toLowerCase();
      final catLower = '${item.category} ${item.brand ?? ''} ${item.timingTag ?? ''}'.toLowerCase();
      int score = _scoreQuery(nameLower, catLower, q, qChars);
      if (score > 0) {
        if (favs.contains(item.id)) score += 20;
        if (item.isUserCustom) score += 30;
        if (item.isSupplement) score += 15;
        if (item.isCurated) score += 12;
        scored.add((item: item, score: score));
      }
    }

    for (final c in customs) {
      scoreCandidate(c);
    }
    if (filterKey != 'custom') {
      for (final s in builtInSupplements) {
        scoreCandidate(s);
      }
      for (final f in builtInCommonFruits) {
        scoreCandidate(f);
      }
      for (final e in assets) {
        scoreCandidate(e.item);
      }
    }

    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored.take(limit).map((e) => e.item).toList();
  }

  /// 全局餐食检索（供 AddMealScreen 与 AI 识餐调用）：用户自建 > 运动补给品 > 精选高频中餐 > 中国食物成分表。
  Future<List<MealEntity>> search(String query, {int limit = 25}) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final customs = await getCustomFoods();
    final entries = await _ensureAssetLoaded();

    final scored = <({MealEntity meal, int score})>[];
    final qChars = q.replaceAll(RegExp(r'\s+'), '').runes.toList();

    for (final c in customs) {
      final score = _scoreQuery(
        c.name.toLowerCase(),
        '${c.category} ${c.brand ?? ''}'.toLowerCase(),
        q,
        qChars,
      );
      if (score > 0) {
        scored.add((meal: c.toMealEntity(), score: score + 30));
      }
    }

    for (final s in builtInSupplements) {
      final score = _scoreQuery(
        s.name.toLowerCase(),
        '${s.category} ${s.timingTag ?? ''}'.toLowerCase(),
        q,
        qChars,
      );
      if (score > 0) {
        scored.add((meal: s.toMealEntity(), score: score + 18));
      }
    }

    for (final f in builtInCommonFruits) {
      final score = _scoreQuery(
        f.name.toLowerCase(),
        f.category.toLowerCase(),
        q,
        qChars,
      );
      if (score > 0) {
        scored.add((meal: f.toMealEntity(), score: score + 18));
      }
    }

    for (final e in entries) {
      int score = _scoreQuery(e.nameLower, e.categoryLower, q, qChars);
      if (score > 0) {
        if (e.item.isCurated) score += 12;
        scored.add((meal: e.meal, score: score));
      }
    }

    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored.take(limit).map((e) => e.meal).toList();
  }

  static bool _containsAny(String source, List<String> keywords) {
    for (final k in keywords) {
      if (source.contains(k)) return true;
    }
    return false;
  }

  static final _aliasSuffixPattern = RegExp(r'[（(\[［].*$');

  static int _scoreQuery(
    String nameLower,
    String categoryLower,
    String q,
    List<int> qChars,
  ) {
    if (nameLower == q) return 140;
    final baseName = nameLower.replaceFirst(_aliasSuffixPattern, '').trim();
    if (baseName == q) return 125;
    if (nameLower.startsWith(q)) {
      return 100 - (nameLower.length - q.length).clamp(0, 20);
    }
    if (nameLower.contains(q)) {
      return 72 - (nameLower.length - q.length).clamp(0, 20);
    }
    if (categoryLower.contains(q)) return 45;
    if (qChars.length >= 2) {
      // 按顺序子序列匹配，避免无关词组零散命中
      int pos = 0;
      for (final r in qChars) {
        final idx = nameLower.indexOf(String.fromCharCode(r), pos);
        if (idx == -1) return 0;
        pos = idx + 1;
      }
      return 48 - nameLower.length.clamp(0, 15);
    }
    return 0;
  }
}

class _CnFoodEntry {
  final String nameLower;
  final String categoryLower;
  final FoodLibraryItem item;
  final MealEntity meal;

  const _CnFoodEntry({
    required this.nameLower,
    required this.categoryLower,
    required this.item,
    required this.meal,
  });
}
