import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/food_library/data/food_addon_option.dart';

/// 每种食物上次记录的数量 + 单位 + 可选口味/调料包记忆（S2「记住上次份量」）。
class LastPortionRecord {
  final double amount;
  final String unit;
  final int updatedAtMs;
  final bool isBaseAmount;
  final String? addonId;
  final double addonMultiplier;

  const LastPortionRecord({
    required this.amount,
    required this.unit,
    required this.updatedAtMs,
    this.isBaseAmount = false,
    this.addonId,
    this.addonMultiplier = 1.0,
  });

  String get formattedAmount {
    if (amount == amount.roundToDouble()) return amount.round().toString();
    final two = amount.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
    return two != '0' ? two : amount.toString();
  }

  /// 根据当前食物挂载的口味列表安全解析上次选中的调料包；若口味已删或未选，返回 `null`。
  FoodAddonOption? resolveAddon(List<FoodAddonOption> available) {
    final targetId = addonId?.trim();
    if (targetId == null || targetId.isEmpty || available.isEmpty) return null;
    for (final opt in available) {
      if (opt.id == targetId) return opt;
    }
    return null;
  }

  double get effectiveAddonMultiplier =>
      (addonMultiplier.isFinite && addonMultiplier > 0)
          ? addonMultiplier
          : 1.0;

  Map<String, dynamic> toMap() => {
        'amount': amount,
        'rawInput': !isBaseAmount,
        'unit': unit,
        'updatedAtMs': updatedAtMs,
        if (addonId != null && addonId!.trim().isNotEmpty) ...{
          'addonId': addonId!.trim(),
          'addonMult': effectiveAddonMultiplier,
        },
      };

  factory LastPortionRecord.fromMap(Map<String, dynamic> map) {
    final rawAddonId = map['addonId']?.toString().trim();
    final rawMult = (map['addonMult'] as num?)?.toDouble() ?? 1.0;
    return LastPortionRecord(
      isBaseAmount: map['rawInput'] != true,
      amount: (map['amount'] as num?)?.toDouble() ?? 100.0,
      unit: (map['unit'] as String?) ?? 'g',
      updatedAtMs: (map['updatedAtMs'] as num?)?.toInt() ?? 0,
      addonId: (rawAddonId != null && rawAddonId.isNotEmpty)
          ? rawAddonId
          : null,
      addonMultiplier: (rawMult.isFinite && rawMult > 0) ? rawMult : 1.0,
    );
  }
}

/// 轻量级 Hive 存储：按食物唯一标识记住上次选用的份量、单位与可选口味/调料包，下次打开自动预填。
class LastPortionStore {
  static const _boxName = 'LastPortionBox';
  static Box<String>? _box;
  static Future<void> _writeQueue = Future<void>.value();

  static Future<Box<String>> _openBox() async {
    if (_box != null && _box!.isOpen) return _box!;
    _box = await Hive.openBox<String>(_boxName);
    return _box!;
  }

  static Future<void> _enqueueWrite(Future<void> Function() task) {
    final next = _writeQueue.then((_) => task()).catchError((_) {});
    _writeQueue = next;
    return next;
  }

  @visibleForTesting
  static void resetForTest({Box<String>? box}) {
    _box = box;
    _writeQueue = Future<void>.value();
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
    String? addonId,
    double addonMultiplier = 1.0,
    bool setAddon = false,
  }) {
    if (key.isEmpty || !amount.isFinite || amount <= 0 || unit.trim().isEmpty) {
      return Future<void>.value();
    }
    return _enqueueWrite(() async {
      try {
        final box = await _openBox();
        String? resolvedAddonId;
        double resolvedAddonMult = 1.0;
        if (setAddon) {
          final trimmed = addonId?.trim();
          if (trimmed != null && trimmed.isNotEmpty) {
            resolvedAddonId = trimmed;
            resolvedAddonMult =
                (addonMultiplier.isFinite && addonMultiplier > 0)
                    ? addonMultiplier
                    : 1.0;
          }
        } else {
          // 保留既有口味记忆，防止无口味感知的旧调用方（如 MealDetailBloc）覆盖清空
          final existingRaw = box.get(key);
          if (existingRaw != null && existingRaw.isNotEmpty) {
            try {
              final existing = LastPortionRecord.fromMap(
                jsonDecode(existingRaw) as Map<String, dynamic>,
              );
              resolvedAddonId = existing.addonId;
              resolvedAddonMult = existing.effectiveAddonMultiplier;
            } catch (_) {}
          }
        }
        final payload = jsonEncode(
          LastPortionRecord(
            amount: amount,
            unit: unit.trim(),
            updatedAtMs: DateTime.now().millisecondsSinceEpoch,
            addonId: resolvedAddonId,
            addonMultiplier: resolvedAddonMult,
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
    });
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
