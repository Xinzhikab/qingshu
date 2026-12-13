import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:opennutritracker/features/supplies/data/supplies_repository.dart';
import 'package:opennutritracker/features/supplies/data/water_supply_link_store.dart';
import 'package:opennutritracker/features/supplies/domain/supply_item.dart';

void main() {
  late Directory temp;
  final repo = SuppliesRepository();
  const item = SupplyItem(
    id: 'test',
    name: '钙片',
    category: '补剂',
    unit: '片',
    capacity: 60,
    consumePerUse: 2,
    usesPerDay: 3,
    stockedAtMs: 1,
    linkedFoodId: 'food',
    gramsPerUnit: 1,
  );
  final day = DateTime(2026, 12, 12);
  final next = DateTime(2026, 12, 13);

  Future<SupplyItem> read() async =>
      (await repo.loadAll()).singleWhere((i) => i.id == item.id);

  Future<List<SupplyCheckInResult>> meal(String id) =>
      SuppliesRepository.autoCheckInForMeal(
        mealName: item.name,
        mealCode: 'food',
        amount: 4,
        unit: 'g',
        businessDate: day,
        sourceRecordId: id,
      );

  setUp(() async {
    temp = Directory.systemTemp.createTempSync('supplies_test_');
    Hive.init(temp.path);
    await repo.upsert(item);
  });

  tearDown(() async {
    await Hive.close();
    temp.deleteSync(recursive: true);
  });

  test('third check archives and manual undo reopens the day', () async {
    final key = SupplyItem.todayDateKey(day);
    await repo.checkIn(item.id, businessDate: day);
    await repo.checkIn(item.id, businessDate: day);
    expect((await read()).isDoneTodayFor(key), isFalse);
    await repo.checkIn(item.id, businessDate: day);
    expect((await read()).isDoneTodayFor(key), isTrue);
    expect(await repo.undoManual(item.id, businessDate: day), isTrue);
    expect((await read()).isDoneTodayFor(key), isFalse);
    expect((await read()).remainingQuantity, 56);
  });

  test('zero checks cannot undo yesterday or change revision', () async {
    await repo.checkIn(item.id, businessDate: day);
    final before = (await read()).toJson();
    final revision = SuppliesRepository.revision.value;
    expect(await repo.undoManual(item.id, businessDate: next), isFalse);
    expect((await read()).toJson(), before);
    expect(SuppliesRepository.revision.value, revision);
  });

  test('legacy capacity becomes fixed package size across restocks', () async {
    final old = item.toMap()..remove('packageQuantity');
    await repo.upsert(SupplyItem.fromMap(old));
    await repo.restock(item.id);
    expect((await read()).capacity, 120);
    await Hive.close();
    await repo.restock(item.id);
    expect((await read()).capacity, 180);
    expect((await read()).packageQuantity, 60);
  });

  test('multiple instances serialize deductions and stale edits', () async {
    await Future.wait([
      for (var i = 0; i < 20; i++)
        SuppliesRepository().checkIn(item.id, businessDate: day),
      repo.restock(item.id),
      repo.edit(item.copyWith(name: 'new')),
    ]);
    final result = await read();
    expect(result.checkedCountToday, 20);
    expect(result.remainingQuantity, 80);
    expect(result.name, 'new');
  });

  test('idempotent deduction and exact reversal survive reopen and edits', () async {
    await Future.wait([meal('a'), meal('a')]);
    expect((await read()).remainingQuantity, 56);
    expect(await repo.undoManual(item.id, businessDate: day), isFalse);
    await repo.edit(item.copyWith(
      gramsPerUnit: 2,
      consumePerUse: 5,
      linkedFoodId: 'different',
    ));
    await Hive.close();
    expect(await meal('a'), isEmpty);
    Future<List<SupplyCheckInResult>> undo() =>
        repo.reverseRecord(sourceType: 'meal', sourceRecordId: 'a');
    expect((await undo()).single.delta, 4);
    await Hive.close();
    expect(await undo(), isEmpty);
    expect(await meal('a'), isEmpty);
    expect((await read()).remainingQuantity, 60);
    expect((await read()).checkedCountToday, 0);
  });

  test('reversing yesterday leaves today intact', () async {
    await meal('a');
    await repo.checkIn(item.id, businessDate: next);
    await repo.reverseRecord(sourceType: 'meal', sourceRecordId: 'a');
    expect((await read()).checkedTodayFor(SupplyItem.todayDateKey(next)), 1);
    expect((await read()).remainingQuantity, 58);
  });

  test('water reversal targets original record after restart', () async {
    await WaterSupplyLinkStore.save(const WaterSupplyLinkConfig(
      enabled: true,
      tierToSupplyId: {500: 'test'},
    ));
    await WaterSupplyLinkStore.deductForWaterMl(500, sourceRecordId: 'a');
    await WaterSupplyLinkStore.deductForWaterMl(500, sourceRecordId: 'b');
    await Hive.close();
    await WaterSupplyLinkStore.undoLastDeduction(sourceRecordId: 'a');
    await WaterSupplyLinkStore.undoLastDeduction(sourceRecordId: 'a');
    expect((await read()).remainingQuantity, 58);
  });

  test('legacy meal rollback uses original quantity once', () async {
    await SuppliesRepository.autoCheckInForMeal(
      mealName: item.name, amount: 4, unit: 'g',
    );
    await repo.edit(item.copyWith(gramsPerUnit: 2));
    for (var i = 0; i < 2; i++) {
      await SuppliesRepository.rollbackCheckInForMeal(
        mealName: item.name, amount: 4, unit: 'g',
      );
    }
    expect((await read()).remainingQuantity, 60);
  });
}
