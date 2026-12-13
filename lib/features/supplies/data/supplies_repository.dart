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
    businessDate: businessDate, mealCode: mealCode, mealName: mealName,
    amount: amount, unit: unit, servingGrams: servingGrams,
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
    String? mealCode,
    String? mealName,
    double? amount,
    String unit = '',
    double? servingGrams,
  }) => _serial((box) async {
    final now = DateTime.now();
    final day = SupplyItem.todayDateKey(businessDate ?? now);
    final legacy = sourceRecordId == null;
    final id = sourceRecordId ?? 'local_${now.microsecondsSinceEpoch}_${_sequence++}';
    if (id.trim().isEmpty || sourceType.trim().isEmpty) throw ArgumentError();
    final key = _key(sourceType, id);
    if (box.containsKey(key)) return <SupplyCheckInResult>[];
    if (amount != null && (!amount.isFinite || amount <= 0)) {
      return <SupplyCheckInResult>[];
    }
    final targets = amount == null
        ? _items(box).where((item) => item.id == supplyId)
        : SupplyItem.selectAutoCheckInTargets(
            _items(box), mealName, mealCode: mealCode);
    final updates = <SupplyItem>[];
    final events = <Map<String, dynamic>>[];
    final results = <SupplyCheckInResult>[];
    for (final item in targets) {
      final calc = amount == null
          ? (delta: item.consumePerUse, checkIncrement: 1)
          : item.computeAutoDelta(amount: amount, unit: unit,
              servingGrams: servingGrams);
      if (calc.delta <= 0 || !calc.delta.isFinite) continue;
      final older = day.compareTo(item.lastCheckDateKey) < 0;
      final updated = item.copyWith(
        consumedQuantity: item.consumedQuantity + calc.delta,
        lastCheckDateKey: older ? null : day,
        checkedCountToday: older ? null :
            item.checkedTodayFor(day) + calc.checkIncrement,
      );
      updates.add(updated);
      results.add(_result(updated, calc.delta));
      events.add({
        'eventId': jsonEncode([sourceType, id, item.id]),
        'sourceType': sourceType, 'sourceRecordId': id, 'supplyId': item.id,
        'quantityDelta': calc.delta, 'checkCountDelta': calc.checkIncrement,
        'businessDate': day, 'createdAt': now.microsecondsSinceEpoch,
        'reversedAt': null,
        if (legacy) 'legacy': true,
        if (legacy && amount != null) ...{
          'mealCode': mealCode?.trim() ?? '', 'mealName': mealName?.trim(),
          'amount': amount, 'unit': unit,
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
        return (await _reverse(box, key)).isNotEmpty;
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
      return repo._reverse(box, key);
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
  }) => _serial((box) => _reverse(box, _key(sourceType, sourceRecordId)));

  Future<void> undoLastWater() => _serial((box) async {
    await _reverse(box, box.get(_lastWater));
  });

  Future<List<SupplyCheckInResult>> _reverse(Box<String> box, String? key) async {
    if (key == null || key.isEmpty) return [];
    final raw = box.get(key);
    if (raw == null) return [];
    final events = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
    if (events.first['reversedAt'] != null) return [];
    final now = DateTime.now().microsecondsSinceEpoch;
    final updates = <SupplyItem>[];
    final results = <SupplyCheckInResult>[];
    for (final e in events) {
      e['reversedAt'] = now;
      final data = box.get(e['supplyId']);
      if (data == null) continue;
      final item = SupplyItem.fromJson(data);
      final delta = (e['quantityDelta'] as num).toDouble();
      final count = e['checkCountDelta'] as int;
      final updated = item.copyWith(
        consumedQuantity: (item.consumedQuantity - delta).clamp(0.0, double.infinity),
        checkedCountToday: item.lastCheckDateKey == e['businessDate']
            ? (item.checkedCountToday - count).clamp(0, item.checkedCountToday)
            : null,
      );
      updates.add(updated);
      results.add(_result(updated, delta));
    }
    await _write(box, updates, {key: jsonEncode(events)});
    return results;
  }
}
