import 'dart:convert';
import 'package:hive_ce/hive.dart';
import 'package:synchronized/synchronized.dart';
import 'package:opennutritracker/core/utils/id_generator.dart';
import 'daily_diet_analysis_service.dart';

class DailyDietAnalysisCache {
  static final _lock = Lock();
  static Future<Box<String>> _open() =>
      Hive.openBox<String>('DailyDietAnalysisCache');

  static String fingerprint(
    DailyDietSnapshot snapshot, {
    required String subjectKey,
    required String dateKey,
    required Map<String, dynamic> nutrition,
  }) {
    dynamic canonical(dynamic value) {
      if (value is Map) {
        final keys = value.keys.map((e) => e.toString()).toList()..sort();
        return {for (final key in keys) key: canonical(value[key])};
      }
      if (value is List) return value.map(canonical).toList();
      return value;
    }

    final data = snapshot.toSyncJson()
      ..remove('updatedAtIso')
      ..remove('displayName');
    data['dateKey'] = dateKey;
    data['subjectKey'] = subjectKey;
    data['nutrition'] = nutrition;
    data['exactMeals'] = [
      for (final intake in [
        ...snapshot.breakfast,
        ...snapshot.lunch,
        ...snapshot.dinner,
        ...snapshot.snack,
      ])
        [
          intake.id,
          intake.amount,
          intake.unit,
          intake.meal.code,
          intake.meal.name,
          intake.totalKcal,
          intake.totalProteinsGram,
          intake.totalCarbsGram,
          intake.totalFatsGram,
        ],
    ];
    data['exactActivity'] = [
      for (final activity in snapshot.activities) activity.effectiveBurnedKcal,
    ];
    return IdGenerator.getContentID(jsonEncode(canonical(data)));
  }

  static Future<DailyDietAnalysisResult?> read(String key) async {
    try {
      final raw = (await _open()).get(key);
      if (raw == null) return null;
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return DailyDietAnalysisResult(
        score: map['score'] as int,
        headline: map['headline'] as String,
        highlights: List<String>.from(map['highlights']),
        gaps: List<String>.from(map['gaps']),
        nextMealAdvice: List<String>.from(map['advice']),
        isFromAi: true,
        sourceLabel: map['source'] as String,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<void> write(String key, DailyDietAnalysisResult result) =>
      _lock.synchronized(() async {
        if (!result.isFromAi) return;
        final box = await _open();
        await box.delete(key);
        await box.put(
          key,
          jsonEncode({
            'score': result.score,
            'headline': result.headline,
            'highlights': result.highlights,
            'gaps': result.gaps,
            'advice': result.nextMealAdvice,
            'source': result.sourceLabel,
          }),
        );
        while (box.length > 10) {
          await box.delete(box.keys.first);
        }
      });
}
