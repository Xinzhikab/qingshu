import 'package:flutter/foundation.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:opennutritracker/features/supplies/domain/supply_item.dart';

/// 本地 Hive 持久化仓储：无需额外 TypeAdapter，直接以 JSON 字符串存储在 `SuppliesBox`。
class SuppliesRepository {
  static const _boxName = 'SuppliesBox';
  static const _seededKey = '__seeded_v1__';

  /// 任意位置（含食物库/食谱自动打卡）修改库存后递增，驱动日用页即时刷新。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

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
    }
    return _box!;
  }

  Future<List<SupplyItem>> loadAll() async {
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
    return items;
  }

  Future<void> upsert(SupplyItem item) async {
    final box = await _openBox();
    await box.put(item.id, item.toJson());
    revision.value++;
  }

  Future<void> delete(String id) async {
    final box = await _openBox();
    await box.delete(id);
    revision.value++;
  }

  Future<void> saveOrder(List<SupplyItem> ordered) async {
    final box = await _openBox();
    for (var i = 0; i < ordered.length; i++) {
      final updated = ordered[i].copyWith(sortOrder: i);
      await box.put(updated.id, updated.toJson());
    }
    revision.value++;
  }

  /// 记录食物或食谱时自动匹配同名/包含关系的日用品并打卡扣减库存。
  static Future<void> autoCheckInForMeal({
    required String? mealName,
    required double amount,
    required String unit,
  }) async {
    final raw = mealName?.trim() ?? '';
    if (raw.length < 2) return;
    final mealNorm = _normalize(raw);
    if (mealNorm.length < 2) return;

    final repo = SuppliesRepository();
    final items = await repo.loadAll();
    if (items.isEmpty) return;

    final todayKey = SupplyItem.todayDateKey();
    final unitLower = unit.trim().toLowerCase();

    for (final item in items) {
      final supNorm = _normalize(item.name);
      if (supNorm.length < 2) continue;
      final matched = mealNorm == supNorm ||
          mealNorm.contains(supNorm) ||
          supNorm.contains(mealNorm);
      if (!matched) continue;

      final sameUnit = item.unit.trim().toLowerCase() == unitLower && amount > 0;
      final delta = sameUnit ? amount : item.consumePerUse;
      // 按单次消耗换算本次打卡次数（例如每次 2 片、记录 2 片 = 1 次；记录 4 片 = 2 次）
      final checkIncrement = (sameUnit && item.consumePerUse > 0)
          ? (amount / item.consumePerUse).round().clamp(1, 99)
          : 1;
      final nextChecked = item.checkedTodayFor(todayKey) + checkIncrement;
      final updated = item.copyWith(
        consumedQuantity: item.consumedQuantity + delta,
        lastCheckDateKey: todayKey,
        checkedCountToday: nextChecked,
      );
      await repo.upsert(updated);
    }
  }

  static String _normalize(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'\([^)]*\)|（[^）]*）|\s+'), '');
}
