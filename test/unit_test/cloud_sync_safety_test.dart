import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:opennutritracker/core/data/data_source/water_intake_data_source.dart';
import 'package:opennutritracker/core/data/dbo/water_intake_dbo.dart';
import 'package:opennutritracker/core/utils/hive_db_provider.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';
import 'package:opennutritracker/features/cloud_sync/data/cloud_sync_data_codec.dart';
import 'package:opennutritracker/features/cloud_sync/data/cloud_sync_service.dart';

class _Db extends Fake implements HiveDBProvider {
  @override
  final Box<WaterIntakeDBO> waterIntakeBox;
  _Db(this.waterIntakeBox);
}

class _FailAfterWrite extends WaterIntakeDataSource {
  _FailAfterWrite(super.db);
  @override
  Future<void> addAllEntries(List<WaterIntakeDBO> entries) async {
    await super.addAllEntries(entries);
    throw StateError('simulated storage failure');
  }
}

WaterIntakeDBO water(String id, int amount) => WaterIntakeDBO(
  id: id,
  dateTime: DateTime.utc(2026, 1, 1),
  amountMl: amount,
);

List<int> snapshot({
  int count = 4,
  bool invalid = false,
  bool duplicate = false,
  bool wallpaper = false,
}) {
  final bytes = utf8.encode(
    jsonEncode({
      'schemaVersion': 1,
      'appVersion': 'test',
      'deviceId': 'test',
      'exportedAt': '2026-01-01T00:00:00Z',
      'totalRecords': count + (wallpaper ? 1 : 0),
      'collections': {
        'water_intake': [
          {'id': 'a', 'payload': jsonEncode(water('a', 300))},
          {'id': duplicate ? 'a' : 'b', 'payload': jsonEncode(water('b', 500))},
        ],
        'meta': [
          {
            'id': 'food_favorites',
            'payload': jsonEncode({
              'ids': ['x'],
            }),
          },
          {
            'id': 'water_supply_link',
            'payload': jsonEncode({
              'enabled': invalid ? 'broken' : false,
              'tierToSupplyId': {},
            }),
          },
          if (wallpaper)
            {
              'id': 'wallpaper_config',
              'payload': jsonEncode({
                'wallpaperBlur': 0,
                'glassBlur': 0,
                'cardOpacity': 0.8,
                'navOpacity': 0.8,
                'overlayOpacity': 0.2,
              }),
            },
        ],
      },
    }),
  );
  return ZipEncoder().encode(
    Archive()..addFile(
      ArchiveFile('qingshu_cloud_snapshot_v1.json', bytes.length, bytes),
    ),
  );
}

void main() {
  const key = 'water_intake::a';
  const local = CloudSyncLocalRecord(
    collection: 'water_intake',
    recordId: 'a',
    payloadJson: '{}',
    contentHash: 'offline',
  );
  CloudSyncRemoteRecord remote(int revision, {bool deleted = false}) =>
      CloudSyncRemoteRecord(
        collection: 'water_intake',
        recordId: 'a',
        payloadJson: jsonEncode(water('a', 400)),
        updatedAt: 9999999999999,
        deleted: deleted,
        deviceId: 'other',
        revision: revision,
      );
  test('offline modification and deletion survive a newer remote edit', () {
    for (final here in [
      <String, CloudSyncLocalRecord>{key: local},
      <String, CloudSyncLocalRecord>{},
    ]) {
      expect(
        () => CloudSyncDataCodec.planMerge(
          baseline: {key: 'old'},
          local: here,
          remote: [remote(2)],
        ),
        throwsStateError,
      );
    }
    expect(
      () => CloudSyncDataCodec.planMerge(
        baseline: {key: 'old'},
        local: {key: local},
        remote: [remote(3, deleted: true)],
      ),
      throwsStateError,
    );
  });
  test(
    'unchanged local follows latest remote revision even after deletion',
    () {
      final plan = CloudSyncDataCodec.planMerge(
        baseline: {key: 'offline'},
        local: {key: local},
        remote: [remote(3), remote(2, deleted: true)],
      );
      expect(plan.writes.single.revision, 3);
    },
  );
  test(
    'pull only checkpoints delivered revisions, including concurrent writes',
    () async {
      final since = <int>[];
      final result = await CloudSyncService.pullPages(5, (cursor) async {
        since.add(cursor);
        return {
          'lastRevision': 10,
          'hasMore': cursor == 5,
          'records': [
            {
              'collection': 'water_intake',
              'recordId': 'a',
              'revision': cursor + 1,
              'payload': water('a', 300).toJson(),
            },
          ],
        };
      });
      expect(since, [5, 6]);
      expect(result.cursor, 7);
      expect(result.records.length, 2);
    },
  );
  test(
    'stalled pages or a cursor beyond delivered rows cannot be committed',
    () async {
      for (final cursor in [5, 10]) {
        await expectLater(
          CloudSyncService.pullPages(
            5,
            (_) async => {
              'lastRevision': 10,
              'cursorRevision': cursor,
              'hasMore': true,
              'records': [
                {
                  'collection': 'water_intake',
                  'recordId': 'a',
                  'revision': 6,
                  'payload': water('a', 300).toJson(),
                },
              ],
            },
          ),
          throwsA(isA<CloudSyncException>()),
        );
      }
    },
  );
  test('partial push and timeout never acknowledge the batch', () async {
    const change = CloudSyncChangeItem(
      collection: 'water_intake',
      recordId: 'a',
      payloadJson: '{}',
      updatedAt: 1,
      deleted: false,
    );
    for (final fail in ['skip', 'timeout', 'missing', 'ok']) {
      var cursor = 5;
      var calls = 0;
      final push = CloudSyncService.pushConfirmed(
        changes: [change, change],
        chunkSize: 1,
        send: (_) async {
          if (++calls == 2) {
            if (fail == 'timeout') throw const SocketException('offline');
            if (fail == 'missing') return {};
            if (fail == 'skip') {
              return {'applied': 0, 'skipped': 1, 'revision': 100};
            }
          }
          return {'applied': 1, 'skipped': 0, 'revision': 100};
        },
        commit: () async {
          cursor = 8;
        },
      );
      if (fail == 'ok') {
        expect(await push, 2);
      } else {
        await expectLater(push, throwsA(anything));
      }
      expect(cursor, fail == 'ok' ? 8 : 5);
    }
  });

  group('snapshot restore', () {
    late Directory temp;
    late _Db db;
    setUp(() async {
      temp = Directory.systemTemp.createTempSync('cloud-sync-');
      Hive.init(temp.path);
      if (!Hive.isAdapterRegistered(19)) {
        Hive.registerAdapter(WaterIntakeDBOAdapter());
      }
      db = _Db(await Hive.openBox<WaterIntakeDBO>('water'));
      await db.waterIntakeBox.put('a', water('a', 100));
      locator.registerSingleton<HiveDBProvider>(db);
      locator.registerSingleton<WaterIntakeDataSource>(
        WaterIntakeDataSource(db),
      );
    });
    tearDown(() async {
      await locator.reset();
      CnFoodDataSource.instance.resetForTest();
      await Hive.close();
      await temp.delete(recursive: true);
    });
    Future<int> restore(List<int> bytes) =>
        CloudSyncDataCodec.restoreFullSnapshotZipBytes(
          accountId: 'test',
          zipBytes: bytes,
        );
    void original() {
      expect(db.waterIntakeBox.length, 1);
      expect(db.waterIntakeBox.get('a')!.amountMl, 100);
    }

    test(
      'rejects truncated, incomplete, duplicate or malformed data before writes',
      () async {
        for (final bytes in [
          [1, 2, 3],
          snapshot(count: 5),
          snapshot(duplicate: true),
          snapshot(invalid: true),
        ]) {
          await expectLater(restore(bytes), throwsA(anything));
          original();
        }
      },
    );
    test(
      'late failure rolls back overwritten and newly inserted rows',
      () async {
        await locator.unregister<WaterIntakeDataSource>();
        locator.registerSingleton<WaterIntakeDataSource>(_FailAfterWrite(db));
        await expectLater(
          restore(snapshot()),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('已回滚'),
            ),
          ),
        );
        original();
      },
    );
    test(
      'late metadata failure preserves favorites in memory and Hive',
      () async {
        final foods = CnFoodDataSource.instance;
        await foods.setFavoriteIds({'original'});
        final wallpaper = await Hive.openBox<String>('WallpaperSettingsBox');
        await wallpaper.put('config_v1', '{');
        await expectLater(restore(snapshot(wallpaper: true)), throwsStateError);
        original();
        expect(await foods.getFavoriteIds(), {'original'});
        foods.resetForTest();
        expect(await foods.getFavoriteIds(), {'original'});
      },
    );
    test(
      'restoring twice is idempotent and does not mark restored data synced',
      () async {
        final bytes = snapshot();
        for (var n = 0; n < 2; n++) {
          expect(await restore(bytes), 4);
          expect(db.waterIntakeBox.length, 2);
          expect(db.waterIntakeBox.get('a')!.amountMl, 300);
          expect(db.waterIntakeBox.get('b')!.amountMl, 500);
          expect(await CnFoodDataSource.instance.getFavoriteIds(), {'x'});
          expect(
            (await Hive.openBox<String>('CloudSyncStateBox')).isEmpty,
            isTrue,
          );
        }
      },
    );
  });
}
