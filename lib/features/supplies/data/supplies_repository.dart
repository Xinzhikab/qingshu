import 'dart:convert';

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

/// Amounts have already been converted to grams or millilitres by the caller.
typedef SupplyMealPortion = ({
  String? code,
  String? name,
  double amount,
  String unit,
  double? servingGrams,
});

/// 本地 Hive 持久化仓储：无需额外 TypeAdapter，直接以 JSON 字符串存储在 `SuppliesBox`。
class SuppliesRepository {
  static const _boxName = 'SuppliesBox';
  static const _seededKey = '__seeded_v1__';

  /// 任意位置（含食物库/食谱自动打卡）修改库存后递增，驱动日用页即时刷新。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);
  static List<SupplyItem>? _memoryCache;

  static Box<String>? _box;

  Future<Box<String>> _openBox() async {
    if (_box != null && _box!.isOpen) return _box!;
    _memoryCache = null;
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

  // 所有实例共用队列。失败只传给本次调用方，不阻塞后续操作。
  static Future<void> _tail = Future.value();
  static const _prefix = '__supply_event__:';
  static int _sequence = 0;
  static const _lastWater = '__last_water__';

  Future<T> _serial<T>(Future<T> Function(Box<String>) action) {
    final result = _tail.then((_) async => action(await _openBox()));
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  List<SupplyItem> _items(Box<String> box) {
    if (_memoryCache != null) return _memoryCache!;
    final items = [
      for (final key in box.keys)
        if (key != _seededKey && key != _lastWater &&
            !key.toString().startsWith(_prefix))
          SupplyItem.fromJson(box.get(key)!),
    ]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    return _memoryCache = List.unmodifiable(items);
  }

  Future<List<SupplyItem>> loadAll() =>
      _serial((box) async => List.of(_items(box)));

  Future<void> _write(Box<String> box, Iterable<SupplyItem> items,
      [Map<String, String> metadata = const {}]) async {
    final updates = {for (final item in items) item.id: item};
    if (updates.isEmpty && metadata.isEmpty) return;
    await box.putAll({
      for (final item in updates.values) item.id: item.toJson(),
      ...metadata,
    });
    if (updates.isEmpty) return;
    final cache = _memoryCache;
    if (cache != null) {
      final merged = {for (final item in cache) item.id: item, ...updates};
      _memoryCache = List.unmodifiable(merged.values.toList()
        ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)));
    }
    revision.value++;
  }

  Future<void> upsert(SupplyItem item) => _serial((box) => _write(box, [item]));

  Future<void> delete(String id) => _serial((box) async {
    await box.delete(id);
    _memoryCache = null;
    revision.value++;
  });

  Future<void> _change(String id, SupplyItem Function(SupplyItem) apply) =>
      _serial((box) async {
        final raw = box.get(id);
        if (raw != null) await _write(box, [apply(SupplyItem.fromJson(raw))]);
      });

  // 编辑弹窗打开期间可能发生扣减、补货或盘点。
  Future<void> edit(SupplyItem item) => _change(item.id, (current) =>
      item.copyWith(
        capacity: current.capacity,
        consumedQuantity: current.consumedQuantity,
        stocktakeAdjustment: current.stocktakeAdjustment,
        checkedCountToday: current.checkedCountToday,
        lastCheckDateKey: current.lastCheckDateKey,
        stockedAtMs: current.stockedAtMs,
        sortOrder: current.sortOrder,
      ));

  Future<void> restock(String id, {double? amount}) => _change(id, (item) {
    final qty = amount ?? item.packageQuantity;
    if (!qty.isFinite || qty <= 0) throw ArgumentError.value(qty);
    return item.copyWith(
      capacity: item.capacity + qty,
      stockedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  });

  Future<void> stocktake(String id, double remaining) => _change(id, (item) {
    if (!remaining.isFinite || remaining < 0) throw ArgumentError.value(remaining);
    return item.copyWith(
      stocktakeAdjustment: item.capacity - item.consumedQuantity - remaining,
    );
  });

  Future<int> remapLinkedFoodId({
    required Iterable<String> fromFoodIds,
    required String toFoodId,
  }) => _serial((box) async {
    final to = toFoodId.trim();
    final from = fromFoodIds.map((id) => id.trim()).toSet()..removeAll(['', to]);
    if (to.isEmpty || from.isEmpty) return 0;
    final changed = [
      for (final item in _items(box))
        if (from.contains(item.linkedFoodId?.trim()))
          item.copyWith(linkedFoodId: to),
    ];
    await _write(box, changed);
    return changed.length;
  });

  Future<void> saveOrder(List<SupplyItem> ordered) => _serial((box) async {
    final positions = {for (final e in ordered.indexed) e.$2.id: e.$1};
    await _write(box, [
      for (final item in _items(box))
        if (positions.containsKey(item.id))
          item.copyWith(sortOrder: positions[item.id]),
    ]);
  });

  static String _key(String type, String id) =>
      _prefix + jsonEncode([type, id]);

  static SupplyCheckInResult _result(SupplyItem item, double delta) =>
      SupplyCheckInResult(name: item.name, delta: delta, unit: item.unit,
          remaining: item.remainingQuantity);

  Future<void> checkIn(String id, {DateTime? businessDate}) async {
    await _record(sourceType: 'manual', supplyId: id, businessDate: businessDate);
  }

  static Future<List<SupplyCheckInResult>> autoCheckInForMeal({
    String? mealCode,
    required String? mealName,
    required double amount,
    required String unit,
    double? servingGrams,
    String? sourceRecordId,
    DateTime? businessDate,
    String sourceType = 'meal',
  }) => SuppliesRepository()._record(
    sourceType: sourceType, sourceRecordId: sourceRecordId,
    businessDate: businessDate,
    intakeAmount: amount,
    portions: [
      (
        code: mealCode,
        name: mealName,
        amount: amount,
        unit: unit,
        servingGrams: servingGrams,
      ),
    ],
  );

  /// Each merged addition contributes only its increment to the same intake.
  Future<List<SupplyCheckInResult>> recordIntake({
    required String intakeId,
    required DateTime businessDate,
    required double? previousAmount,
    required double totalAmount,
    required List<SupplyMealPortion> portions,
  }) => _record(
    sourceType: 'meal',
    sourceRecordId: intakeId,
    businessDate: businessDate,
    previousAmount: previousAmount,
    intakeAmount: totalAmount,
    portions: portions,
  );

  Future<String?> recordWater(String? supplyId, {
    String? sourceRecordId, DateTime? businessDate,
  }) async {
    final results = await _record(sourceType: 'water', supplyId: supplyId,
        sourceRecordId: sourceRecordId, businessDate: businessDate);
    return results.firstOrNull?.name;
  }

  // 同一来源记录可能命中多个库存。流水与库存一起批量写入，
  // 已撤销流水也保留，避免迟到的重复请求重新扣减。
  Future<List<SupplyCheckInResult>> _record({
    required String sourceType,
    String? sourceRecordId,
    DateTime? businessDate,
    String? supplyId,
    double? intakeAmount,
    double? previousAmount,
    List<SupplyMealPortion>? portions,
  }) => _serial((box) async {
    final now = DateTime.now();
    final day = SupplyItem.todayDateKey(businessDate ?? now);
    final legacy = sourceRecordId == null;
    final id = sourceRecordId ?? 'local_${now.microsecondsSinceEpoch}_${_sequence++}';
    if (id.trim().isEmpty || sourceType.trim().isEmpty) throw ArgumentError();
    final key = _key(sourceType, id);
    final raw = box.get(key);
    final events = raw == null
        ? <Map<String, dynamic>>[]
        : (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
    if (events.isNotEmpty &&
        (previousAmount == null ||
            events.first['reversedAt'] != null ||
            events.first['intakeAmount'] != previousAmount)) {
      return <SupplyCheckInResult>[];
    }
    if (intakeAmount != null &&
        (!intakeAmount.isFinite || intakeAmount <= (previousAmount ?? 0))) {
      return <SupplyCheckInResult>[];
    }
    final items = _items(box);
    final deltas = <SupplyItem, double>{};
    if (portions == null) {
      for (final item in items.where((item) => item.id == supplyId)) {
        deltas[item] = item.consumePerUse;
      }
    } else {
      for (final food in portions) {
        final targets = SupplyItem.selectAutoCheckInTargets(
          items,
          food.name,
          mealCode: food.code,
        );
        for (final item in targets) {
          // A new log with no food ID has no proof it is the bound product.
          if (!legacy &&
              (food.code?.trim().isEmpty ?? true) &&
              (item.linkedFoodId?.trim().isNotEmpty ?? false)) {
            continue;
          }
          final calc = item.computeAutoDelta(
            amount: food.amount,
            unit: food.unit,
            servingGrams: food.servingGrams,
          );
          deltas[item] = (deltas[item] ?? 0) + calc.delta;
        }
      }
    }
    final updates = <SupplyItem>[];
    final results = <SupplyCheckInResult>[];
    final byId = {for (final e in events) e['supplyId']: e};
    for (final e in events) {
      e['intakeAmount'] = intakeAmount;
    }
    for (final entry in deltas.entries) {
      final item = entry.key;
      final delta = entry.value;
      if (delta <= 0 || !delta.isFinite) continue;
      final count = SupplyItem.checksFor(delta, item.consumePerUse);
      final older = day.compareTo(item.lastCheckDateKey) < 0;
      final updated = item.copyWith(
        consumedQuantity: item.consumedQuantity + delta,
        lastCheckDateKey: older ? null : day,
        checkedCountToday: older ? null : item.checkedTodayFor(day) + count,
      );
      updates.add(updated);
      results.add(_result(updated, delta));
      final existing = byId[item.id];
      if (existing != null) {
        existing.remove('rate');
        existing['quantityDelta'] = (existing['quantityDelta'] as num) + delta;
        existing['checkCountDelta'] =
            (existing['checkCountDelta'] as int) + count;
        continue;
      }
      events.add({
        'eventId': jsonEncode([sourceType, id, item.id]),
        'sourceType': sourceType, 'sourceRecordId': id, 'supplyId': item.id,
        'quantityDelta': delta, 'checkCountDelta': count,
        'businessDate': day, 'createdAt': now.microsecondsSinceEpoch,
        'reversedAt': null,
        if (intakeAmount != null) ...{
          'intakeAmount': intakeAmount,
          'perUse': item.consumePerUse,
        },
        if (legacy) 'legacy': true,
        if (legacy && portions != null) ...{
          'mealCode': portions.single.code?.trim() ?? '',
          'mealName': portions.single.name?.trim(),
          'amount': intakeAmount,
          'unit': portions.single.unit,
        },
      });
    }
    await _write(box, updates, {
      if (events.isNotEmpty) key: jsonEncode(events),
      if (sourceType == 'water' && legacy) _lastWater: events.isEmpty ? '' : key,
    });
    return results;
  });

  Future<bool> undoManual(String id, {DateTime? businessDate}) =>
      _serial((box) async {
        final day = SupplyItem.todayDateKey(businessDate);
        final raw = box.get(id);
        if (raw == null || SupplyItem.fromJson(raw).checkedTodayFor(day) <= 0) {
          return false;
        }
        final key = _latest(box, 'manual', (e) =>
            e['supplyId'] == id && e['businessDate'] == day);
        return (await _adjust(box, key)).isNotEmpty;
      });

  // 旧调用没有来源 ID，只回退当天参数相符的最近一笔旧接口流水。
  static Future<List<SupplyCheckInResult>> rollbackCheckInForMeal({
    String? mealCode,
    required String? mealName,
    required double amount,
    required String unit,
    double? servingGrams,
    String? sourceRecordId,
    DateTime? businessDate,
    String sourceType = 'meal',
  }) {
    final repo = SuppliesRepository();
    if (sourceRecordId != null) {
      return repo.reverseRecord(sourceType: sourceType,
          sourceRecordId: sourceRecordId);
    }
    return repo._serial((box) async {
      final day = SupplyItem.todayDateKey(businessDate);
      final code = mealCode?.trim() ?? '';
      final key = _latest(box, sourceType, (e) =>
          e['businessDate'] == day && e['mealCode'] == code &&
          (code.isNotEmpty || e['mealName'] == mealName?.trim()) &&
          e['amount'] == amount && e['unit'] == unit);
      return repo._adjust(box, key);
    });
  }

  static String? _latest(Box<String> box, String type,
      bool Function(Map<String, dynamic>) matches) {
    String? key;
    var newest = -1;
    final prefix = '$_prefix[${jsonEncode(type)},';
    for (final k in box.keys.whereType<String>()) {
      if (!k.startsWith(prefix)) continue;
      final e = (jsonDecode(box.get(k)!) as List).first as Map<String, dynamic>;
      if (e['legacy'] != true || e['reversedAt'] != null || !matches(e)) continue;
      final stamp = e['createdAt'] as int;
      if (stamp >= newest) {
        newest = stamp;
        key = k;
      }
    }
    return key;
  }

  Future<List<SupplyCheckInResult>> reverseRecord({
    required String sourceType,
    required String sourceRecordId,
  }) => _serial((box) => _adjust(box, _key(sourceType, sourceRecordId)));

  Future<void> undoLastWater() => _serial((box) async {
    await _adjust(box, box.get(_lastWater));
  });

  /// The primary intake write has already succeeded. A storage failure must
  /// not cause the UI to repeat that write or subtract the day's totals twice.
  static Future<void> onIntakeChanged(String id, {double? amount}) async {
    try {
      if (!Hive.isBoxOpen(_boxName) && !await Hive.boxExists(_boxName)) return;
      final repo = SuppliesRepository();
      if (amount == null) {
        await repo.reverseRecord(sourceType: 'meal', sourceRecordId: id);
      } else {
        await repo.resizeIntake(id, amount);
      }
    } catch (e) {
      debugPrint('Supply adjustment failed: ${e.runtimeType}');
    }
  }

  /// Update only a known local deduction. Legacy/imported rows without a
  /// matching ID cannot safely be inferred from food names or today's stock.
  Future<void> resizeIntake(String id, double amount) => _serial((box) async {
    if (!amount.isFinite || amount < 0) return;
    await _adjust(box, _key('meal', id), amount: amount);
  });

  /// Null means undo. A zero-sized edit keeps the rate for a later edit.
  Future<List<SupplyCheckInResult>> _adjust(
    Box<String> box,
    String? key, {
    double? amount,
  }) async {
    if (key == null || key.isEmpty) return [];
    final raw = box.get(key);
    if (raw == null) return [];
    final events = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
    if (events.isEmpty || events.first['reversedAt'] != null) return [];
    final oldAmount = events.first['intakeAmount'] as num?;
    if (amount != null && (oldAmount == null || oldAmount == amount)) return [];

    final now = DateTime.now().microsecondsSinceEpoch;
    final updates = <SupplyItem>[];
    final results = <SupplyCheckInResult>[];
    for (final e in events) {
      final oldDelta = (e['quantityDelta'] as num).toDouble();
      final oldCount = e['checkCountDelta'] as int;
      var delta = 0.0;
      var count = 0;
      if (amount == null) {
        e['reversedAt'] = now;
      } else {
        final rate = (e['rate'] ??= oldDelta / oldAmount!) as num;
        delta = amount * rate;
        count = SupplyItem.checksFor(delta, (e['perUse'] as num).toDouble());
        e['intakeAmount'] = amount;
        e['quantityDelta'] = delta;
        e['checkCountDelta'] = count;
      }

      final data = box.get(e['supplyId']);
      if (data == null) continue;
      final item = SupplyItem.fromJson(data);
      final remainingChecks = (item.checkedCountToday - oldCount).clamp(
        0,
        item.checkedCountToday,
      );
      final updated = item.copyWith(
        consumedQuantity: (item.consumedQuantity - oldDelta + delta).clamp(
          0.0,
          double.infinity,
        ),
        checkedCountToday: item.lastCheckDateKey == e['businessDate']
            ? remainingChecks + count
            : null,
      );
      updates.add(updated);
      results.add(_result(updated, oldDelta - delta));
    }
    await _write(box, updates, {key: jsonEncode(events)});
    return results;
  }
}
