import 'dart:convert';

import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';

/// 每种食物上次记录的数量 + 单位记录（S2「记住上次份量」）。
class LastPortionRecord {
  final double amount;
  final String unit;
  final int updatedAtMs;
  final bool isBaseAmount;

  const LastPortionRecord({
    required this.amount,
    required this.unit,
    required this.updatedAtMs,
    this.isBaseAmount = false,
  });

  String get formattedAmount {
    if (amount == amount.roundToDouble()) return amount.round().toString();
    final two = amount.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
    return two != '0' ? two : amount.toString();
  }

  Map<String, dynamic> toMap() => {
    'amount': amount,
    'rawInput': !isBaseAmount,
    'unit': unit,
    'updatedAtMs': updatedAtMs,
  };

  factory LastPortionRecord.fromMap(Map<String, dynamic> map) =>
      LastPortionRecord(
        isBaseAmount: map['rawInput'] != true,
        amount: (map['amount'] as num?)?.toDouble() ?? 100.0,
        unit: (map['unit'] as String?) ?? 'g',
        updatedAtMs: (map['updatedAtMs'] as num?)?.toInt() ?? 0,
      );
}

/// 轻量级 Hive 存储：按食物唯一标识记住上次选用的份量与单位，下次打开自动预填。
class LastPortionStore {
  static const _boxName = 'LastPortionBox';
  static Box<String>? _box;

  static Future<Box<String>> _openBox() async {
    if (_box != null && _box!.isOpen) return _box!;
    _box = await Hive.openBox<String>(_boxName);
    return _box!;
  }

  static String keyForMeal(MealEntity meal) {
    final code = meal.code?.trim() ?? '';
    if (code.isNotEmpty) return 'code:$code';
    final name = (meal.name ?? '').trim().toLowerCase();
    return name.isNotEmpty ? 'name:$name' : '';
  }

  static String keyForLibraryItem(FoodLibraryItem item) => 'code:${item.id}';

  static String nameKeyForLibraryItem(FoodLibraryItem item) =>
      'name:${item.name.trim().toLowerCase()}';

  static Future<void> save({
    required String key,
    required double amount,
    required String unit,
    String? fallbackNameKey,
  }) async {
    if (key.isEmpty || !amount.isFinite || amount <= 0 || unit.trim().isEmpty) {
      return;
    }
    try {
      final box = await _openBox();
      final payload = jsonEncode(
        LastPortionRecord(
          amount: amount,
          unit: unit.trim(),
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        ).toMap(),
      );
      await box.put(key, payload);
      if (fallbackNameKey != null &&
          fallbackNameKey.isNotEmpty &&
          fallbackNameKey != key) {
        await box.put(fallbackNameKey, payload);
      }
    } catch (_) {
      // 份量记忆为增强体验，写入失败不影响正常记餐
    }
  }

  static Future<LastPortionRecord?> load(
    String key, {
    String? fallbackNameKey,
  }) async {
    if (key.isEmpty && (fallbackNameKey == null || fallbackNameKey.isEmpty)) {
      return null;
    }
    try {
      final box = await _openBox();
      final raw = box.get(key) ??
          (fallbackNameKey != null ? box.get(fallbackNameKey) : null);
      if (raw == null || raw.isEmpty) return null;
      final parsed = LastPortionRecord.fromMap(
        jsonDecode(raw) as Map<String, dynamic>,
      );
      return parsed.amount > 0 ? parsed : null;
    } catch (_) {
      return null;
    }
  }

  /// 一次性加载全部食物的「上次份量」记录，供食物库列表零延迟展示默认份量与一键秒记。
  static Future<Map<String, LastPortionRecord>> loadAll() async {
    try {
      final box = await _openBox();
      final result = <String, LastPortionRecord>{};
      for (final key in box.keys) {
        final raw = box.get(key);
        if (raw == null || raw.isEmpty) continue;
        try {
          final parsed = LastPortionRecord.fromMap(
            jsonDecode(raw) as Map<String, dynamic>,
          );
          if (parsed.amount > 0) {
            result[key.toString()] = parsed;
          }
        } catch (_) {}
      }
      return result;
    } catch (_) {
      return const {};
    }
  }

  /// 仅删除指定食物唯一 ID（`code:$code`）的份量记忆，不影响同名其他食物。
  static Future<void> deleteByCode(String code) async {
    final trimmed = code.trim();
    if (trimmed.isEmpty) return;
    try {
      final box = await _openBox();
      await box.delete('code:$trimmed');
    } catch (_) {}
  }
}
