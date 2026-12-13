import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:opennutritracker/core/data/data_source/config_data_source.dart';
import 'package:opennutritracker/core/data/data_source/custom_activity_template_dbo.dart';
import 'package:opennutritracker/core/data/data_source/custom_meal_data_source.dart';
import 'package:opennutritracker/core/data/data_source/intake_data_source.dart';
import 'package:opennutritracker/core/data/data_source/recipe_data_source.dart';
import 'package:opennutritracker/core/data/data_source/tracked_day_data_source.dart';
import 'package:opennutritracker/core/data/data_source/user_activity_data_source.dart';
import 'package:opennutritracker/core/data/data_source/user_activity_dbo.dart';
import 'package:opennutritracker/core/data/data_source/user_data_source.dart';
import 'package:opennutritracker/core/data/data_source/water_intake_data_source.dart';
import 'package:opennutritracker/core/data/data_source/weight_log_data_source.dart';
import 'package:opennutritracker/core/data/dbo/calories_profile_dbo.dart';
import 'package:opennutritracker/core/data/dbo/config_dbo.dart';
import 'package:opennutritracker/core/data/dbo/fasting_session_dbo.dart';
import 'package:opennutritracker/core/data/dbo/favourite_meal_dbo.dart';
import 'package:opennutritracker/core/data/dbo/intake_dbo.dart';
import 'package:opennutritracker/core/data/dbo/meal_dbo.dart';
import 'package:opennutritracker/core/data/dbo/recipe_dbo.dart';
import 'package:opennutritracker/core/data/dbo/tracked_day_dbo.dart';
import 'package:opennutritracker/core/data/dbo/user_dbo.dart';
import 'package:opennutritracker/core/data/dbo/user_gender_dbo.dart';
import 'package:opennutritracker/core/data/dbo/user_pal_dbo.dart';
import 'package:opennutritracker/core/data/dbo/user_weight_goal_dbo.dart';
import 'package:opennutritracker/core/data/dbo/water_intake_dbo.dart';
import 'package:opennutritracker/core/data/dbo/weight_log_dbo.dart';
import 'package:opennutritracker/core/data/repository/custom_activity_template_repository.dart';
import 'package:opennutritracker/core/utils/extensions.dart';
import 'package:opennutritracker/core/utils/hive_db_provider.dart';
import 'package:opennutritracker/core/utils/local_avatar_store.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/reload_diary_and_trends.dart';
import 'package:opennutritracker/core/utils/wallpaper_provider.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';
import 'package:opennutritracker/features/fasting/data/data_source/fasting_data_source.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/profile/presentation/bloc/profile_bloc.dart';
import 'package:opennutritracker/features/settings/data/app_update_service.dart';
import 'package:opennutritracker/features/supplies/data/supplies_repository.dart';
import 'package:opennutritracker/features/supplies/data/water_supply_link_store.dart';
import 'package:opennutritracker/features/supplies/domain/supply_item.dart';

/// 单条本地待同步记录。
class CloudSyncLocalRecord {
  final String collection;
  final String recordId;
  final String payloadJson;
  final String contentHash;

  const CloudSyncLocalRecord({
    required this.collection,
    required this.recordId,
    required this.payloadJson,
    required this.contentHash,
  });

  String get compositeKey => '$collection::$recordId';
}

/// 待推送到云端的单条增量变更。
class CloudSyncChangeItem {
  final String collection;
  final String recordId;
  final String payloadJson;
  final int updatedAt;
  final bool deleted;

  const CloudSyncChangeItem({
    required this.collection,
    required this.recordId,
    required this.payloadJson,
    required this.updatedAt,
    required this.deleted,
  });

  Map<String, dynamic> toJson() => {
    'collection': collection,
    'recordId': recordId,
    'payload': payloadJson,
    'updatedAt': updatedAt,
    'deleted': deleted,
  };
}

/// 从云端拉取到的单条远端记录。
class CloudSyncRemoteRecord {
  final String collection;
  final String recordId;
  final String payloadJson;
  final int updatedAt;
  final bool deleted;
  final String deviceId;
  final int revision;

  const CloudSyncRemoteRecord({
    required this.collection,
    required this.recordId,
    required this.payloadJson,
    required this.updatedAt,
    required this.deleted,
    required this.deviceId,
    required this.revision,
  });

  String get compositeKey => '$collection::$recordId';

  factory CloudSyncRemoteRecord.fromJson(Map<String, dynamic> map) {
    final rawPayload = map['payload'];
    final payloadStr = rawPayload is String
        ? rawPayload
        : jsonEncode(rawPayload ?? {});
    return CloudSyncRemoteRecord(
      collection: (map['collection'] ?? '').toString(),
      recordId: (map['recordId'] ?? '').toString(),
      payloadJson: payloadStr,
      updatedAt: (map['updatedAt'] as num?)?.toInt() ?? 0,
      deleted: map['deleted'] == true,
      deviceId: (map['deviceId'] ?? '').toString(),
      revision: (map['revision'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 本地同步基线条目（保存在 `CloudSyncStateBox`）。
class _BaselineEntry {
  final String hash;
  final int updatedAt;

  const _BaselineEntry({required this.hash, required this.updatedAt});

  Map<String, dynamic> toJson() => {'h': hash, 't': updatedAt};

  factory _BaselineEntry.fromJson(Map<String, dynamic> map) => _BaselineEntry(
    hash: (map['h'] ?? '').toString(),
    updatedAt: (map['t'] as num?)?.toInt() ?? 0,
  );
}

/// 全量本地数据的采集、增量 Diff、多设备三方合并写入，以及全量 ZIP 快照打包/还原。
///
/// 覆盖全部 13 类数据：
/// 1. 饮食记录 (`intake`)
/// 2. 运动记录 (`activity`)
/// 3. 每日汇总 (`tracked_day`)
/// 4. 体重记录 (`weight_log`)
/// 5. 饮水记录 (`water_intake`)
/// 6. 断食记录 (`fasting`)
/// 7. 食谱 (`recipe`)
/// 8. 自定义餐食 (`custom_meal`)
/// 9. 自定义运动模板 (`activity_template`)
/// 10. 收藏食物 (`favourite_meal`)
/// 11. 轻数自建食物库 (`custom_food`)
/// 12. 日用消耗品 (`supply`)
/// 13. 全局与扩展配置 (`meta`: `user_profile`, `config`, `app_config`, `food_favorites`,
///     `water_supply_link`, `wallpaper_config`, `local_profile_meta`, `app_update_meta`)
class CloudSyncDataCodec {
  static const _stateBoxName = 'CloudSyncStateBox';
  static const _baselinePrefix = 'baseline_v1_';
  static const _snapshotManifestName = 'qingshu_cloud_snapshot_v1.json';

  static Box<String>? _stateBox;

  static Future<Box<String>> _openStateBox() async {
    if (_stateBox != null && _stateBox!.isOpen) return _stateBox!;
    _stateBox = await Hive.openBox<String>(_stateBoxName);
    return _stateBox!;
  }

  /// 轻量 FNV-1a 64-bit 风格内容指纹（纯 Dart，零外部依赖，速度快）。
  static String _fingerprint(String input) {
    final bytes = utf8.encode(input);
    var h1 = 0x811c9dc5;
    var h2 = 0x01000193;
    for (var i = 0; i < bytes.length; i++) {
      h1 ^= bytes[i];
      h1 = (h1 * 0x01000193) & 0xffffffff;
      h2 ^= bytes[bytes.length - 1 - i];
      h2 = (h2 * 0x85ebca6b) & 0xffffffff;
    }
    return '${bytes.length.toRadixString(16)}_'
        '${h1.toRadixString(16).padLeft(8, '0')}_'
        '${h2.toRadixString(16).padLeft(8, '0')}';
  }

  static Future<Map<String, _BaselineEntry>> _loadBaseline(
    String accountId,
  ) async {
    final box = await _openStateBox();
    final raw = box.get('$_baselinePrefix$accountId');
    if (raw == null) return {};
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    return decoded.map(
      (key, value) =>
          MapEntry(key, _BaselineEntry.fromJson(value as Map<String, dynamic>)),
    );
  }

  static Future<void> _saveBaseline(
    String accountId,
    Map<String, _BaselineEntry> baseline,
  ) async {
    final box = await _openStateBox();
    final map = {for (final e in baseline.entries) e.key: e.value.toJson()};
    await box.put('$_baselinePrefix$accountId', jsonEncode(map));
  }

  static Future<void> clearBaseline(String accountId) async {
    final box = await _openStateBox();
    await box.delete('$_baselinePrefix$accountId');
  }

  // ---------------------------------------------------------------------------
  // UserDBO 手动序列化（UserDBO 未启用 @JsonSerializable）
  // ---------------------------------------------------------------------------

  static Map<String, dynamic> _userDboToMap(UserDBO u) => {
    'birthday': u.birthday.toIso8601String(),
    'heightCM': u.heightCM,
    'weightKG': u.weightKG,
    'gender': u.gender.name,
    'goal': u.goal.name,
    'pal': u.pal.name,
    'weeklyWeightGoalKg': u.weeklyWeightGoalKg,
    'caloriesProfile': u.caloriesProfile?.name,
    'targetWeightKg': u.targetWeightKg,
    'caloriesTaperEnabled': u.caloriesTaperEnabled,
  };

  static UserDBO? _userDboFromMap(Map<String, dynamic> m) {
    final bdayStr = m['birthday']?.toString();
    final bday = bdayStr != null ? DateTime.tryParse(bdayStr) : null;
    if (bday == null) return null;
    return UserDBO(
      birthday: bday,
      heightCM: (m['heightCM'] as num?)?.toDouble() ?? 170.0,
      weightKG: (m['weightKG'] as num?)?.toDouble() ?? 65.0,
      gender: UserGenderDBO.values.firstWhere(
        (e) => e.name == m['gender'],
        orElse: () => UserGenderDBO.male,
      ),
      goal: UserWeightGoalDBO.values.firstWhere(
        (e) => e.name == m['goal'],
        orElse: () => UserWeightGoalDBO.maintainWeight,
      ),
      pal: UserPALDBO.values.firstWhere(
        (e) => e.name == m['pal'],
        orElse: () => UserPALDBO.lowActive,
      ),
      weeklyWeightGoalKg: (m['weeklyWeightGoalKg'] as num?)?.toDouble(),
      caloriesProfile: m['caloriesProfile'] == null
          ? null
          : CaloriesProfileDBO.values.firstWhere(
              (e) => e.name == m['caloriesProfile'],
              orElse: () => CaloriesProfileDBO.averaged,
            ),
      targetWeightKg: (m['targetWeightKg'] as num?)?.toDouble(),
      caloriesTaperEnabled: m['caloriesTaperEnabled'] == true,
    );
  }

  // ---------------------------------------------------------------------------
  // 1. 全量采集本地所有数据
  // ---------------------------------------------------------------------------

  static Future<Map<String, CloudSyncLocalRecord>>
  collectAllLocalRecords() async {
    final db = locator<HiveDBProvider>();
    final out = <String, CloudSyncLocalRecord>{};

    void put(String collection, String recordId, Object payload) {
      if (recordId.trim().isEmpty) return;
      final jsonStr = payload is String ? payload : jsonEncode(payload);
      final rec = CloudSyncLocalRecord(
        collection: collection,
        recordId: recordId,
        payloadJson: jsonStr,
        contentHash: _fingerprint(jsonStr),
      );
      if (out.containsKey(rec.compositeKey)) {
        throw StateError('本地 $collection 存在重复记录标识，已停止操作以避免覆盖');
      }
      out[rec.compositeKey] = rec;
    }

    // 1. 饮食记录
    for (final item in db.intakeBox.values) {
      if (item.id.isNotEmpty) {
        put('intake', item.id, item.toJson());
      }
    }

    // 2. 运动记录
    for (final item in db.userActivityBox.values) {
      if (item.id.isNotEmpty) {
        put('activity', item.id, item.toJson());
      }
    }

    // 3. 每日汇总
    for (final item in db.trackedDayBox.values) {
      put('tracked_day', item.day.toParsedDay(), item.toJson());
    }

    // 4. 体重记录
    for (final item in db.weightLogBox.values) {
      put('weight_log', item.date.toParsedDay(), item.toJson());
    }

    // 5. 饮水记录
    for (final item in db.waterIntakeBox.values) {
      if (item.id.isNotEmpty) {
        put('water_intake', item.id, item.toJson());
      }
    }

    // 6. 断食记录
    for (final item in db.fastingBox.values) {
      if (item.id.isNotEmpty) {
        put('fasting', item.id, item.toJson());
      }
    }

    // 7. 食谱
    for (final item in db.recipeBox.values) {
      if (item.id.isNotEmpty) {
        put('recipe', item.id, item.toJson());
      }
    }

    // 8. 自定义餐食
    for (final item in db.customMealBox.values) {
      final key = (item.code?.trim().isNotEmpty == true)
          ? item.code!.trim()
          : (item.name?.trim() ?? '');
      if (key.isNotEmpty) {
        put('custom_meal', key, item.toJson());
      }
    }

    // 9. 自定义运动模板
    for (final item in db.customActivityTemplateBox.values) {
      if (item.name.trim().isNotEmpty) {
        put('activity_template', item.name.trim(), item.toJson());
      }
    }

    // 10. 收藏食物
    for (final item in db.favouriteMealBox.values) {
      final key = item.mealKey;
      if (key.isNotEmpty) {
        put('favourite_meal', key, item.toJson());
      }
    }

    // 11. 轻数自建食物库
    final customFoods = await CnFoodDataSource.instance.getCustomFoods();
    for (final food in customFoods) {
      if (food.id.isNotEmpty) {
        put('custom_food', food.id, food.toMap());
      }
    }

    // 12. 日用消耗品
    final supplies = await SuppliesRepository().loadAll();
    for (final s in supplies) {
      if (s.id.isNotEmpty) {
        put('supply', s.id, s.toJson());
      }
    }

    // 13. 单例配置与扩展 Box（meta 集合）
    final userDataSource = locator<UserDataSource>();
    if (await userDataSource.hasUserData()) {
      final u = await userDataSource.getUserData();
      put('meta', 'user_profile', _userDboToMap(u));
    }

    final profileCfg = db.configBox.get('ConfigKey');
    if (profileCfg != null) {
      put('meta', 'config', profileCfg.toJson());
    }

    final appCfg = db.appConfigBox.get('ConfigKey');
    if (appCfg != null) {
      put('meta', 'app_config', appCfg.toJson());
    }

    final favIds = (await CnFoodDataSource.instance.getFavoriteIds()).toList()
      ..sort();
    put('meta', 'food_favorites', {'ids': favIds});

    final waterLink = await WaterSupplyLinkStore.load();
    put('meta', 'water_supply_link', waterLink.toJson());

    // 壁纸配置（不上传本机绝对路径，保留 preset 与毛玻璃参数）
    try {
      final wpBox = await Hive.openBox<String>('WallpaperSettingsBox');
      final rawWp = wpBox.get('config_v1');
      if (rawWp != null && rawWp.isNotEmpty) {
        final wpCfg = WallpaperConfig.fromMap(
          jsonDecode(rawWp) as Map<String, dynamic>,
        );
        put('meta', 'wallpaper_config', {
          'presetId': wpCfg.presetId,
          'wallpaperBlur': wpCfg.wallpaperBlur,
          'glassBlur': wpCfg.glassBlur,
          'cardOpacity': wpCfg.cardOpacity,
          'navOpacity': wpCfg.navOpacity,
          'overlayOpacity': wpCfg.overlayOpacity,
        });
      }
    } catch (_) {}

    // 本地昵称元数据
    final profileMeta = await LocalAvatarStore.instance.load();
    if (profileMeta.nickname != null &&
        profileMeta.nickname!.trim().isNotEmpty) {
      put('meta', 'local_profile_meta', {
        'nickname': profileMeta.nickname!.trim(),
      });
    }

    // 应用内更新跳过记录
    try {
      final skippedTag = await AppUpdateService.getSkippedTag();
      if (skippedTag != null && skippedTag.isNotEmpty) {
        put('meta', 'app_update_meta', {'skippedTag': skippedTag});
      }
    } catch (_) {}

    return out;
  }

  // ---------------------------------------------------------------------------
  // 2. 计算相对上次同步基线的增量变更（新增/修改/删除）
  // ---------------------------------------------------------------------------

  static Future<List<CloudSyncChangeItem>> computePendingChanges({
    required String accountId,
    required Map<String, CloudSyncLocalRecord> localRecords,
    bool forceFullPush = false,
  }) async {
    final baseline = await _loadBaseline(accountId);
    final now = DateTime.now().millisecondsSinceEpoch;
    final changes = <CloudSyncChangeItem>[];

    // 新增或修改
    for (final entry in localRecords.entries) {
      final prev = baseline[entry.key];
      if (forceFullPush ||
          prev == null ||
          prev.hash != entry.value.contentHash) {
        changes.add(
          CloudSyncChangeItem(
            collection: entry.value.collection,
            recordId: entry.value.recordId,
            payloadJson: entry.value.payloadJson,
            updatedAt: now,
            deleted: false,
          ),
        );
      }
    }

    // 本地已删除（手动全量上传也要保留未确认的删除）
    if (baseline.isNotEmpty) {
      for (final oldKey in baseline.keys) {
        if (!localRecords.containsKey(oldKey)) {
          final sep = oldKey.indexOf('::');
          if (sep <= 0) continue;
          final collection = oldKey.substring(0, sep);
          final recordId = oldKey.substring(sep + 2);
          // meta 单例配置不产生硬删除，避免空配置覆盖远端
          if (collection == 'meta') continue;
          changes.add(
            CloudSyncChangeItem(
              collection: collection,
              recordId: recordId,
              payloadJson: '{}',
              updatedAt: now,
              deleted: true,
            ),
          );
        }
      }
    }

    return changes;
  }

  /// 在同步成功完成后刷新本地同步基线。
  static Future<void> commitBaseline({
    required String accountId,
    required Map<String, CloudSyncLocalRecord> localRecords,
    int? timestampMs,
  }) async {
    final now = timestampMs ?? DateTime.now().millisecondsSinceEpoch;
    final existing = await _loadBaseline(accountId);
    final next = <String, _BaselineEntry>{};
    for (final e in localRecords.entries) {
      final prev = existing[e.key];
      if (prev != null && prev.hash == e.value.contentHash) {
        next[e.key] = prev;
      } else {
        next[e.key] = _BaselineEntry(hash: e.value.contentHash, updatedAt: now);
      }
    }
    await _saveBaseline(accountId, next);
  }

  // ---------------------------------------------------------------------------
  static ({List<CloudSyncRemoteRecord> writes, Set<String> accepted})
  planMerge({
    required Map<String, String> baseline,
    required Map<String, CloudSyncLocalRecord> local,
    required List<CloudSyncRemoteRecord> remote,
  }) {
    final latest = <String, CloudSyncRemoteRecord>{};
    for (final row in remote) {
      final prior = latest[row.compositeKey];
      if (prior == null || prior.revision <= row.revision) {
        latest[row.compositeKey] = row;
      }
    }
    final writes = <CloudSyncRemoteRecord>[];
    final accepted = <String>{};
    var conflicts = 0;
    for (final row in latest.values) {
      final key = row.compositeKey;
      final base = baseline[key];
      final here = local[key]?.contentHash;
      final there = row.deleted ? null : _fingerprint(row.payloadJson);
      if (here == there) {
        accepted.add(key);
        continue;
      }
      if (base == there && base != null) continue;
      if (here != base) {
        conflicts++;
      } else {
        accepted.add(key);
        writes.add(row);
      }
    }
    if (conflicts > 0) {
      throw StateError('有 $conflicts 条记录两端修改冲突，已保留两端数据并暂停同步，请核对后重试');
    }
    return (writes: writes, accepted: accepted);
  }

  // Only project confirmed remote writes onto the pre-sync image. Changes
  // made while pushing must stay dirty for the next run.
  static Future<int> mergeAndApply({
    required String accountId,
    required List<CloudSyncRemoteRecord> remote,
    required Map<String, CloudSyncLocalRecord> local,
    required List<CloudSyncChangeItem> pending,
  }) async {
    final base = await _loadBaseline(accountId);
    final (:writes, :accepted) = planMerge(
      baseline: base.map((key, value) => MapEntry(key, value.hash)),
      local: local,
      remote: remote,
    );
    final count = await _apply(writes);
    for (final row in writes) {
      if (row.deleted) {
        local.remove(row.compositeKey);
      } else {
        local[row.compositeKey] = CloudSyncLocalRecord(
          collection: row.collection,
          recordId: row.recordId,
          payloadJson: row.payloadJson,
          contentHash: _fingerprint(row.payloadJson),
        );
      }
    }

    pending.removeWhere(
      (item) => accepted.contains('${item.collection}::${item.recordId}'),
    );
    return count;
  }

  static Future<int> _apply(
    List<CloudSyncRemoteRecord> remoteRecords, {
    bool restoring = false,
  }) async {
    if (remoteRecords.isEmpty) return 0;
    final intakesToUpsert = <IntakeDBO>[];
    final intakeIdsToDelete = <String>[];
    final activitiesToUpsert = <UserActivityDBO>[];
    final activityIdsToDelete = <String>[];
    final trackedDaysToUpsert = <TrackedDayDBO>[];
    final trackedDayKeysToDelete = <String>[];
    final weightsToUpsert = <WeightLogDBO>[];
    final weightKeysToDelete = <String>[];
    final watersToUpsert = <WaterIntakeDBO>[];
    final waterIdsToDelete = <String>[];
    final fastingsToUpsert = <FastingSessionDBO>[];
    final fastingIdsToDelete = <String>[];
    final recipesToUpsert = <RecipeDBO>[];
    final recipeIdsToDelete = <String>[];
    final customMealsToUpsert = <MealDBO>[];
    final customMealKeysToDelete = <String>[];
    final templatesToUpsert = <CustomActivityTemplateDBO>[];
    final templateIdsToDelete = <String>[];
    final favMealsToUpsert = <FavouriteMealDBO>[];
    final favMealKeysToDelete = <String>[];
    final customFoodsToUpsert = <FoodLibraryItem>[];
    final customFoodIdsToDelete = <String>[];
    final suppliesToUpsert = <SupplyItem>[];
    final supplyIdsToDelete = <String>[];
    final metaRecords = <CloudSyncRemoteRecord>[];

    var appliedCount = 0;

    for (final rec in remoteRecords) {
      final id = rec.recordId;
      if (id.trim().isEmpty) throw const FormatException('记录缺少标识');
      void check(String? actual) {
        if (id != actual) throw const FormatException('记录标识与内容不一致');
      }

      switch (rec.collection) {
        case 'intake':
          if (rec.deleted) {
            intakeIdsToDelete.add(rec.recordId);
          } else {
            intakesToUpsert.add(
              IntakeDBO.fromJson(
                jsonDecode(rec.payloadJson) as Map<String, dynamic>,
              ),
            );
            check(intakesToUpsert.last.id);
          }
          appliedCount++;
          break;
        case 'activity':
          if (rec.deleted) {
            activityIdsToDelete.add(rec.recordId);
          } else {
            activitiesToUpsert.add(
              UserActivityDBO.fromJson(
                jsonDecode(rec.payloadJson) as Map<String, dynamic>,
              ),
            );
            check(activitiesToUpsert.last.id);
          }
          appliedCount++;
          break;
        case 'tracked_day':
          if (rec.deleted) {
            trackedDayKeysToDelete.add(rec.recordId);
          } else {
            trackedDaysToUpsert.add(
              TrackedDayDBO.fromJson(
                jsonDecode(rec.payloadJson) as Map<String, dynamic>,
              ),
            );
            check(trackedDaysToUpsert.last.day.toParsedDay());
          }
          appliedCount++;
          break;
        case 'weight_log':
          if (rec.deleted) {
            weightKeysToDelete.add(rec.recordId);
          } else {
            weightsToUpsert.add(
              WeightLogDBO.fromJson(
                jsonDecode(rec.payloadJson) as Map<String, dynamic>,
              ),
            );
            check(weightsToUpsert.last.date.toParsedDay());
          }
          appliedCount++;
          break;
        case 'water_intake':
          if (rec.deleted) {
            waterIdsToDelete.add(rec.recordId);
          } else {
            watersToUpsert.add(
              WaterIntakeDBO.fromJson(
                jsonDecode(rec.payloadJson) as Map<String, dynamic>,
              ),
            );
            check(watersToUpsert.last.id);
          }
          appliedCount++;
          break;
        case 'fasting':
          if (rec.deleted) {
            fastingIdsToDelete.add(rec.recordId);
          } else {
            fastingsToUpsert.add(
              FastingSessionDBO.fromJson(
                jsonDecode(rec.payloadJson) as Map<String, dynamic>,
              ),
            );
            check(fastingsToUpsert.last.id);
          }
          appliedCount++;
          break;
        case 'recipe':
          if (rec.deleted) {
            recipeIdsToDelete.add(rec.recordId);
          } else {
            recipesToUpsert.add(
              RecipeDBO.fromJson(
                jsonDecode(rec.payloadJson) as Map<String, dynamic>,
              ),
            );
            check(recipesToUpsert.last.id);
          }
          appliedCount++;
          break;
        case 'custom_meal':
          if (rec.deleted) {
            customMealKeysToDelete.add(rec.recordId);
          } else {
            customMealsToUpsert.add(
              MealDBO.fromJson(
                jsonDecode(rec.payloadJson) as Map<String, dynamic>,
              ),
            );
            final meal = customMealsToUpsert.last;
            check(
              meal.code?.trim().isNotEmpty == true
                  ? meal.code!.trim()
                  : meal.name?.trim(),
            );
          }
          appliedCount++;
          break;
        case 'activity_template':
          if (rec.deleted) {
            templateIdsToDelete.add(rec.recordId);
          } else {
            templatesToUpsert.add(
              CustomActivityTemplateDBO.fromJson(
                jsonDecode(rec.payloadJson) as Map<String, dynamic>,
              ),
            );
            check(templatesToUpsert.last.name.trim());
          }
          appliedCount++;
          break;
        case 'favourite_meal':
          if (rec.deleted) {
            favMealKeysToDelete.add(rec.recordId);
          } else {
            favMealsToUpsert.add(
              FavouriteMealDBO.fromJson(
                jsonDecode(rec.payloadJson) as Map<String, dynamic>,
              ),
            );
            check(favMealsToUpsert.last.mealKey);
          }
          appliedCount++;
          break;
        case 'custom_food':
          if (rec.deleted) {
            customFoodIdsToDelete.add(rec.recordId);
          } else {
            final item = FoodLibraryItem.fromCustomMap(
              jsonDecode(rec.payloadJson) as Map<String, dynamic>,
            );
            check(item.id);
            if (item.name.trim().isEmpty) {
              throw const FormatException('自建食物名称为空');
            }
            customFoodsToUpsert.add(item);
          }
          appliedCount++;
          break;
        case 'supply':
          if (rec.deleted) {
            supplyIdsToDelete.add(rec.recordId);
          } else {
            suppliesToUpsert.add(SupplyItem.fromJson(rec.payloadJson));
            check(suppliesToUpsert.last.id);
          }
          appliedCount++;
          break;
        case 'meta':
          if (rec.deleted) throw const FormatException('不支持删除配置');
          _validateMeta(rec);
          metaRecords.add(rec);
          appliedCount++;
          break;
        default:
          throw const FormatException('不支持的数据集合');
      }
    }
    final db = locator<HiveDBProvider>();
    final guard = _RestoreGuard();
    if (restoring) await guard.capture(db, remoteRecords);
    await guard.run(() async {
      // 批量写入各 DataSource / Box
      if (intakesToUpsert.isNotEmpty) {
        await locator<IntakeDataSource>().upsertAllIntakes(intakesToUpsert);
      }
      for (final id in intakeIdsToDelete) {
        final toDelete = db.intakeBox.values.where((e) => e.id == id).toList();
        for (final e in toDelete) {
          await e.delete();
        }
      }

      if (activitiesToUpsert.isNotEmpty) {
        await locator<UserActivityDataSource>().upsertAllUserActivities(
          activitiesToUpsert,
        );
      }
      for (final id in activityIdsToDelete) {
        await locator<UserActivityDataSource>().deleteIntakeFromId(id);
      }

      if (trackedDaysToUpsert.isNotEmpty) {
        await locator<TrackedDayDataSource>().saveAllTrackedDays(
          trackedDaysToUpsert,
        );
      }
      for (final key in trackedDayKeysToDelete) {
        await db.trackedDayBox.delete(key);
      }

      if (weightsToUpsert.isNotEmpty) {
        await locator<WeightLogDataSource>().addAllEntries(weightsToUpsert);
      }
      for (final key in weightKeysToDelete) {
        await db.weightLogBox.delete(key);
      }

      if (watersToUpsert.isNotEmpty) {
        await locator<WaterIntakeDataSource>().addAllEntries(watersToUpsert);
      }
      for (final id in waterIdsToDelete) {
        await locator<WaterIntakeDataSource>().deleteEntry(id);
      }

      for (final s in fastingsToUpsert) {
        await locator<FastingDataSource>().addSession(s);
      }
      for (final id in fastingIdsToDelete) {
        await db.fastingBox.delete(id);
      }

      for (final r in recipesToUpsert) {
        await locator<RecipeDataSource>().saveRecipe(r);
      }
      for (final id in recipeIdsToDelete) {
        await locator<RecipeDataSource>().deleteRecipe(id);
      }

      for (final m in customMealsToUpsert) {
        await locator<CustomMealDataSource>().saveCustomMeal(m);
      }
      for (final k in customMealKeysToDelete) {
        await locator<CustomMealDataSource>().deleteCustomMeal(k);
      }

      if (templatesToUpsert.isNotEmpty) {
        await locator<CustomActivityTemplateRepository>().upsertAllTemplateDBOs(
          templatesToUpsert,
        );
      }
      for (final name in templateIdsToDelete) {
        final toDelete = db.customActivityTemplateBox.values
            .where((t) => t.name.trim() == name)
            .toList();
        for (final t in toDelete) {
          await t.delete();
        }
      }

      if (favMealsToUpsert.isNotEmpty) {
        await db.favouriteMealBox.putAll({
          for (final f in favMealsToUpsert) f.mealKey: f,
        });
      }
      for (final k in favMealKeysToDelete) {
        await db.favouriteMealBox.delete(k);
      }

      for (final food in customFoodsToUpsert) {
        await CnFoodDataSource.instance.upsertCustomFood(food);
      }
      for (final id in customFoodIdsToDelete) {
        await CnFoodDataSource.instance.deleteCustomFood(id);
      }

      if (suppliesToUpsert.isNotEmpty || supplyIdsToDelete.isNotEmpty) {
        final suppliesRepo = SuppliesRepository();
        for (final s in suppliesToUpsert) {
          await suppliesRepo.upsert(s);
        }
        for (final id in supplyIdsToDelete) {
          await suppliesRepo.delete(id);
        }
      }

      // 收藏写入成功后会更新内存缓存。最后写它，避免后续失败只回滚磁盘。
      final orderedMeta = metaRecords
          .where((row) => row.recordId != 'food_favorites')
          .followedBy(
            metaRecords.where((row) => row.recordId == 'food_favorites'),
          );
      for (final rec in orderedMeta) {
        final decoded = jsonDecode(rec.payloadJson);
        if (decoded is! Map<String, dynamic>) continue;
        switch (rec.recordId) {
          case 'user_profile':
            final userDbo = _userDboFromMap(decoded);
            if (userDbo != null) {
              await locator<UserDataSource>().saveUserData(userDbo);
            }
            break;
          case 'config':
            final cfg = ConfigDBO.fromJson(decoded);
            await db.configBox.put('ConfigKey', cfg);
            break;
          case 'app_config':
            final appCfg = ConfigDBO.fromJson(decoded);
            await db.appConfigBox.put('ConfigKey', appCfg);
            break;
          case 'food_favorites':
            final rawIds = decoded['ids'];
            if (rawIds is List) {
              await CnFoodDataSource.instance.setFavoriteIds(
                rawIds.map((e) => e.toString()).toSet(),
              );
            }
            break;
          case 'water_supply_link':
            await WaterSupplyLinkStore.save(
              WaterSupplyLinkConfig.fromJson(decoded),
            );
            break;
          case 'wallpaper_config':
            final wpBox = await Hive.openBox<String>('WallpaperSettingsBox');
            final existingRaw = wpBox.get('config_v1');
            final existing = (existingRaw != null && existingRaw.isNotEmpty)
                ? WallpaperConfig.fromMap(
                    jsonDecode(existingRaw) as Map<String, dynamic>,
                  )
                : const WallpaperConfig();
            final merged = existing.copyWith(
              presetId: decoded['presetId'] as String?,
              clearPresetId: decoded['presetId'] == null,
              wallpaperBlur: (decoded['wallpaperBlur'] as num?)?.toDouble(),
              glassBlur: (decoded['glassBlur'] as num?)?.toDouble(),
              cardOpacity: (decoded['cardOpacity'] as num?)?.toDouble(),
              navOpacity: (decoded['navOpacity'] as num?)?.toDouble(),
              overlayOpacity: (decoded['overlayOpacity'] as num?)?.toDouble(),
            );
            await wpBox.put('config_v1', jsonEncode(merged.toMap()));
            break;
          case 'local_profile_meta':
            final nickname = decoded['nickname']?.toString();
            if (nickname != null && nickname.trim().isNotEmpty) {
              await LocalAvatarStore.instance.saveNickname(nickname.trim());
            }
            break;
          case 'app_update_meta':
            final skipped = decoded['skippedTag']?.toString();
            if (skipped != null && skipped.isNotEmpty) {
              await AppUpdateService.setSkippedTag(skipped);
            }
            break;
        }
      }
    });

    // 刷新页面状态
    if (appliedCount > 0) {
      try {
        locator<HomeBloc>().add(const LoadItemsEvent());
        locator<ProfileBloc>().add(LoadProfileEvent());
        reloadDiaryAndTrends();
      } catch (_) {}
    }

    return appliedCount;
  }

  // ---------------------------------------------------------------------------
  // 4. 全量压缩快照打包与一键还原
  // ---------------------------------------------------------------------------

  static Future<Uint8List> buildFullSnapshotZipBytes({
    required String appVersion,
    required String deviceId,
  }) async {
    final records = await collectAllLocalRecords();
    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final rec in records.values) {
      grouped.putIfAbsent(rec.collection, () => []).add({
        'id': rec.recordId,
        'payload': rec.payloadJson,
      });
    }

    final bundle = {
      'schemaVersion': 1,
      'exportedAt': DateTime.now().toIso8601String(),
      'appVersion': appVersion,
      'deviceId': deviceId,
      'totalRecords': records.length,
      'collections': grouped,
    };

    final jsonBytes = utf8.encode(jsonEncode(bundle));
    final archive = Archive()
      ..addFile(
        ArchiveFile(_snapshotManifestName, jsonBytes.length, jsonBytes),
      );
    final encoded = ZipEncoder().encode(archive);
    return Uint8List.fromList(encoded);
  }

  static Future<int> restoreFullSnapshotZipBytes({
    required String accountId,
    required List<int> zipBytes,
  }) async {
    final archive = ZipDecoder().decodeBytes(zipBytes, verify: true);
    final manifestFile = archive.findFile(_snapshotManifestName);
    if (manifestFile == null) {
      throw const FormatException('云端快照格式不受支持（缺少清数快照清单）');
    }

    final bytes = manifestFile.content;
    if (archive.length != 1 ||
        bytes.length != manifestFile.size ||
        getCrc32(bytes) != manifestFile.crc32) {
      throw const FormatException('快照完整性校验失败');
    }
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('云端快照内容损坏');
    }
    if (decoded['schemaVersion'] != 1 ||
        decoded['totalRecords'] is! int ||
        DateTime.tryParse(decoded['exportedAt'] as String? ?? '') == null ||
        decoded['appVersion'] is! String ||
        decoded['deviceId'] is! String) {
      throw const FormatException('快照版本或清单无效');
    }
    final seen = <String>{};
    final collections = decoded['collections'];
    if (collections is! Map<String, dynamic>) {
      throw const FormatException('云端快照缺少集合数据');
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final remoteRecords = <CloudSyncRemoteRecord>[];

    for (final entry in collections.entries) {
      final colName = entry.key;
      final list = entry.value;
      if (list is! List || list.isEmpty) throw const FormatException('快照集合无效');
      for (final item in list) {
        if (item is! Map<String, dynamic>) {
          throw const FormatException('快照记录无效');
        }
        final id = item['id'];
        final payload = item['payload'];
        if (id is! String ||
            id.trim().isEmpty ||
            payload is! String ||
            !seen.add('$colName::$id')) {
          throw const FormatException('快照记录缺失或重复');
        }
        final body = jsonDecode(payload);
        if (body is! Map<String, dynamic> || body.isEmpty) {
          throw const FormatException('快照记录内容无效');
        }
        remoteRecords.add(
          CloudSyncRemoteRecord(
            collection: colName,
            recordId: id,
            payloadJson: payload,
            updatedAt: now,
            deleted: false,
            deviceId: 'snapshot',
            revision: 0,
          ),
        );
      }
    }

    if (remoteRecords.length != decoded['totalRecords'] ||
        !seen.containsAll({
          'meta::food_favorites',
          'meta::water_supply_link',
        })) {
      throw const FormatException('快照记录不完整，未恢复任何数据');
    }
    // A restore is a local edit. Only a confirmed sync updates the baseline.
    final applied = await _apply(remoteRecords, restoring: true);

    // 若 ConfigDataSource 有缓存或其他监听，触发刷新
    try {
      await locator<ConfigDataSource>().getConfig();
    } catch (_) {}

    return applied;
  }

  static void _validateMeta(CloudSyncRemoteRecord row) {
    final data = jsonDecode(row.payloadJson) as Map<String, dynamic>;
    const invalid = FormatException('快照配置内容不完整');
    switch (row.recordId) {
      case 'user_profile':
        if (_userDboFromMap(data) == null ||
            data['heightCM'] is! num ||
            data['weightKG'] is! num ||
            !UserGenderDBO.values.any((v) => v.name == data['gender']) ||
            !UserWeightGoalDBO.values.any((v) => v.name == data['goal']) ||
            !UserPALDBO.values.any((v) => v.name == data['pal'])) {
          throw invalid;
        }
      case 'config':
      case 'app_config':
        ConfigDBO.fromJson(data);
      case 'food_favorites':
        final ids = data['ids'];
        if (ids is! List || ids.any((v) => v is! String || v.trim().isEmpty)) {
          throw invalid;
        }
      case 'water_supply_link':
        final tiers = data['tierToSupplyId'];
        if (data['enabled'] is! bool ||
            tiers is! Map ||
            tiers.values.any((v) => v is! String) ||
            WaterSupplyLinkConfig.fromJson(data).tierToSupplyId.length !=
                tiers.length) {
          throw invalid;
        }
      case 'wallpaper_config':
        if (data['presetId'] != null && data['presetId'] is! String) {
          throw invalid;
        }
        for (final field in [
          'wallpaperBlur',
          'glassBlur',
          'cardOpacity',
          'navOpacity',
          'overlayOpacity',
        ]) {
          if (data[field] is! num) throw invalid;
        }
      case 'local_profile_meta':
      case 'app_update_meta':
        final value =
            data[row.recordId == 'local_profile_meta'
                ? 'nickname'
                : 'skippedTag'];
        if (value is! String || value.trim().isEmpty) throw invalid;
      default:
        throw invalid;
    }
  }
}

// Keep typed before-images in memory only, including the original Hive keys.
// Restoring values via the sync codec would lose local-only fields.
class _RestoreGuard {
  final _undo = <Future<void> Function()>[];

  void watch<T>(Box<T> box) {
    final before = box.toMap();
    _undo.add(() async {
      final added = box.keys.where((key) => !before.containsKey(key)).toList();
      await box.putAll(before);
      await box.deleteAll(added);
    });
  }

  Future<void> capture(
    HiveDBProvider db,
    List<CloudSyncRemoteRecord> rows,
  ) async {
    final targets = {
      for (final row in rows)
        row.collection == 'meta' ? row.recordId : row.collection,
    };
    for (final target in targets) {
      switch (target) {
        case 'intake':
          watch(db.intakeBox);
        case 'activity':
          watch(db.userActivityBox);
        case 'tracked_day':
          watch(db.trackedDayBox);
        case 'weight_log':
          watch(db.weightLogBox);
        case 'water_intake':
          watch(db.waterIntakeBox);
        case 'fasting':
          watch(db.fastingBox);
        case 'recipe':
          watch(db.recipeBox);
        case 'custom_meal':
          watch(db.customMealBox);
        case 'activity_template':
          watch(db.customActivityTemplateBox);
        case 'favourite_meal':
          watch(db.favouriteMealBox);
        case 'user_profile':
          watch(db.userBox);
        case 'config':
          watch(db.configBox);
        case 'app_config':
          watch(db.appConfigBox);
        case 'food_favorites':
          watch(await Hive.openBox<bool>('FoodLibraryFavoritesBox'));
        case 'custom_food':
          watch(await Hive.openBox<String>('CustomFoodLibraryBox'));
        case 'supply':
          watch(await Hive.openBox<String>('SuppliesBox'));
        case 'water_supply_link':
          watch(await Hive.openBox<String>('WaterSupplyLinkBox'));
        case 'wallpaper_config':
          watch(await Hive.openBox<String>('WallpaperSettingsBox'));
        case 'local_profile_meta':
          watch(await Hive.openBox<String>('LocalUserProfileMetaBox'));
        case 'app_update_meta':
          watch(await Hive.openBox<String>('AppUpdateBox'));
        default:
          throw const FormatException('无法保护未知数据集合');
      }
    }
  }

  Future<void> run(Future<void> Function() write) async {
    try {
      await write();
    } catch (_) {
      if (_undo.isEmpty) rethrow;
      var failed = false;
      for (final undo in _undo.reversed) {
        try {
          await undo();
        } catch (_) {
          failed = true;
        }
      }
      if (failed) throw StateError('恢复失败且回滚未完成，请暂停同步并检查本地数据');
      throw StateError('快照写入失败，已回滚本次恢复');
    }
  }
}
