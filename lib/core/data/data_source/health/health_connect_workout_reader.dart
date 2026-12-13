import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:opennutritracker/core/data/data_source/health/external_workout.dart';
import 'package:opennutritracker/core/data/data_source/health/health_sync_preferences.dart';

/// A logical day window `[from, to)` used to aggregate daily active calories
/// from Health Connect.
class DailyCalorieWindow {
  /// Stable `YYYY-MM-DD` label for the logical day.
  final String dayKey;
  final DateTime from;
  final DateTime to;

  const DailyCalorieWindow({
    required this.dayKey,
    required this.from,
    required this.to,
  });
}

/// Summary of Health Connect permission grants on Android.
class HealthPermissionStatus {
  final int grantedCount;
  final int totalCount;
  final Set<String> granted;

  const HealthPermissionStatus({
    required this.grantedCount,
    required this.totalCount,
    required this.granted,
  });

  bool get allGranted => totalCount > 0 && grantedCount >= totalCount;
  bool get anyGranted => grantedCount > 0;

  bool has(String suffix) => granted.any((p) => p.endsWith(suffix));

  static const empty = HealthPermissionStatus(
    grantedCount: 0,
    totalCount: 0,
    granted: <String>{},
  );
}

/// Live snapshot of today's Health Connect metrics (plus latest weight/body fat).
class HealthTodaySnapshot {
  final double? activeCaloriesKcal;
  final double? totalCaloriesKcal;
  final String? totalCaloriesSource;
  final int totalCaloriesCoveredSec;
  final int? steps;
  final double? hydrationMl;
  final bool failed;
  final String? latestWeightSource;
  final double? latestWeightKg;
  final DateTime? latestWeightAt;
  final double? latestBodyFatPct;

  const HealthTodaySnapshot({
    this.failed = false,
    this.latestWeightSource,
    this.activeCaloriesKcal,
    this.totalCaloriesKcal,
    this.totalCaloriesSource,
    this.totalCaloriesCoveredSec = 0,
    this.steps,
    this.hydrationMl,
    this.latestWeightKg,
    this.latestWeightAt,
    this.latestBodyFatPct,
  });

  static const empty = HealthTodaySnapshot();
}

/// External weight measurement read from Health Connect.
class ExternalWeightRecord {
  final String uuid;
  final double weightKg;
  final DateTime time;
  final String? sourceName;

  final int? offsetSeconds;

  // Keep the calendar date at measurement, even after travelling.
  DateTime get localReading {
    if (offsetSeconds == null) return time.toLocal();
    final wall = time.toUtc().add(Duration(seconds: offsetSeconds!));
    return DateTime(
      wall.year,
      wall.month,
      wall.day,
      wall.hour,
      wall.minute,
      wall.second,
    );
  }

  const ExternalWeightRecord({
    this.offsetSeconds,
    required this.uuid,
    required this.weightKg,
    required this.time,
    this.sourceName,
  });
}

/// Android-only reader for finished Health Connect exercise sessions.
///
/// The `health` plugin cannot serve these: its workout read also reads
/// distance and steps, and Play's Health Connect permissions policy refused
/// both for this app. `MainActivity`'s `com.opennutritracker/health_connect`
/// channel reads the session records directly instead — see
/// `HealthConnectWorkoutReader.kt` for the full reasoning.
///
/// Returns workouts with no energy: a Health Connect session carries none of
/// its own, and attributing it from the calorie records is
/// [HealthPackageService]'s job.
class HealthConnectWorkoutReader {
  static const _channel = MethodChannel('com.opennutritracker/health_connect');

  static final _log = Logger('HealthConnectWorkoutReader');

  final MethodChannel _methodChannel;

  HealthConnectWorkoutReader({MethodChannel? channel})
    : _methodChannel = channel ?? _channel;

  /// The [PlatformException.code] Health Connect's request quota answers
  /// with ("Rate limited request quota has been exceeded"). The quota
  /// replenishes by itself, so unlike the other codes it is worth waiting out.
  static const rateLimitedCode = 'health_connect_rate_limited';

  /// Whether [error] is Health Connect refusing a call for quota reasons.
  static bool isRateLimited(Object error) =>
      error is PlatformException && error.code == rateLimitedCode;

  /// Whether the exercise and calorie read grants a workout import needs are
  /// both still held.
  ///
  /// Asked through this channel rather than the `health` plugin's
  /// `hasPermissions`, because the plugin's Android side makes that call in a
  /// coroutine with no exception handler: a Health Connect that is rate
  /// limited or unreachable ends the app's process, which no Dart `catch`
  /// can stop. Here the same failure arrives as a [PlatformException].
  ///
  /// Throws like [readExerciseSessions].
  Future<bool> hasWorkoutReadPermissions() async =>
      await _methodChannel.invokeMethod<bool>('hasWorkoutReadPermissions') ??
      false;

  /// Whether `READ_ACTIVE_CALORIES_BURNED` is granted for aggregating daily
  /// active energy from Health Connect.
  Future<bool> hasActiveCaloriesReadPermission() async =>
      await _methodChannel.invokeMethod<bool>(
        'hasActiveCaloriesReadPermission',
      ) ??
      false;

  /// Reads Health Connect's deduplicated daily active calories (`kcal`) for
  /// each logical day window via `ActiveCaloriesBurnedRecord.ACTIVE_CALORIES_TOTAL`.
  Future<Map<String, double>> readDailyActiveCalories(
    List<DailyCalorieWindow> windows,
  ) async {
    if (windows.isEmpty) return const <String, double>{};
    final payload = [
      for (final w in windows)
        <String, dynamic>{
          'dayKey': w.dayKey,
          'fromMillis': w.from.millisecondsSinceEpoch,
          'toMillis': w.to.millisecondsSinceEpoch,
        },
    ];
    final rows = await _methodChannel.invokeListMethod<dynamic>(
      'readDailyActiveCalories',
      <String, dynamic>{'windows': payload},
    );
    if (rows == null) return const <String, double>{};

    final result = <String, double>{};
    for (final row in rows) {
      if (row is! Map) continue;
      final dayKey = row['dayKey'];
      final kcal = row['kcal'];
      if (dayKey is String && kcal is num && kcal > 0) {
        result[dayKey] = kcal.toDouble();
      }
    }
    return result;
  }

  Future<HealthPermissionStatus> getPermissionStatus() async {
    final raw = await _methodChannel.invokeMapMethod<String, dynamic>(
      'getPermissionStatus',
    );
    return _parsePermissionStatus(raw);
  }

  Future<HealthPermissionStatus> requestAllHealthPermissions() async {
    final raw = await _methodChannel.invokeMapMethod<String, dynamic>(
      'requestAllHealthPermissions',
    );
    return _parsePermissionStatus(raw);
  }

  HealthPermissionStatus _parsePermissionStatus(Map<String, dynamic>? raw) {
    if (raw == null) return HealthPermissionStatus.empty;
    final grantedList =
        (raw['granted'] as List<dynamic>?)?.whereType<String>().toSet() ??
        const <String>{};
    final grantedCount =
        (raw['grantedCount'] as num?)?.toInt() ?? grantedList.length;
    final totalCount = (raw['totalCount'] as num?)?.toInt() ?? 12;
    return HealthPermissionStatus(
      grantedCount: grantedCount,
      totalCount: totalCount,
      granted: grantedList,
    );
  }

  Future<HealthTodaySnapshot> readTodaySnapshot({
    required DateTime from,
    required DateTime to,
    HealthSyncPreferences prefs = const HealthSyncPreferences(),
  }) async {
    final raw = await _methodChannel.invokeMapMethod<String, dynamic>(
      'readTodaySnapshot',
      <String, dynamic>{
        'metrics': [
          if (prefs.readActiveCalories) 'energy',
          if (prefs.readSteps) 'steps',
          if (prefs.readWeight) 'weight',
          if (prefs.readHydration) 'hydration',
        ],
        'fromMillis': from.millisecondsSinceEpoch,
        'toMillis': to.millisecondsSinceEpoch,
      },
    );
    if (raw == null) return const HealthTodaySnapshot(failed: true);
    raw.removeWhere(
      (key, _) => switch (key) {
        'steps' => !prefs.readSteps,
        'hydrationMl' => !prefs.readHydration,
        _ when key.startsWith('latest') => !prefs.readWeight,
        _ => !prefs.readActiveCalories,
      },
    );
    final weightMillis = (raw['latestWeightMillis'] as num?)?.toInt();
    return HealthTodaySnapshot(
      activeCaloriesKcal: (raw['activeCaloriesKcal'] as num?)?.toDouble(),
      totalCaloriesKcal: (raw['totalCaloriesKcal'] as num?)?.toDouble(),
      totalCaloriesSource: raw['totalCaloriesSource'] as String?,
      totalCaloriesCoveredSec:
          (raw['totalCaloriesCoveredSec'] as num?)?.toInt() ?? 0,
      steps: (raw['steps'] as num?)?.toInt(),
      hydrationMl: (raw['hydrationMl'] as num?)?.toDouble(),
      latestWeightSource: raw['latestWeightSource'] as String?,
      latestWeightKg: (raw['latestWeightKg'] as num?)?.toDouble(),
      latestWeightAt: weightMillis == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(weightMillis),
      latestBodyFatPct: (raw['latestBodyFatPct'] as num?)?.toDouble(),
    );
  }

  Future<List<ExternalWeightRecord>> readWeightRecords({
    required DateTime from,
    required DateTime to,
  }) async {
    final rows = await _methodChannel
        .invokeListMethod<dynamic>('readWeightRecords', <String, dynamic>{
          'fromMillis': from.millisecondsSinceEpoch,
          'toMillis': to.millisecondsSinceEpoch,
        });
    if (rows == null) return const <ExternalWeightRecord>[];
    final out = <ExternalWeightRecord>[];
    for (final row in rows) {
      if (row is! Map) continue;
      final uuid = row['uuid'];
      final kg = row['kg'];
      final timeMillis = row['timeMillis'];
      if (uuid is! String || kg is! num || timeMillis is! int) continue;
      if (kg <= 0) continue;
      out.add(
        ExternalWeightRecord(
          uuid: uuid,
          weightKg: kg.toDouble(),
          time: DateTime.fromMillisecondsSinceEpoch(timeMillis),
          offsetSeconds: row["offsetSeconds"] as int?,
          sourceName: row['sourceName'] as String?,
        ),
      );
    }
    return out;
  }

  Future<Map<String, double>> readDailyHydration(
    List<DailyCalorieWindow> windows,
  ) async {
    if (windows.isEmpty) return const <String, double>{};
    final payload = [
      for (final w in windows)
        <String, dynamic>{
          'dayKey': w.dayKey,
          'fromMillis': w.from.millisecondsSinceEpoch,
          'toMillis': w.to.millisecondsSinceEpoch,
        },
    ];
    final rows = await _methodChannel.invokeListMethod<dynamic>(
      'readDailyHydration',
      <String, dynamic>{'windows': payload},
    );
    if (rows == null) return const <String, double>{};
    final out = <String, double>{};
    for (final row in rows) {
      if (row is! Map) continue;
      final dayKey = row['dayKey'];
      final ml = row['ml'];
      if (dayKey is String && ml is num && ml > 0) {
        out[dayKey] = ml.toDouble();
      }
    }
    return out;
  }

  Future<int> upsertNutritionRecords(List<Map<String, dynamic>> items) async {
    if (items.isEmpty) return 0;
    return await _methodChannel.invokeMethod<int>(
          'upsertNutritionRecords',
          <String, dynamic>{'items': items},
        ) ??
        0;
  }

  Future<int> upsertExerciseRecords(List<Map<String, dynamic>> items) async {
    if (items.isEmpty) return 0;
    return await _methodChannel.invokeMethod<int>(
          'upsertExerciseRecords',
          <String, dynamic>{'items': items},
        ) ??
        0;
  }

  Future<int> upsertWeightRecords(List<Map<String, dynamic>> items) async {
    if (items.isEmpty) return 0;
    return await _methodChannel.invokeMethod<int>(
          'upsertWeightRecords',
          <String, dynamic>{'items': items},
        ) ??
        0;
  }

  Future<int> upsertHydrationRecords(List<Map<String, dynamic>> items) async {
    if (items.isEmpty) return 0;
    return await _methodChannel.invokeMethod<int>(
          'upsertHydrationRecords',
          <String, dynamic>{'items': items},
        ) ??
        0;
  }

  /// Sessions starting within `[from, to)`.
  ///
  /// Throws [PlatformException] when the platform refuses — code
  /// `permission_denied` for a revoked grant, [rateLimitedCode] when the
  /// request quota is spent, `health_connect_unavailable` for anything else.
  /// Callers treat all of them as a failed read rather than an empty one, so
  /// a refusal never advances the import watermark.
  Future<List<ExternalWorkout>> readExerciseSessions({
    required DateTime from,
    required DateTime to,
  }) async {
    final sessions = await _methodChannel
        .invokeListMethod<dynamic>('readExerciseSessions', <String, dynamic>{
          'fromMillis': from.millisecondsSinceEpoch,
          'toMillis': to.millisecondsSinceEpoch,
        });
    if (sessions == null) return const <ExternalWorkout>[];

    final workouts = <ExternalWorkout>[];
    for (final session in sessions) {
      final workout = _toWorkout(session);
      if (workout != null) workouts.add(workout);
    }
    return workouts;
  }

  /// One channel entry as an [ExternalWorkout], or null when it is missing
  /// something the import cannot do without. A single unreadable record is
  /// worth a log line, not a failed import of every other workout.
  ExternalWorkout? _toWorkout(dynamic session) {
    if (session is! Map) {
      _log.warning('Skipping health session: expected a map, got $session');
      return null;
    }
    final id = session['uuid'];
    final start = session['startMillis'];
    final end = session['endMillis'];
    final activityTypeName = session['activityTypeName'];
    if (id is! String ||
        start is! int ||
        end is! int ||
        activityTypeName is! String) {
      _log.warning('Skipping malformed health session: $session');
      return null;
    }
    final sourceName = session['sourceName'];
    final self = session['selfPackage'] as String?;
    if (self != null && self == sourceName) return null;
    return ExternalWorkout(
      selfPackage: self,
      canReadTotal: session['canReadTotal'] != false,
      id: id,
      start: DateTime.fromMillisecondsSinceEpoch(start),
      end: DateTime.fromMillisecondsSinceEpoch(end),
      activityTypeName: activityTypeName,
      sourceAppName: sourceName is String ? sourceName : null,
    );
  }
}
