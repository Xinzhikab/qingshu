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
}
