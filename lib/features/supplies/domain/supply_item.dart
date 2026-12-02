import 'dart:convert';

/// 移植自 LedgerLite 的「日用」打卡制高频消耗品模型：
/// 剩余量 = 入库容量 - 已打卡消耗量 - 手动盘点修正量。
class SupplyItem {
  final String id;
  final String name;
  final String category;
  final String unit;
  final double capacity;
  final double consumePerUse;
  final int usesPerDay;
  final double thresholdQuantity;
  final double consumedQuantity;
  final double stocktakeAdjustment;
  final int sortOrder;
  final int stockedAtMs;
  final String lastCheckDateKey;
  final int checkedCountToday;

  const SupplyItem({
    required this.id,
    required this.name,
    required this.category,
    required this.unit,
    required this.capacity,
    required this.consumePerUse,
    this.usesPerDay = 1,
    this.thresholdQuantity = 0,
    this.consumedQuantity = 0,
    this.stocktakeAdjustment = 0,
    this.sortOrder = 0,
    required this.stockedAtMs,
    this.lastCheckDateKey = '',
    this.checkedCountToday = 0,
  });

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

  /// 纯函数：从日用品列表中选择与本次饮食记录 [mealName] 自动联动打卡的目标项。
  /// 规则：
  /// 1. 存在标准化后完全同名的项时，只返回精确匹配项（绝不误伤更长名称的复合产品，
  ///    如吃「维生素D3」绝不误打卡「维生素D3钙片」）；
  /// 2. 无精确匹配时，仅允许「食物名包含日用品名」（如「XX品牌乳清蛋白粉」匹配「乳清蛋白粉」），
  ///    禁止反向子串匹配，且仅返回名称最长、最具体的一条。
  static List<SupplyItem> selectAutoCheckInTargets(
    List<SupplyItem> items,
    String? mealName,
  ) {
    final raw = mealName?.trim() ?? '';
    if (raw.length < 2 || items.isEmpty) return const [];
    final mealNorm = normalizeName(raw);
    if (mealNorm.length < 2) return const [];

    final exactMatches = <SupplyItem>[];
    for (final item in items) {
      final supNorm = normalizeName(item.name);
      if (supNorm.length >= 2 && supNorm == mealNorm) {
        exactMatches.add(item);
      }
    }
    if (exactMatches.isNotEmpty) return exactMatches;

    SupplyItem? best;
    var bestLen = 0;
    for (final item in items) {
      final supNorm = normalizeName(item.name);
      if (supNorm.length < 2) continue;
      if (mealNorm.contains(supNorm) && supNorm.length > bestLen) {
        best = item;
        bestLen = supNorm.length;
      }
    }
    return best != null ? [best] : const [];
  }

  /// 纯函数：计算自动打卡后的新库存状态（按单次消耗换算本次打卡次数）。
  SupplyItem applyAutoCheckIn({
    required double amount,
    required String unit,
    required String todayKey,
  }) {
    final sameUnit =
        this.unit.trim().toLowerCase() == unit.trim().toLowerCase() &&
        amount > 0;
    final delta = sameUnit ? amount : consumePerUse;
    final checkIncrement = (sameUnit && consumePerUse > 0)
        ? (amount / consumePerUse).round().clamp(1, 99)
        : 1;
    final nextChecked = checkedTodayFor(todayKey) + checkIncrement;
    return copyWith(
      consumedQuantity: consumedQuantity + delta,
      lastCheckDateKey: todayKey,
      checkedCountToday: nextChecked,
    );
  }

  SupplyItem copyWith({
    String? id,
    String? name,
    String? category,
    String? unit,
    double? capacity,
    double? consumePerUse,
    int? usesPerDay,
    double? thresholdQuantity,
    double? consumedQuantity,
    double? stocktakeAdjustment,
    int? sortOrder,
    int? stockedAtMs,
    String? lastCheckDateKey,
    int? checkedCountToday,
  }) {
    return SupplyItem(
      id: id ?? this.id,
      name: name ?? this.name,
      category: category ?? this.category,
      unit: unit ?? this.unit,
      capacity: capacity ?? this.capacity,
      consumePerUse: consumePerUse ?? this.consumePerUse,
      usesPerDay: usesPerDay ?? this.usesPerDay,
      thresholdQuantity: thresholdQuantity ?? this.thresholdQuantity,
      consumedQuantity: consumedQuantity ?? this.consumedQuantity,
      stocktakeAdjustment: stocktakeAdjustment ?? this.stocktakeAdjustment,
      sortOrder: sortOrder ?? this.sortOrder,
      stockedAtMs: stockedAtMs ?? this.stockedAtMs,
      lastCheckDateKey: lastCheckDateKey ?? this.lastCheckDateKey,
      checkedCountToday: checkedCountToday ?? this.checkedCountToday,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'category': category,
        'unit': unit,
        'capacity': capacity,
        'consumePerUse': consumePerUse,
        'usesPerDay': usesPerDay,
        'thresholdQuantity': thresholdQuantity,
        'consumedQuantity': consumedQuantity,
        'stocktakeAdjustment': stocktakeAdjustment,
        'sortOrder': sortOrder,
        'stockedAtMs': stockedAtMs,
        'lastCheckDateKey': lastCheckDateKey,
        'checkedCountToday': checkedCountToday,
      };

  factory SupplyItem.fromMap(Map<String, dynamic> map) => SupplyItem(
        id: map['id'] as String,
        name: map['name'] as String,
        category: (map['category'] as String?) ?? '日用',
        unit: (map['unit'] as String?) ?? '次',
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
      );

  String toJson() => jsonEncode(toMap());

  factory SupplyItem.fromJson(String source) =>
      SupplyItem.fromMap(jsonDecode(source) as Map<String, dynamic>);

  static String formatQty(double value) {
    if ((value - value.roundToDouble()).abs() < 0.001) {
      return value.round().toString();
    }
    return value.toStringAsFixed(1);
  }

  static String todayDateKey([DateTime? now]) {
    final d = now ?? DateTime.now();
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '${d.year}-$m-$day';
  }
}
