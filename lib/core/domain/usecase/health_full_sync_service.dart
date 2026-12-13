import 'dart:io' show Platform;

import 'package:logging/logging.dart';
import 'package:opennutritracker/core/data/data_source/health/health_connect_workout_reader.dart';
import 'package:opennutritracker/core/data/data_source/health/health_sync_preferences.dart';
import 'package:opennutritracker/core/data/repository/config_repository.dart';
import 'package:opennutritracker/core/data/repository/intake_repository.dart';
import 'package:opennutritracker/core/data/repository/user_activity_repository.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/entity/water_intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/weight_log_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_water_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/add_weight_log_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_water_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_weight_log_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/import_workouts_usecase.dart';
import 'package:opennutritracker/core/utils/calc/day_boundary_calc.dart';

/// Structured summary returned by a full bi-directional Health Connect sync.
class HealthFullSyncResult {
  final Set<String> failures;
  final int activitiesSynced;
  final int weightsImported;
  final int hydrationImportedDays;
  final int nutritionExported;
  final int exercisesExported;
  final int weightsExported;
  final int hydrationExportedDays;
  final HealthTodaySnapshot snapshot;
  final HealthPermissionStatus permissionStatus;

  const HealthFullSyncResult({
    this.failures = const {},
    this.activitiesSynced = 0,
    this.weightsImported = 0,
    this.hydrationImportedDays = 0,
    this.nutritionExported = 0,
    this.exercisesExported = 0,
    this.weightsExported = 0,
    this.hydrationExportedDays = 0,
    this.snapshot = HealthTodaySnapshot.empty,
    this.permissionStatus = HealthPermissionStatus.empty,
  });

  bool get hasLocalChanges =>
      activitiesSynced > 0 || weightsImported > 0 || hydrationImportedDays > 0;

  int get totalExported =>
      nutritionExported +
      exercisesExported +
      weightsExported +
      hydrationExportedDays;

  String toSummaryMessage() {
    final parts = <String>[];
    if (activitiesSynced > 0) parts.add('活动/锻炼 $activitiesSynced 条');
    if (weightsImported > 0) parts.add('导入体重 $weightsImported 条');
    if (hydrationImportedDays > 0) parts.add('导入饮水 $hydrationImportedDays 天');
    if (nutritionExported > 0) parts.add('写入饮食 $nutritionExported 条');
    if (exercisesExported > 0) parts.add('写入运动 $exercisesExported 条');
    if (weightsExported > 0) parts.add('写入体重 $weightsExported 条');
    if (hydrationExportedDays > 0) parts.add('写入饮水 $hydrationExportedDays 天');
    if (failures.isNotEmpty) parts.add('同步失败：${failures.join('、')}');
    if (permissionStatus.totalCount > 0 && !permissionStatus.allGranted) {
      parts.add(permissionStatus.anyGranted ? '部分授权，请检查缺失权限' : '未授权');
    }
    return parts.isEmpty ? '暂无新数据' : parts.join(' · ');
  }
}

/// Orchestrates full bi-directional sync between 轻数 and Android Health Connect:
/// - Reads: daily active calories, workouts, steps (dashboard), weight, hydration
/// - Writes: nutrition (meals), manual exercises, weight, hydration
class HealthFullSyncService {
  static const _logName = 'HealthFullSyncService';
  static const _hcWeightNote = 'Health Connect';
  static const _hcWaterIdPrefix = 'hc_water_';
  static const _syncLookbackDays = 7;
  static const _weightLookbackDays = 30;
  static const _backgroundDebounce = Duration(minutes: 5);

  final _log = Logger(_logName);
  final bool _android;
  final HealthConnectWorkoutReader _reader;
  final ImportWorkoutsUsecase _importWorkoutsUsecase;
  final ConfigRepository _configRepository;
  final UserActivityRepository _userActivityRepository;
  final IntakeRepository _intakeRepository;
  final GetWeightLogUsecase _getWeightLogUsecase;
  final AddWeightLogUsecase _addWeightLogUsecase;
  final GetWaterIntakeUsecase _getWaterIntakeUsecase;
  final AddWaterIntakeUsecase _addWaterIntakeUsecase;

  DateTime? _lastBackgroundSyncAt;
  Future<HealthFullSyncResult>? _inFlight;

  HealthFullSyncService(
    this._importWorkoutsUsecase,
    this._configRepository,
    this._userActivityRepository,
    this._intakeRepository,
    this._getWeightLogUsecase,
    this._addWeightLogUsecase,
    this._getWaterIntakeUsecase,
    this._addWaterIntakeUsecase, {
    HealthConnectWorkoutReader? reader,
    bool? android,
  }) : _android = android ?? Platform.isAndroid,
       _reader = reader ?? HealthConnectWorkoutReader();

  Future<HealthPermissionStatus> getPermissionStatus() async {
    if (!_android) return HealthPermissionStatus.empty;
    try {
      return await _reader.getPermissionStatus();
    } catch (e) {
      _log.warning('Failed to read Health Connect permission status: $e');
      return HealthPermissionStatus.empty;
    }
  }

  Future<HealthPermissionStatus> requestAllPermissions() async {
    if (!_android) return HealthPermissionStatus.empty;
    return await _reader.requestAllHealthPermissions();
  }

  Future<HealthTodaySnapshot> readTodaySnapshot() async {
    if (!_android) return HealthTodaySnapshot.empty;
    try {
      final config = await _configRepository.getConfig();
      if (!config.healthImportEnabled) return HealthTodaySnapshot.empty;
      final now = DateTime.now();
      final offsetMinutes = config.dayStartOffsetTotalMinutes;
      final today = DayBoundaryCalc.logicalDayOfMinutes(now, offsetMinutes);
      final from = DateTime(
        today.year,
        today.month,
        today.day,
      ).add(Duration(minutes: offsetMinutes));
      final prefs = await HealthSyncPreferences.load();
      if (!prefs.readWeight &&
          !prefs.readSteps &&
          !prefs.readActiveCalories &&
          !prefs.readHydration) {
        return HealthTodaySnapshot.empty;
      }
      return await _reader.readTodaySnapshot(from: from, to: now, prefs: prefs);
    } catch (e) {
      _log.warning('Failed to read today Health Connect snapshot: $e');
      return const HealthTodaySnapshot(failed: true);
    }
  }

  /// Background entry point called at app launch and resume.
  Future<HealthFullSyncResult> syncIfDue() async {
    try {
      final config = await _configRepository.getConfig();
      if (!config.healthImportEnabled) return const HealthFullSyncResult();
      final last = _lastBackgroundSyncAt;
      if (last != null &&
          DateTime.now().difference(last) < _backgroundDebounce) {
        return const HealthFullSyncResult();
      }
      final result = await syncNow();
      _lastBackgroundSyncAt = DateTime.now();
      return result;
    } catch (e, st) {
      _log.warning('Background full Health Connect sync failed', e, st);
      return const HealthFullSyncResult();
    }
  }

  /// Runs a full bi-directional sync immediately.
  Future<HealthFullSyncResult> syncNow() {
    final running = _inFlight;
    if (running != null) return running;
    final task = _doSync();
    _inFlight = task;
    return task.whenComplete(() {
      if (identical(_inFlight, task)) _inFlight = null;
    });
  }

  Future<HealthFullSyncResult> _doSync() async {
    final config = await _configRepository.getConfig();
    if (!config.healthImportEnabled) return const HealthFullSyncResult();
    final prefs = await HealthSyncPreferences.load();
    final now = DateTime.now();
    final offsetMinutes = config.dayStartOffsetTotalMinutes;

    final failures = <String>{};
    final permStatus = await getPermissionStatus();
    if (_android && permStatus.totalCount == 0) {
      return const HealthFullSyncResult(
        failures: {'权限查询'},
        snapshot: HealthTodaySnapshot(failed: true),
      );
    }
    var activitiesSynced = 0;
    var weightsImported = 0;
    var hydrationImportedDays = 0;
    var nutritionExported = 0;
    var exercisesExported = 0;
    var weightsExported = 0;
    var hydrationExportedDays = 0;

    // 1. Activities & daily active calories (Read)
    if ((prefs.readActiveCalories || prefs.readWorkouts) &&
        (!_android ||
            permStatus.has('READ_ACTIVE_CALORIES_BURNED') ||
            permStatus.has('READ_TOTAL_CALORIES_BURNED'))) {
      try {
        activitiesSynced = await _importWorkoutsUsecase.importNow();
      } catch (e) {
        failures.add('运动读取');
        _log.warning('Activity/calorie sync step failed: $e');
      }
    }

    if (_android) {
      final recentWindows = _buildRecentDayWindows(
        now: now,
        days: _syncLookbackDays,
        offsetMinutes: offsetMinutes,
      );

      // 2. Weight (Read)
      if (prefs.readWeight && (permStatus.has('READ_WEIGHT'))) {
        try {
          weightsImported = await _importWeights(now);
        } catch (e) {
          failures.add('体重读取');
          _log.warning('Weight import failed: $e');
        }
      }

      // 3. Hydration (Read)
      if (prefs.readHydration && (permStatus.has('READ_HYDRATION'))) {
        try {
          hydrationImportedDays = await _importHydration(
            recentWindows,
            offsetMinutes,
          );
        } catch (e) {
          failures.add('饮水读取');
          _log.warning('Hydration import failed: $e');
        }
      }

      // 4. Nutrition (Write)
      if (prefs.writeNutrition && (permStatus.has('WRITE_NUTRITION'))) {
        try {
          nutritionExported = await _exportNutrition(now);
        } catch (e) {
          failures.add('饮食写回');
          _log.warning('Nutrition export failed: $e');
        }
      }

      // 5. Manual Exercises (Write)
      if (prefs.writeExercise &&
          (permStatus.has('WRITE_EXERCISE') ||
              permStatus.has('WRITE_ACTIVE_CALORIES_BURNED'))) {
        try {
          exercisesExported = await _exportManualExercises(now);
        } catch (e) {
          failures.add('运动写回');
          _log.warning('Exercise export failed: $e');
        }
      }

      // 6. Weight (Write)
      if (prefs.writeWeight && (permStatus.has('WRITE_WEIGHT'))) {
        try {
          weightsExported = await _exportWeights(now);
        } catch (e) {
          failures.add('体重写回');
          _log.warning('Weight export failed: $e');
        }
      }

      // 7. Hydration (Write)
      if (prefs.writeHydration && (permStatus.has('WRITE_HYDRATION'))) {
        try {
          hydrationExportedDays = await _exportHydration(
            recentWindows,
            offsetMinutes,
          );
        } catch (e) {
          failures.add('饮水写回');
          _log.warning('Hydration export failed: $e');
        }
      }
    }

    final snapshot = await readTodaySnapshot();
    if (snapshot.failed) failures.add("看板读取");
    return HealthFullSyncResult(
      failures: failures,
      activitiesSynced: activitiesSynced,
      weightsImported: weightsImported,
      hydrationImportedDays: hydrationImportedDays,
      nutritionExported: nutritionExported,
      exercisesExported: exercisesExported,
      weightsExported: weightsExported,
      hydrationExportedDays: hydrationExportedDays,
      snapshot: snapshot,
      permissionStatus: permStatus,
    );
  }

  Future<int> _importWeights(DateTime now) async {
    final from = now.subtract(const Duration(days: _weightLookbackDays));
    final external = await _reader.readWeightRecords(from: from, to: now);
    if (external.isEmpty) return 0;

    // Keep the latest reading per calendar day.
    final latestByDay = <String, ExternalWeightRecord>{};
    for (final rec in external) {
      final key = _dayKey(rec.localReading);
      final prev = latestByDay[key];
      if (prev == null || rec.time.isAfter(prev.time)) {
        latestByDay[key] = rec;
      }
    }

    final existingList = await _getWeightLogUsecase.getAllEntries();
    final existingByDay = <String, WeightLogEntity>{
      for (final e in existingList) _dayKey(e.filedDay ?? e.date): e,
    };

    var count = 0;
    for (final entry in latestByDay.entries) {
      final existing = existingByDay[entry.key];
      final rec = entry.value;
      // Only fill days without a manual entry, or update an existing HC entry.
      if (existing != null && existing.note != _hcWeightNote) continue;
      if (existing != null && (existing.weightKg - rec.weightKg).abs() < 0.05) {
        continue;
      }
      await _addWeightLogUsecase.addEntry(
        WeightLogEntity(
          date: rec.localReading,
          weightKg: double.parse(rec.weightKg.toStringAsFixed(2)),
          note: _hcWeightNote,
        ),
      );
      count++;
    }
    return count;
  }

  Future<int> _importHydration(
    List<DailyCalorieWindow> windows,
    int offsetMinutes,
  ) async {
    final externalByDay = await _reader.readDailyHydration(windows);
    if (externalByDay.isEmpty) return 0;

    var updatedDays = 0;
    for (final w in windows) {
      final extMl = externalByDay[w.dayKey]?.round() ?? 0;
      if (extMl < 10) continue;

      final dayStart = DayBoundaryCalc.logicalDayOfMinutes(
        w.from,
        offsetMinutes,
      );
      final existingEntries = await _getWaterIntakeUsecase.getEntriesForDay(
        dayStart,
        dayStartOffsetTotalMinutes: offsetMinutes,
      );
      final alreadyImportedMl = existingEntries
          .where((e) => e.id.startsWith(_hcWaterIdPrefix))
          .fold<int>(0, (sum, e) => sum + e.amountMl);
      final delta = extMl - alreadyImportedMl;
      if (delta < 10) continue;

      await _addWaterIntakeUsecase.addEntry(
        WaterIntakeEntity(
          id: '$_hcWaterIdPrefix${w.dayKey}_${DateTime.now().millisecondsSinceEpoch}',
          // The exclusive end of a historical window belongs to tomorrow.
          dateTime: w.from,
          amountMl: delta,
        ),
      );
      updatedDays++;
    }
    return updatedDays;
  }

  Future<int> _exportNutrition(DateTime now) async {
    final cutoff = now.subtract(const Duration(days: _syncLookbackDays));
    final allDbos = await _intakeRepository.getAllIntakesDBO();
    final items = <Map<String, dynamic>>[];

    for (final dbo in allDbos) {
      if (dbo.dateTime.isBefore(cutoff)) continue;
      final entity = IntakeEntity.fromIntakeDBO(dbo);
      final kcal = entity.totalKcal;
      if (kcal <= 0) continue;
      final mealType = switch (entity.type) {
        IntakeTypeEntity.breakfast => 'breakfast',
        IntakeTypeEntity.lunch => 'lunch',
        IntakeTypeEntity.dinner => 'dinner',
        IntakeTypeEntity.snack => 'snack',
      };
      items.add(<String, dynamic>{
        'clientRecordId': 'qingshu_intake_${entity.id}',
        'timeMillis': entity.dateTime.millisecondsSinceEpoch,
        'kcal': kcal,
        'carbsG': entity.totalCarbsGram,
        'proteinG': entity.totalProteinsGram,
        'fatG': entity.totalFatsGram,
        'name': entity.meal.name,
        'mealType': mealType,
        'version': now.millisecondsSinceEpoch,
      });
    }
    return await _reader.upsertNutritionRecords(items);
  }

  Future<int> _exportManualExercises(DateTime now) async {
    final cutoff = now.subtract(const Duration(days: _syncLookbackDays));
    final allDbos = await _userActivityRepository.getAllUserActivityDBO();
    final items = <Map<String, dynamic>>[];

    for (final dbo in allDbos) {
      // Never write back activities that came from Health Connect.
      if (dbo.externalId != null) continue;
      if (dbo.date.isBefore(cutoff)) continue;
      if (dbo.burnedKcal <= 0) continue;

      final durationMin = dbo.duration > 0 ? dbo.duration : 10.0;
      final start = dbo.date;
      final end = start.add(Duration(seconds: (durationMin * 60).round()));
      final title =
          dbo.physicalActivityDBO.specificActivity.isNotEmpty &&
              dbo.physicalActivityDBO.specificActivity != 'custom'
          ? dbo.physicalActivityDBO.specificActivity
          : '轻数运动记录';
      items.add(<String, dynamic>{
        'clientRecordId': 'qingshu_activity_${dbo.id}',
        'startMillis': start.millisecondsSinceEpoch,
        'endMillis': end.millisecondsSinceEpoch,
        'kcal': dbo.burnedKcal,
        'title': title,
        'version': now.millisecondsSinceEpoch,
      });
    }
    return await _reader.upsertExerciseRecords(items);
  }

  Future<int> _exportWeights(DateTime now) async {
    final cutoff = now.subtract(const Duration(days: _weightLookbackDays));
    final entries = await _getWeightLogUsecase.getAllEntries();
    final items = <Map<String, dynamic>>[];

    for (final e in entries) {
      if (e.note == _hcWeightNote) continue;
      if (e.weightKg <= 0) continue;
      final day = e.filedDay ?? e.date;
      if (day.isBefore(DateTime(cutoff.year, cutoff.month, cutoff.day))) {
        continue;
      }
      final dayKey = _dayKey(day);
      final reading = _dayKey(e.date) == dayKey
          ? e.date
          : DateTime(
              day.year,
              day.month,
              day.day,
              e.date.hour,
              e.date.minute,
              e.date.second,
            );
      if (reading.isAfter(now)) continue;
      items.add(<String, dynamic>{
        'clientRecordId': 'qingshu_weight_$dayKey',
        'timeMillis': reading.millisecondsSinceEpoch,
        'kg': e.weightKg,
        'version': now.millisecondsSinceEpoch,
      });
    }
    return await _reader.upsertWeightRecords(items);
  }

  Future<int> _exportHydration(
    List<DailyCalorieWindow> windows,
    int offsetMinutes,
  ) async {
    final items = <Map<String, dynamic>>[];
    final nowMillis = DateTime.now().millisecondsSinceEpoch;

    for (final w in windows) {
      final dayStart = DayBoundaryCalc.logicalDayOfMinutes(
        w.from,
        offsetMinutes,
      );
      final entries = await _getWaterIntakeUsecase.getEntriesForDay(
        dayStart,
        dayStartOffsetTotalMinutes: offsetMinutes,
      );
      final manualMl = entries
          .where((e) => !e.id.startsWith(_hcWaterIdPrefix))
          .fold<int>(0, (sum, e) => sum + e.amountMl);
      if (manualMl <= 0) continue;
      items.add(<String, dynamic>{
        'clientRecordId': 'qingshu_water_${w.dayKey}',
        'startMillis': w.from.millisecondsSinceEpoch,
        'endMillis': w.to.millisecondsSinceEpoch,
        'ml': manualMl.toDouble(),
        'version': nowMillis,
      });
    }
    return await _reader.upsertHydrationRecords(items);
  }

  List<DailyCalorieWindow> _buildRecentDayWindows({
    required DateTime now,
    required int days,
    required int offsetMinutes,
  }) {
    final today = DayBoundaryCalc.logicalDayOfMinutes(now, offsetMinutes);
    final startDay = today.subtract(Duration(days: days - 1));
    final windows = <DailyCalorieWindow>[];
    var cursor = startDay;
    while (!cursor.isAfter(today)) {
      final windowStart = DateTime(
        cursor.year,
        cursor.month,
        cursor.day,
      ).add(Duration(minutes: offsetMinutes));
      final nextDayStart = DateTime(
        cursor.year,
        cursor.month,
        cursor.day + 1,
      ).add(Duration(minutes: offsetMinutes));
      final windowEnd = nextDayStart.isAfter(now) ? now : nextDayStart;
      if (windowEnd.isAfter(windowStart)) {
        windows.add(
          DailyCalorieWindow(
            dayKey: _dayKey(cursor),
            from: windowStart,
            to: windowEnd,
          ),
        );
      }
      cursor = DateTime(cursor.year, cursor.month, cursor.day + 1);
    }
    return windows;
  }

  static String _dayKey(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
}
