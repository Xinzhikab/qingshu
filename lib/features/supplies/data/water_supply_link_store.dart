import 'dart:convert';

import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:opennutritracker/features/supplies/data/supplies_repository.dart';
import 'package:opennutritracker/features/supplies/domain/supply_item.dart';

/// 喝水档位与「日用」物品（如瓶装水/苏打水）自动扣减联动配置。
class WaterSupplyLinkConfig {
  final bool enabled;

  /// 水量档位(ml) -> 日用物品 ID（例如 550 -> 'seed_water_550'）。
  final Map<int, String> tierToSupplyId;

  const WaterSupplyLinkConfig({
    this.enabled = false,
    this.tierToSupplyId = const {},
  });

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'tierToSupplyId': {
          for (final e in tierToSupplyId.entries) '${e.key}': e.value,
        },
      };

  factory WaterSupplyLinkConfig.fromJson(Map<String, dynamic> map) {
    final rawMap = map['tierToSupplyId'];
    final parsed = <int, String>{};
    if (rawMap is Map) {
      for (final e in rawMap.entries) {
        final ml = int.tryParse(e.key.toString());
        final id = e.value?.toString().trim() ?? '';
        if (ml != null && ml > 0 && id.isNotEmpty) {
          parsed[ml] = id;
        }
      }
    }
    return WaterSupplyLinkConfig(
      enabled: map['enabled'] == true,
      tierToSupplyId: parsed,
    );
  }
}

class WaterSupplyLinkStore {
  static const _boxName = 'WaterSupplyLinkBox';
  static const _configKey = 'config_v1';
  static String? _lastDeductedSupplyId;

  static Future<Box<String>> _openBox() async {
    return Hive.openBox<String>(_boxName);
  }

  static Future<WaterSupplyLinkConfig> load() async {
    try {
      final box = await _openBox();
      final raw = box.get(_configKey);
      if (raw == null || raw.isEmpty) return const WaterSupplyLinkConfig();
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return WaterSupplyLinkConfig.fromJson(decoded);
      }
      return const WaterSupplyLinkConfig();
    } catch (_) {
      return const WaterSupplyLinkConfig();
    }
  }

  static Future<void> save(WaterSupplyLinkConfig config) async {
    final box = await _openBox();
    await box.put(_configKey, jsonEncode(config.toJson()));
  }

  /// 喝水记录时按档位自动扣除对应日用物品 1 次（返回扣减的物品名，未命中返回 null）。
  static Future<String?> deductForWaterMl(int ml) async {
    final cfg = await load();
    if (!cfg.enabled) {
      _lastDeductedSupplyId = null;
      return null;
    }
    final supplyId = cfg.tierToSupplyId[ml];
    if (supplyId == null || supplyId.isEmpty) {
      _lastDeductedSupplyId = null;
      return null;
    }

    final repo = SuppliesRepository();
    final items = await repo.loadAll();
    SupplyItem? target;
    for (final item in items) {
      if (item.id == supplyId) {
        target = item;
        break;
      }
    }
    if (target == null) {
      _lastDeductedSupplyId = null;
      return null;
    }

    final now = DateTime.now();
    final todayKey =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final prevTodayCount =
        target.lastCheckDateKey == todayKey ? target.checkedCountToday : 0;
    final updated = target.copyWith(
      consumedQuantity: target.consumedQuantity + target.consumePerUse,
      lastCheckDateKey: todayKey,
      checkedCountToday: prevTodayCount + 1,
    );
    await repo.upsert(updated);
    _lastDeductedSupplyId = target.id;
    return target.name;
  }

  /// 撤回上次喝水时同步撤销刚才那次日用扣减。
  static Future<void> undoLastDeduction() async {
    final supplyId = _lastDeductedSupplyId;
    if (supplyId == null) return;
    _lastDeductedSupplyId = null;

    final repo = SuppliesRepository();
    final items = await repo.loadAll();
    final now = DateTime.now();
    final todayKey =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    for (final item in items) {
      if (item.id == supplyId) {
        final todayCount =
            item.lastCheckDateKey == todayKey ? item.checkedCountToday : 0;
        final updated = item.copyWith(
          consumedQuantity:
              (item.consumedQuantity - item.consumePerUse).clamp(0.0, 999999.0),
          lastCheckDateKey: todayKey,
          checkedCountToday: todayCount > 0 ? todayCount - 1 : 0,
        );
        await repo.upsert(updated);
        break;
      }
    }
  }
}
