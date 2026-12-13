import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';

/// 食物手动「常吃时段」标签存储（支持自建与内置标准食物/补剂，零新 `@HiveType`）：
/// - 持久化：`FoodLibraryMealSlotBox`（Hive `Box<String>`：`foodId -> ["breakfast", "snack"]`）
/// - 在食物库「常用」首屏中，打标项会在对应餐次区块置顶显示，与近 30 天历史自动统计去重合并。
class FoodMealSlotStore {
  FoodMealSlotStore._();

  static final FoodMealSlotStore instance = FoodMealSlotStore._();

  static const String boxName = 'FoodLibraryMealSlotBox';

  Box<String>? _box;
  Map<String, Set<IntakeTypeEntity>>? _cache;

  static String encodeSlot(IntakeTypeEntity slot) => switch (slot) {
        IntakeTypeEntity.breakfast => 'breakfast',
        IntakeTypeEntity.lunch => 'lunch',
        IntakeTypeEntity.dinner => 'dinner',
        IntakeTypeEntity.snack => 'snack',
      };

  static IntakeTypeEntity? decodeSlot(String raw) => switch (raw.trim()) {
        'breakfast' => IntakeTypeEntity.breakfast,
        'lunch' => IntakeTypeEntity.lunch,
        'dinner' => IntakeTypeEntity.dinner,
        'snack' => IntakeTypeEntity.snack,
        _ => null,
      };

  Future<Box<String>> _openBox() async {
    if (_box != null && _box!.isOpen) return _box!;
    _box = await Hive.openBox<String>(boxName);
    return _box!;
  }

  /// 加载全量 `foodId -> 常吃餐次集合`（优先命中内存缓存）。
  Future<Map<String, Set<IntakeTypeEntity>>> loadAll() async {
    if (_cache != null) {
      return {
        for (final entry in _cache!.entries)
          entry.key: Set<IntakeTypeEntity>.unmodifiable(entry.value),
      };
    }
    try {
      final box = await _openBox();
      final result = <String, Set<IntakeTypeEntity>>{};
      for (final entry in box.toMap().entries) {
        final key = entry.key.toString().trim();
        if (key.isEmpty) continue;
        final slots = _parseSlots(entry.value);
        if (slots.isNotEmpty) {
          result[key] = slots;
        }
      }
      _cache = result;
      return {
        for (final entry in result.entries)
          entry.key: Set<IntakeTypeEntity>.unmodifiable(entry.value),
      };
    } catch (_) {
      return const {};
    }
  }

  Set<IntakeTypeEntity> _parseSlots(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const {};
      final slots = <IntakeTypeEntity>{};
      for (final item in decoded) {
        final parsed = decodeSlot(item.toString());
        if (parsed != null) slots.add(parsed);
      }
      return slots;
    } catch (_) {
      return const {};
    }
  }

  Future<Set<IntakeTypeEntity>> getSlots(String foodId) async {
    final id = foodId.trim();
    if (id.isEmpty) return const {};
    final all = await loadAll();
    return all[id] ?? const {};
  }

  /// 覆盖设置某食物的常吃时段集合；传空集时自动移除键。
  Future<void> setSlots(String foodId, Set<IntakeTypeEntity> slots) async {
    final id = foodId.trim();
    if (id.isEmpty) return;
    final box = await _openBox();
    if (slots.isEmpty) {
      if (box.containsKey(id)) {
        await box.delete(id);
      }
    } else {
      final ordered = [
        for (final t in IntakeTypeEntity.values)
          if (slots.contains(t)) encodeSlot(t),
      ];
      await box.put(id, jsonEncode(ordered));
    }
    _cache = null;
  }

  Future<Set<IntakeTypeEntity>> toggleSlot(
    String foodId,
    IntakeTypeEntity slot,
  ) async {
    final current = Set<IntakeTypeEntity>.from(await getSlots(foodId));
    if (!current.add(slot)) {
      current.remove(slot);
    }
    await setSlots(foodId, current);
    return current;
  }

  Future<void> remove(String foodId) async {
    final id = foodId.trim();
    if (id.isEmpty) return;
    try {
      if (_box == null &&
          !Hive.isBoxOpen(boxName) &&
          !await Hive.boxExists(boxName)) {
        return;
      }
      final box = await _openBox();
      if (box.containsKey(id)) {
        await box.delete(id);
      }
      _cache = null;
    } catch (_) {}
  }

  /// 同名自建合并时并集继承被删条目的常吃时段标签。
  Future<void> mergeInto({
    required String keepId,
    required Iterable<String> removeIds,
  }) async {
    final targetKeep = keepId.trim();
    if (targetKeep.isEmpty) return;
    if (_box == null &&
        !Hive.isBoxOpen(boxName) &&
        !await Hive.boxExists(boxName)) {
      return;
    }
    final all = await loadAll();
    final merged = Set<IntakeTypeEntity>.from(all[targetKeep] ?? const {});
    var changed = false;
    for (final rawId in removeIds) {
      final rid = rawId.trim();
      if (rid.isEmpty || rid == targetKeep) continue;
      final donorSlots = all[rid];
      if (donorSlots == null || donorSlots.isEmpty) continue;
      final before = merged.length;
      merged.addAll(donorSlots);
      if (merged.length > before) changed = true;
    }
    if (changed) {
      await setSlots(targetKeep, merged);
    }
  }

  /// 预留给 2 号部门（WebDAV / 云同步）导出全量时段标签。
  Future<Map<String, List<String>>> exportAll() async {
    final all = await loadAll();
    return {
      for (final entry in all.entries)
        entry.key: [
          for (final t in IntakeTypeEntity.values)
            if (entry.value.contains(t)) encodeSlot(t),
        ],
    };
  }

  @visibleForTesting
  void resetForTest({Box<String>? box}) {
    _box = box;
    _cache = null;
  }
}
