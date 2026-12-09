import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/features/supplies/domain/supply_item.dart';

void main() {
  test('SupplyItem calculates remaining, low stock, days left, and json round-trip', () {
    final item = SupplyItem(
      id: 'whey_1',
      name: '乳清蛋白粉',
      category: '补剂',
      unit: 'g',
      capacity: 1000,
      consumePerUse: 30,
      usesPerDay: 2,
      thresholdQuantity: 200,
      consumedQuantity: 850,
      stocktakeAdjustment: 10,
      stockedAtMs: 1700000000000,
      lastCheckDateKey: '2026-11-29',
      checkedCountToday: 1,
    );

    expect(item.remainingQuantity, 140);
    expect(item.isLowStock, isTrue);
    expect(item.estimatedDaysLeft, 2);
    expect(item.checkedTodayFor('2026-11-29'), 1);
    expect(item.isDoneTodayFor('2026-11-29'), isFalse);
    expect(item.checkedTodayFor('2026-11-30'), 0);

    final restored = SupplyItem.fromJson(item.toJson());
    expect(restored.id, item.id);
    expect(restored.remainingQuantity, item.remainingQuantity);
    expect(restored.checkedCountToday, item.checkedCountToday);
  });

  test('selectAutoCheckInTargets prioritizes linkedFoodId and blocks compound false-match on single supplement', () {
    final d3 = SupplyItem(
      id: 'sup_d3',
      name: '维生素D3',
      category: '补剂',
      unit: '粒',
      capacity: 120,
      consumePerUse: 1,
      stockedAtMs: 1700000000000,
    );
    final customBound = SupplyItem(
      id: 'sup_ca_custom',
      name: '每日钙片简称',
      category: '补剂',
      unit: '片',
      capacity: 90,
      consumePerUse: 2,
      stockedAtMs: 1700000000000,
      linkedFoodId: 'user_food_d3k2ca',
      gramsPerUnit: 1.0,
    );

    // 1. Compound meal must NOT falsely hit single-ingredient 维生素D3 when no exact match exists
    final noFalseHit = SupplyItem.selectAutoCheckInTargets(
      [d3],
      '维生素D3+K2+钙片',
      mealCode: 'user_food_other',
    );
    expect(noFalseHit, isEmpty);

    // 2. linkedFoodId matches even when names differ completely
    final idHit = SupplyItem.selectAutoCheckInTargets(
      [d3, customBound],
      '维生素D3+K2+钙片',
      mealCode: 'user_food_d3k2ca',
    );
    expect(idHit.map((e) => e.id), equals(['sup_ca_custom']));
  });

  test('applyAutoCheckIn & applyAutoRollback scale cross-unit servings accurately', () {
    // 2 tablets = 2g -> gramsPerUnit = 1.0g/片
    final calcium = SupplyItem(
      id: 'sup_ca',
      name: '钙片',
      category: '补剂',
      unit: '片',
      capacity: 60,
      consumePerUse: 2,
      stockedAtMs: 1700000000000,
      gramsPerUnit: 1.0,
    );
    final afterLog = calcium.applyAutoCheckIn(
      amount: 2.0,
      unit: 'g',
      todayKey: '2026-12-09',
    );
    expect(afterLog.consumedQuantity, closeTo(2.0, 1e-6));
    expect(afterLog.remainingQuantity, closeTo(58.0, 1e-6));
    expect(afterLog.checkedCountToday, 1);

    final afterRollback = afterLog.applyAutoRollback(
      amount: 2.0,
      unit: 'g',
      todayKey: '2026-12-09',
    );
    expect(afterRollback.consumedQuantity, closeTo(0.0, 1e-6));
    expect(afterRollback.checkedCountToday, 0);

    // Without gramsPerUnit, falls back to servingGrams: 50g of 25g/pack nuts -> 2 packs!
    final nuts = SupplyItem(
      id: 'sup_nuts',
      name: '每日坚果',
      category: '食品',
      unit: '袋',
      capacity: 30,
      consumePerUse: 1,
      stockedAtMs: 1700000000000,
    );
    final nutsAfter = nuts.applyAutoCheckIn(
      amount: 50.0,
      unit: 'g',
      servingGrams: 25.0,
      todayKey: '2026-12-09',
    );
    expect(nutsAfter.consumedQuantity, closeTo(2.0, 1e-6));
    expect(nutsAfter.checkedCountToday, 2);
  });
}
