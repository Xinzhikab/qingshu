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

  bool isDoneTodayFor(String todayKey) => checkedTodayFor(todayKey) >= usesPerDay;

  int? get estimatedDaysLeft {
    final dailyUse = consumePerUse * usesPerDay;
    if (dailyUse <= 0) return null;
    return (remainingQuantity / dailyUse).floor();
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
