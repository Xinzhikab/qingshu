import 'package:shared_preferences/shared_preferences.dart';

/// Per-module toggles for Health Connect bi-directional sync.
///
/// Stored in SharedPreferences to avoid Hive schema migrations while keeping
/// every read/write data type independently configurable (all enabled by
/// default once the user turns on Health Connect sync).
class HealthSyncPreferences {
  static const _kReadActiveCalories = 'hc_sync_read_active_calories';
  static const _kReadWorkouts = 'hc_sync_read_workouts';
  static const _kReadSteps = 'hc_sync_read_steps';
  static const _kReadWeight = 'hc_sync_read_weight';
  static const _kReadHydration = 'hc_sync_read_hydration';
  static const _kWriteNutrition = 'hc_sync_write_nutrition';
  static const _kWriteExercise = 'hc_sync_write_exercise';
  static const _kWriteWeight = 'hc_sync_write_weight';
  static const _kWriteHydration = 'hc_sync_write_hydration';

  final bool readActiveCalories;
  final bool readWorkouts;
  final bool readSteps;
  final bool readWeight;
  final bool readHydration;
  final bool writeNutrition;
  final bool writeExercise;
  final bool writeWeight;
  final bool writeHydration;

  const HealthSyncPreferences({
    this.readActiveCalories = true,
    this.readWorkouts = true,
    this.readSteps = true,
    this.readWeight = true,
    this.readHydration = true,
    this.writeNutrition = true,
    this.writeExercise = true,
    this.writeWeight = true,
    this.writeHydration = true,
  });

  static Future<HealthSyncPreferences> load() async {
    final prefs = await SharedPreferences.getInstance();
    return HealthSyncPreferences(
      readActiveCalories: prefs.getBool(_kReadActiveCalories) ?? true,
      readWorkouts: prefs.getBool(_kReadWorkouts) ?? true,
      readSteps: prefs.getBool(_kReadSteps) ?? true,
      readWeight: prefs.getBool(_kReadWeight) ?? true,
      readHydration: prefs.getBool(_kReadHydration) ?? true,
      writeNutrition: prefs.getBool(_kWriteNutrition) ?? true,
      writeExercise: prefs.getBool(_kWriteExercise) ?? true,
      writeWeight: prefs.getBool(_kWriteWeight) ?? true,
      writeHydration: prefs.getBool(_kWriteHydration) ?? true,
    );
  }

  HealthSyncPreferences copyWith({
    bool? readActiveCalories,
    bool? readWorkouts,
    bool? readSteps,
    bool? readWeight,
    bool? readHydration,
    bool? writeNutrition,
    bool? writeExercise,
    bool? writeWeight,
    bool? writeHydration,
  }) => HealthSyncPreferences(
    readActiveCalories: readActiveCalories ?? this.readActiveCalories,
    readWorkouts: readWorkouts ?? this.readWorkouts,
    readSteps: readSteps ?? this.readSteps,
    readWeight: readWeight ?? this.readWeight,
    readHydration: readHydration ?? this.readHydration,
    writeNutrition: writeNutrition ?? this.writeNutrition,
    writeExercise: writeExercise ?? this.writeExercise,
    writeWeight: writeWeight ?? this.writeWeight,
    writeHydration: writeHydration ?? this.writeHydration,
  );

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kReadActiveCalories, readActiveCalories);
    await prefs.setBool(_kReadWorkouts, readWorkouts);
    await prefs.setBool(_kReadSteps, readSteps);
    await prefs.setBool(_kReadWeight, readWeight);
    await prefs.setBool(_kReadHydration, readHydration);
    await prefs.setBool(_kWriteNutrition, writeNutrition);
    await prefs.setBool(_kWriteExercise, writeExercise);
    await prefs.setBool(_kWriteWeight, writeWeight);
    await prefs.setBool(_kWriteHydration, writeHydration);
  }
}
