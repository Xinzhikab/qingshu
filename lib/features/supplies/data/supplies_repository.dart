import 'package:flutter/foundation.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:opennutritracker/features/supplies/domain/supply_item.dart';

/// 单次自动打卡/回退的结果摘要（供食物库秒记等界面给出即时库存反馈）。
class SupplyCheckInResult {
  final String name;
  final double delta;
  final String unit;
  final double remaining;

  const SupplyCheckInResult({
    required this.name,
    required this.delta,
    required this.unit,
    required this.remaining,
  });
}

/// 本地 Hive 持久化仓储：无需额外 TypeAdapter，直接以 JSON 字符串存储在 `SuppliesBox`。
class SuppliesRepository {
  static const _boxName = 'SuppliesBox';
  static const _seededKey = '__seeded_v1__';

  /// 任意位置（含食物库/食谱自动打卡）修改库存后递增，驱动日用页即时刷新。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);
  static List<SupplyItem>? _memoryCache;

  Box<String>? _box;

  Future<Box<String>> _openBox() async {
    if (_box != null && _box!.isOpen) return _box!;
    _box = await Hive.openBox<String>(_boxName);
    if (!_box!.containsKey(_seededKey) && _box!.isEmpty) {
      final now = DateTime.now().millisecondsSinceEpoch;
      final defaults = [
        SupplyItem(
          id: 'seed_whey',
          name: '乳清蛋白粉',
          category: '补剂',
          unit: 'g',
          capacity: 2270,
          consumePerUse: 30,
          usesPerDay: 1,
          thresholdQuantity: 300,
          consumedQuantity: 640,
          sortOrder: 0,
          stockedAtMs: now,
        ),
        SupplyItem(
          id: 'seed_vitamin',
          name: '复合维生素',
          category: '补剂',
          unit: '片',
          capacity: 120,
          consumePerUse: 1,
          usesPerDay: 2,
          thresholdQuantity: 20,
          consumedQuantity: 106,
          sortOrder: 1,
          stockedAtMs: now,
        ),
        SupplyItem(
          id: 'seed_creatine',
          name: '一水肌酸',
          category: '补剂',
          unit: 'g',
          capacity: 500,
          consumePerUse: 5,
          usesPerDay: 1,
          thresholdQuantity: 60,
          consumedQuantity: 180,
          sortOrder: 2,
          stockedAtMs: now,
        ),
        SupplyItem(
          id: 'seed_soda',
          name: '无糖苏打水',
          category: '饮品',
          unit: '瓶',
          capacity: 24,
          consumePerUse: 1,
          usesPerDay: 1,
          thresholdQuantity: 4,
          consumedQuantity: 21,
          sortOrder: 3,
          stockedAtMs: now,
        ),
      ];
      for (final item in defaults) {
        await _box!.put(item.id, item.toJson());
      }
      await _box!.put(_seededKey, '1');
      _memoryCache = null;
    }
    return _box!;
  }

  Future<List<SupplyItem>> loadAll() async {
    if (_memoryCache != null) return List<SupplyItem>.of(_memoryCache!);
    final box = await _openBox();
    final items = <SupplyItem>[];
    for (final key in box.keys) {
      if (key == _seededKey) continue;
      final raw = box.get(key);
      if (raw != null) {
        items.add(SupplyItem.fromJson(raw));
      }
    }
    items.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    _memoryCache = List<SupplyItem>.unmodifiable(items);
    return items;
  }

  Future<void> upsert(SupplyItem item) async {
    final box = await _openBox();
    await box.put(item.id, item.toJson());
    _memoryCache = null;
    revision.value++;
  }

  Future<void> delete(String id) async {
    final box = await _openBox();
    await box.delete(id);
    _memoryCache = null;
    revision.value++;
  }

  /// 合并同名自建食物时，将原绑定到 [fromFoodIds] 的日用品自动改绑到 [toFoodId]，避免联动失效。
  Future<int> remapLinkedFoodId({
    required Iterable<String> fromFoodIds,
    required String toFoodId,
  }) async {
    final fromSet = {
      for (final id in fromFoodIds)
        if (id.trim().isNotEmpty && id.trim() != toFoodId.trim()) id.trim(),
    };
    final targetId = toFoodId.trim();
    if (fromSet.isEmpty || targetId.isEmpty) return 0;
    final items = await loadAll();
    var updatedCount = 0;
    for (final item in items) {
      final linked = item.linkedFoodId?.trim();
      if (linked != null && fromSet.contains(linked)) {
        await upsert(item.copyWith(linkedFoodId: targetId));
        updatedCount++;
      }
    }
    return updatedCount;
  }

  Future<void> saveOrder(List<SupplyItem> ordered) async {
    final box = await _openBox();
    for (var i = 0; i < ordered.length; i++) {
      final updated = ordered[i].copyWith(sortOrder: i);
      await box.put(updated.id, updated.toJson());
    }
    _memoryCache = null;
    revision.value++;
  }

  /// 记录食物或食谱时自动匹配关联 ID 或同名日用品并打卡扣减库存，返回实际扣减明细。
  static Future<List<SupplyCheckInResult>> autoCheckInForMeal({
    String? mealCode,
    required String? mealName,
    required double amount,
    required String unit,
    double? servingGrams,
  }) async {
    final code = mealCode?.trim() ?? '';
    final raw = mealName?.trim() ?? '';
    if (code.isEmpty && raw.length < 2) return const [];

    final repo = SuppliesRepository();
    final items = await repo.loadAll();
    if (items.isEmpty) return const [];

    final targets = SupplyItem.selectAutoCheckInTargets(
      items,
      raw,
      mealCode: code,
    );
    if (targets.isEmpty) return const [];

    final todayKey = SupplyItem.todayDateKey();
    final results = <SupplyCheckInResult>[];
    for (final item in targets) {
      final calc = item.computeAutoDelta(
        amount: amount,
        unit: unit,
        servingGrams: servingGrams,
      );
      final updated = item.applyAutoCheckIn(
        amount: amount,
        unit: unit,
        todayKey: todayKey,
        servingGrams: servingGrams,
      );
      await repo.upsert(updated);
      results.add(
        SupplyCheckInResult(
          name: updated.name,
          delta: calc.delta,
          unit: updated.unit,
          remaining: updated.remainingQuantity,
        ),
      );
    }
    return results;
  }

  /// 删除今日误记餐食时，同步回退对应的日用库存与今日打卡次数。
  static Future<List<SupplyCheckInResult>> rollbackCheckInForMeal({
    String? mealCode,
    required String? mealName,
    required double amount,
    required String unit,
    double? servingGrams,
  }) async {
    final code = mealCode?.trim() ?? '';
    final raw = mealName?.trim() ?? '';
    if (code.isEmpty && raw.length < 2) return const [];

    final repo = SuppliesRepository();
    final items = await repo.loadAll();
    if (items.isEmpty) return const [];

    final targets = SupplyItem.selectAutoCheckInTargets(
      items,
      raw,
      mealCode: code,
    );
    if (targets.isEmpty) return const [];

    final todayKey = SupplyItem.todayDateKey();
    final results = <SupplyCheckInResult>[];
    for (final item in targets) {
      final calc = item.computeAutoDelta(
        amount: amount,
        unit: unit,
        servingGrams: servingGrams,
      );
      final updated = item.applyAutoRollback(
        amount: amount,
        unit: unit,
        todayKey: todayKey,
        servingGrams: servingGrams,
      );
      await repo.upsert(updated);
      results.add(
        SupplyCheckInResult(
          name: updated.name,
          delta: calc.delta,
          unit: updated.unit,
          remaining: updated.remainingQuantity,
        ),
      );
    }
    return results;
  }
}
