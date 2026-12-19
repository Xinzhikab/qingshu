import 'dart:convert';

/// 移植自 LedgerLite 的「日用」打卡制高频消耗品模型：
/// 剩余量 = 入库容量 - 已打卡消耗量 - 手动盘点修正量。
class SupplyItem {
  final String id;
  final String name;
  final String category;
  final String unit;
  final double capacity;
  final double packageQuantity;
  final double consumePerUse;
  final int usesPerDay;
  final double thresholdQuantity;
  final double consumedQuantity;
  final double stocktakeAdjustment;
  final int sortOrder;
  final int stockedAtMs;
  final String lastCheckDateKey;
  final int checkedCountToday;

  /// 可选绑定的食物库条目 ID（如 `user_food_xxx` / `cn_sup_creatine`），优先于名称模糊匹配。
  final String? linkedFoodId;

  /// 当日用品按离散单位（片/粒/袋/瓶）记账时，1 单位对应的克数/毫升数，供跨单位自动扣减精确折算。
  final double? gramsPerUnit;

  const SupplyItem({
    required this.id,
    required this.name,
    required this.category,
    required this.unit,
    required this.capacity,
    double? packageQuantity,
    required this.consumePerUse,
    this.usesPerDay = 1,
    this.thresholdQuantity = 0,
    this.consumedQuantity = 0,
    this.stocktakeAdjustment = 0,
    this.sortOrder = 0,
    required this.stockedAtMs,
    this.lastCheckDateKey = '',
    this.checkedCountToday = 0,
    this.linkedFoodId,
    this.gramsPerUnit,
  }) : packageQuantity = packageQuantity ?? capacity;

  double get remainingQuantity =>
      (capacity - consumedQuantity - stocktakeAdjustment).clamp(0.0, double.infinity);

  double get remainingRatio =>
      capacity <= 0 ? 0.0 : (remainingQuantity / capacity).clamp(0.0, 1.0);

  bool get isLowStock => remainingQuantity <= thresholdQuantity;

  int checkedTodayFor(String todayKey) =>
      lastCheckDateKey == todayKey ? checkedCountToday : 0;

  /// 当日完成判定：至少需要每日目标 ≥ 1 且今日打卡次数达到目标，避免 usesPerDay <= 0 时未打卡却误判已完成。
  bool isDoneTodayFor(String todayKey) =>
      usesPerDay > 0 && checkedTodayFor(todayKey) >= usesPerDay;

  int? get estimatedDaysLeft {
    final dailyUse = consumePerUse * usesPerDay;
    if (dailyUse <= 0 || !remainingQuantity.isFinite) return null;
    return (remainingQuantity / dailyUse).floor();
  }

  static final _normPattern = RegExp(r'\([^)]*\)|（[^）]*）|\s+');

  /// 标准化名称（小写、去括号规格与空白），供日用品自动打卡匹配复用。
  static String normalizeName(String s) =>
      s.toLowerCase().replaceAll(_normPattern, '');

  static bool _isCompoundName(String norm) =>
      norm.contains('+') ||
      norm.contains('＋') ||
      norm.contains('复合') ||
      norm.contains('综合');

  /// 纯函数：从日用品列表中选择与本次饮食记录自动联动打卡的目标项。
  /// 规则：
  /// 1. 优先匹配 [linkedFoodId] == [mealCode]（食物改名也不丢关联）；
  /// 2. 存在标准化后完全同名的项时，只返回精确匹配项；
  /// 3. 无精确匹配时，仅允许「食物名包含日用品名」，且复合产品名（含 `+` / `复合` / `综合`）
  ///    禁止模糊误扣单方补剂（如吃「维生素D3+K2+钙片」绝不误扣单方「维生素D3」）。
  static List<SupplyItem> selectAutoCheckInTargets(
    List<SupplyItem> items,
    String? mealName, {
    String? mealCode,
  }) {
    if (items.isEmpty) return const [];
    final code = mealCode?.trim() ?? '';
    if (code.isNotEmpty) {
      final idMatches = items
          .where((e) => (e.linkedFoodId?.trim() ?? '') == code)
          .toList(growable: false);
      if (idMatches.isNotEmpty) return idMatches;
      // Never fall back to a name when the explicit binding conflicts.
      items = items
          .where((e) => (e.linkedFoodId?.trim() ?? '').isEmpty)
          .toList();
    }

    final raw = mealName?.trim() ?? '';
    if (raw.length < 2) return const [];
    final mealNorm = normalizeName(raw);
    if (mealNorm.length < 2) return const [];

    final exactMatches = <SupplyItem>[];
    for (final item in items) {
      final supNorm = normalizeName(item.name);
      if (supNorm.length >= 2 && supNorm == mealNorm) {
        exactMatches.add(item);
      }
    }
    if (exactMatches.isNotEmpty) {
      return exactMatches.length == 1 ? exactMatches : const [];
    }

    final mealIsCompound = _isCompoundName(mealNorm);
    SupplyItem? best;
    var bestLen = 0;
    for (final item in items) {
      final supNorm = normalizeName(item.name);
      if (supNorm.length < 2) continue;
      if (mealIsCompound && !_isCompoundName(supNorm)) continue;
      if (!mealNorm.contains(supNorm)) continue;
      if (supNorm.length == bestLen) best = null;
      if (supNorm.length > bestLen) {
        best = item;
        bestLen = supNorm.length;
      }
    }
    return best != null ? [best] : const [];
  }

  /// 计算本次记餐对应的日用扣减量与打卡次数增量（支持跨单位按 `gramsPerUnit` 或 `servingGrams` 精确折算）。
  ({double delta, int checkIncrement}) computeAutoDelta({
    required double amount,
    required String unit,
    double? servingGrams,
  }) {
    final uLower = unit.trim().toLowerCase();
    final sameUnit = this.unit.trim().toLowerCase() == uLower && amount > 0;
    double delta;
    if (sameUnit) {
      delta = amount;
    } else if (amount > 0 &&
        (uLower == 'g' || uLower == 'ml') &&
        gramsPerUnit != null &&
        gramsPerUnit! > 0) {
      delta = amount / gramsPerUnit!;
    } else if (amount > 0 &&
        (uLower == 'g' || uLower == 'ml') &&
        servingGrams != null &&
        servingGrams > 0) {
      delta = amount / servingGrams * consumePerUse;
    } else {
      delta = consumePerUse;
    }
    if (amount <= 0 || !amount.isFinite || !delta.isFinite || delta <= 0) {
      return (delta: 0, checkIncrement: 0);
    }
    final checkIncrement = checksFor(delta, consumePerUse);
    return (delta: delta, checkIncrement: checkIncrement);
  }

  static int checksFor(double delta, double perUse) {
    if (delta <= 0) return 0;
    if (perUse <= 0) return 1;
    final count = (delta / perUse).round();
    return count < 1 ? 1 : count;
  }

  /// 纯函数：计算自动打卡后的新库存状态（按单次消耗换算本次打卡次数）。
  SupplyItem applyAutoCheckIn({
    required double amount,
    required String unit,
    required String todayKey,
    double? servingGrams,
  }) {
    final calc = computeAutoDelta(
      amount: amount,
      unit: unit,
      servingGrams: servingGrams,
    );
    final nextChecked = checkedTodayFor(todayKey) + calc.checkIncrement;
    return copyWith(
      consumedQuantity: consumedQuantity + calc.delta,
      lastCheckDateKey: todayKey,
      checkedCountToday: nextChecked,
    );
  }

  /// 纯函数：删除今日误记餐食时，同步回退对应的日用库存与今日打卡次数。
  SupplyItem applyAutoRollback({
    required double amount,
    required String unit,
    required String todayKey,
    double? servingGrams,
  }) {
    final calc = computeAutoDelta(
      amount: amount,
      unit: unit,
      servingGrams: servingGrams,
    );
    final nextConsumed =
        (consumedQuantity - calc.delta).clamp(0.0, double.infinity);
    final currentChecked = checkedTodayFor(todayKey);
    final nextChecked =
        (currentChecked - calc.checkIncrement).clamp(0, 999);
    return copyWith(
      consumedQuantity: nextConsumed,
      lastCheckDateKey: lastCheckDateKey == todayKey ? todayKey : lastCheckDateKey,
      checkedCountToday:
          lastCheckDateKey == todayKey ? nextChecked : checkedCountToday,
    );
  }

  SupplyItem copyWith({
    String? id,
    String? name,
    String? category,
    String? unit,
    double? capacity,
    double? packageQuantity,
    double? consumePerUse,
    int? usesPerDay,
    double? thresholdQuantity,
    double? consumedQuantity,
    double? stocktakeAdjustment,
    int? sortOrder,
    int? stockedAtMs,
    String? lastCheckDateKey,
    int? checkedCountToday,
    String? linkedFoodId,
    bool clearLinkedFoodId = false,
    double? gramsPerUnit,
    bool clearGramsPerUnit = false,
  }) {
    return SupplyItem(
      id: id ?? this.id,
      name: name ?? this.name,
      category: category ?? this.category,
      unit: unit ?? this.unit,
      capacity: capacity ?? this.capacity,
      packageQuantity: packageQuantity ?? this.packageQuantity,
      consumePerUse: consumePerUse ?? this.consumePerUse,
      usesPerDay: usesPerDay ?? this.usesPerDay,
      thresholdQuantity: thresholdQuantity ?? this.thresholdQuantity,
      consumedQuantity: consumedQuantity ?? this.consumedQuantity,
      stocktakeAdjustment: stocktakeAdjustment ?? this.stocktakeAdjustment,
      sortOrder: sortOrder ?? this.sortOrder,
      stockedAtMs: stockedAtMs ?? this.stockedAtMs,
      lastCheckDateKey: lastCheckDateKey ?? this.lastCheckDateKey,
      checkedCountToday: checkedCountToday ?? this.checkedCountToday,
      linkedFoodId:
          clearLinkedFoodId ? null : (linkedFoodId ?? this.linkedFoodId),
      gramsPerUnit:
          clearGramsPerUnit ? null : (gramsPerUnit ?? this.gramsPerUnit),
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'category': category,
        'unit': unit,
        'capacity': capacity,
        'packageQuantity': packageQuantity,
        'consumePerUse': consumePerUse,
        'usesPerDay': usesPerDay,
        'thresholdQuantity': thresholdQuantity,
        'consumedQuantity': consumedQuantity,
        'stocktakeAdjustment': stocktakeAdjustment,
        'sortOrder': sortOrder,
        'stockedAtMs': stockedAtMs,
        'lastCheckDateKey': lastCheckDateKey,
        'checkedCountToday': checkedCountToday,
        if (linkedFoodId != null && linkedFoodId!.isNotEmpty)
          'linkedFoodId': linkedFoodId,
        if (gramsPerUnit != null && gramsPerUnit! > 0)
          'gramsPerUnit': gramsPerUnit,
      };

  factory SupplyItem.fromMap(Map<String, dynamic> map) => SupplyItem(
        id: map['id'] as String,
        name: map['name'] as String,
        category: (map['category'] as String?) ?? '日用',
        unit: (map['unit'] as String?) ?? '次',
        packageQuantity: (map['packageQuantity'] as num?)?.toDouble(),
        capacity: (map['capacity'] as num?)?.toDouble() ?? 0.0,
        consumePerUse: (map['consumePerUse'] as num?)?.toDouble() ?? 1.0,
        usesPerDay: (map['usesPerDay'] as num?)?.toInt() ?? 1,
        thresholdQuantity: (map['thresholdQuantity'] as num?)?.toDouble() ?? 0.0,
        consumedQuantity: (map['consumedQuantity'] as num?)?.toDouble() ?? 0.0,
        stocktakeAdjustment: (map['stocktakeAdjustment'] as num?)?.toDouble() ?? 0.0,
        sortOrder: (map['sortOrder'] as num?)?.toInt() ?? 0,
        stockedAtMs: (map['stockedAtMs'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch,
        lastCheckDateKey: (map['lastCheckDateKey'] as String?) ?? '',
        checkedCountToday: (map['checkedCountToday'] as num?)?.toInt() ?? 0,
        linkedFoodId: map['linkedFoodId']?.toString(),
        gramsPerUnit: (map['gramsPerUnit'] as num?)?.toDouble(),
      );

  String toJson() => jsonEncode(toMap());

  factory SupplyItem.fromJson(String source) =>
      SupplyItem.fromMap(jsonDecode(source) as Map<String, dynamic>);

  static String formatQty(double value) {
    final rounded = double.parse(value.toStringAsFixed(4));
    return inputQty(rounded == 0 ? value : rounded);
  }

  // Keep editable portions exact even when the display is rounded.
  static String inputQty(double value) {
    return value.toString().replaceFirst(RegExp(r'\.0$'), '');
  }

  static String todayDateKey([DateTime? now]) {
    final d = now ?? DateTime.now();
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '${d.year}-$m-$day';
  }
}
