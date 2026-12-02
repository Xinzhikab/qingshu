import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';

/// 最近使用过的动作记录（用于置顶显示 + 预填上次组数/次数/负重）。
class RecentExerciseLog {
  final String exerciseId;
  final bool bySets;
  final int sets;
  final int reps;
  final double weightKg;
  final int minutes;
  final int updatedAtMs;

  const RecentExerciseLog({
    required this.exerciseId,
    required this.bySets,
    required this.sets,
    required this.reps,
    required this.weightKg,
    required this.minutes,
    required this.updatedAtMs,
  });

  String get shortSummary {
    if (!bySets) return '$minutes分钟';
    final w = weightKg > 0
        ? ' ${weightKg == weightKg.roundToDouble() ? weightKg.round() : weightKg.toStringAsFixed(1)}kg'
        : '';
    return '$sets组×$reps次$w';
  }

  Map<String, dynamic> toMap() => {
        'id': exerciseId,
        'bySets': bySets,
        'sets': sets,
        'reps': reps,
        'weightKg': weightKg,
        'minutes': minutes,
        'updatedAtMs': updatedAtMs,
      };

  factory RecentExerciseLog.fromMap(Map<String, dynamic> map) =>
      RecentExerciseLog(
        exerciseId: (map['id'] ?? '').toString(),
        bySets: (map['bySets'] as bool?) ?? true,
        sets: (map['sets'] as num?)?.toInt() ?? 4,
        reps: (map['reps'] as num?)?.toInt() ?? 12,
        weightKg: (map['weightKg'] as num?)?.toDouble() ?? 0.0,
        minutes: (map['minutes'] as num?)?.toInt() ?? 20,
        updatedAtMs: (map['updatedAtMs'] as num?)?.toInt() ?? 0,
      );
}

class RecentExerciseStore {
  static const _boxName = 'RecentExerciseBox';
  static Box<String>? _box;

  static Future<Box<String>> _openBox() async {
    if (_box != null && _box!.isOpen) return _box!;
    _box = await Hive.openBox<String>(_boxName);
    return _box!;
  }

  static Future<void> record(RecentExerciseLog log) async {
    try {
      final box = await _openBox();
      await box.put(log.exerciseId, jsonEncode(log.toMap()));
    } catch (_) {}
  }

  static Future<Map<String, RecentExerciseLog>> loadMap() async {
    final result = <String, RecentExerciseLog>{};
    try {
      final box = await _openBox();
      for (final key in box.keys) {
        final raw = box.get(key);
        if (raw == null || raw.isEmpty) continue;
        final item = RecentExerciseLog.fromMap(
          jsonDecode(raw) as Map<String, dynamic>,
        );
        if (item.exerciseId.isNotEmpty) {
          result[item.exerciseId] = item;
        }
      }
    } catch (_) {}
    return result;
  }
}

/// 一条来自开源动作库（hasaneyldrm/exercises-dataset，MIT 协议，纯中文文字数据）的训练动作。
class ExerciseLibraryItem {
  final String id;
  final String name;
  final String nameZh;
  final String bodyPartCode;
  final String equipmentCode;
  final String targetCode;
  final List<String> stepsZh;

  const ExerciseLibraryItem({
    required this.id,
    required this.name,
    required this.nameZh,
    required this.bodyPartCode,
    required this.equipmentCode,
    required this.targetCode,
    required this.stepsZh,
  });

  String get displayName => nameZh.isNotEmpty ? nameZh : name;

  String get bodyPartZh =>
      ExerciseLibraryDataSource.bodyPartLabels[bodyPartCode] ?? bodyPartCode;

  String get equipmentZh =>
      ExerciseLibraryDataSource.equipmentLabels[equipmentCode] ?? equipmentCode;

  String get targetZh =>
      ExerciseLibraryDataSource.targetLabels[targetCode] ?? targetCode;

  double get estimatedMets => switch (bodyPartCode) {
        'cardio' => 7.5,
        'upper legs' => 5.5,
        'back' || 'chest' => 5.0,
        'shoulders' || 'upper arms' => 4.2,
        'waist' => 4.0,
        'lower legs' => 3.8,
        _ => 3.2,
      };

  factory ExerciseLibraryItem.fromJson(Map<String, dynamic> map) {
    final en = (map['n'] ?? '').toString();
    final zh = (map['nz'] ?? '').toString().trim();
    return ExerciseLibraryItem(
      id: (map['id'] ?? '').toString(),
      name: en,
      nameZh: zh.isNotEmpty ? zh : en,
      bodyPartCode: (map['b'] ?? '').toString(),
      equipmentCode: (map['e'] ?? '').toString(),
      targetCode: (map['t'] ?? '').toString(),
      stepsZh: (map['s'] is List)
          ? (map['s'] as List).map((e) => e.toString()).toList()
          : const [],
    );
  }
}

class ExerciseLibraryDataSource {
  ExerciseLibraryDataSource._();
  static final ExerciseLibraryDataSource instance =
      ExerciseLibraryDataSource._();

  static const Map<String, String> bodyPartLabels = {
    'chest': '胸部',
    'back': '背部',
    'upper legs': '大腿',
    'shoulders': '肩部',
    'upper arms': '上臂',
    'waist': '腰腹核心',
    'cardio': '有氧',
    'lower legs': '小腿',
    'lower arms': '前臂',
    'neck': '颈部',
  };

  static const Map<String, String> equipmentLabels = {
    'body weight': '自重',
    'barbell': '杠铃',
    'dumbbell': '哑铃',
    'cable': '绳索',
    'leverage machine': '固定器械',
    'smith machine': '史密斯机',
    'kettlebell': '壶铃',
    'band': '弹力带',
    'resistance band': '阻力带',
    'ez barbell': '曲杆杠铃',
    'assisted': '辅助器械',
    'stability ball': '瑜伽球',
    'medicine ball': '药球',
    'bosu ball': '波速球',
    'weighted': '负重',
    'olympic barbell': '奥杆杠铃',
    'trap bar': '六角杠铃',
    'rope': '战绳/绳索',
    'roller': '泡沫轴',
    'wheel roller': '健腹轮',
    'sled machine': '雪橇机',
    'elliptical machine': '椭圆机',
    'stationary bike': '动感单车',
    'stepmill machine': '爬楼机',
    'skierg machine': '滑雪机',
    'upper body ergometer': '上肢测功仪',
    'hammer': '健身锤',
    'tire': '轮胎',
  };

  static const Map<String, String> targetLabels = {
    'pectorals': '胸大肌',
    'lats': '背阔肌',
    'upper back': '上背部',
    'traps': '斜方肌',
    'spine': '竖脊肌',
    'quads': '股四头肌',
    'hamstrings': '腘绳肌',
    'glutes': '臀肌',
    'adductors': '大腿内收肌',
    'abductors': '髋外展肌',
    'calves': '小腿肌群',
    'delts': '三角肌',
    'biceps': '肱二头肌',
    'triceps': '肱三头肌',
    'forearms': '前臂肌群',
    'abs': '腹肌',
    'serratus anterior': '前锯肌',
    'cardiovascular system': '心肺有氧',
    'levator scapulae': '肩胛提肌',
  };

  List<ExerciseLibraryItem>? _cache;

  Future<List<ExerciseLibraryItem>> loadAll() async {
    if (_cache != null) return _cache!;
    final raw = await rootBundle.loadString('assets/data/exercises_zh.json');
    final decoded = jsonDecode(raw) as List<dynamic>;
    _cache = decoded
        .map((e) => ExerciseLibraryItem.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);
    return _cache!;
  }

  Future<List<ExerciseLibraryItem>> search({
    String query = '',
    String bodyPartCode = 'all',
    int limit = 120,
  }) async {
    final all = await loadAll();
    final q = query.trim().toLowerCase();
    final primary = <ExerciseLibraryItem>[];
    final secondary = <ExerciseLibraryItem>[];
    for (final item in all) {
      if (bodyPartCode != 'all' && item.bodyPartCode != bodyPartCode) {
        continue;
      }
      if (q.isEmpty) {
        primary.add(item);
        if (primary.length >= limit) break;
      } else {
        if (item.nameZh.toLowerCase().contains(q) ||
            item.name.toLowerCase().contains(q)) {
          primary.add(item);
        } else if (item.bodyPartZh.contains(q) ||
            item.targetZh.contains(q) ||
            item.equipmentZh.contains(q) ||
            item.stepsZh.any((s) => s.toLowerCase().contains(q))) {
          secondary.add(item);
        }
      }
    }
    if (primary.length >= limit) return primary.take(limit).toList();
    return [...primary, ...secondary.take(limit - primary.length)];
  }
}
