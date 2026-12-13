import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:path_provider/path_provider.dart';

/// 一条「先拍后记」暂存餐食照片记录（S1）。
class PendingMealPhoto {
  final String id;
  final String imagePath;
  final String mealTypeName;
  final int capturedAtMs;
  final String note;

  const PendingMealPhoto({
    required this.id,
    required this.imagePath,
    required this.mealTypeName,
    required this.capturedAtMs,
    this.note = '',
  });

  DateTime get capturedAt => DateTime.fromMillisecondsSinceEpoch(capturedAtMs);

  IntakeTypeEntity get mealType => switch (mealTypeName) {
        'breakfast' => IntakeTypeEntity.breakfast,
        'lunch' => IntakeTypeEntity.lunch,
        'dinner' => IntakeTypeEntity.dinner,
        _ => IntakeTypeEntity.snack,
      };

  String get mealTypeLabel => switch (mealType) {
        IntakeTypeEntity.breakfast => '早餐',
        IntakeTypeEntity.lunch => '午餐',
        IntakeTypeEntity.dinner => '晚餐',
        IntakeTypeEntity.snack => '加餐',
      };

  Map<String, dynamic> toMap() => {
        'id': id,
        'imagePath': imagePath,
        'mealTypeName': mealTypeName,
        'capturedAtMs': capturedAtMs,
        'note': note,
      };

  factory PendingMealPhoto.fromMap(Map<String, dynamic> map) =>
      PendingMealPhoto(
        id: map['id'] as String,
        imagePath: map['imagePath'] as String,
        mealTypeName: (map['mealTypeName'] as String?) ?? 'lunch',
        capturedAtMs: (map['capturedAtMs'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch,
        note: (map['note'] as String?) ?? '',
      );
}

/// 本地 Hive 存储：「先拍后记」功能开关 + 暂存照片队列。
class PendingMealPhotoStore {
  static const _boxName = 'PendingMealPhotoBox';
  static const _enabledKey = '__enabled__';

  static final ValueNotifier<int> revision = ValueNotifier<int>(0);
  static Box<String>? _box;

  static Future<Box<String>> _openBox() async {
    if (_box != null && _box!.isOpen) return _box!;
    _box = await Hive.openBox<String>(_boxName);
    return _box!;
  }

  static Future<bool> isEnabled() async {
    final box = await _openBox();
    final raw = box.get(_enabledKey);
    return raw == null ? true : raw == 'true';
  }

  static Future<void> setEnabled(bool enabled) async {
    final box = await _openBox();
    await box.put(_enabledKey, enabled ? 'true' : 'false');
    revision.value++;
  }

  static Future<List<PendingMealPhoto>> loadAll() async {
    final box = await _openBox();
    final list = <PendingMealPhoto>[];
    for (final key in box.keys) {
      if (key == _enabledKey) continue;
      final raw = box.get(key);
      if (raw == null || raw.isEmpty) continue;
      try {
        list.add(
          PendingMealPhoto.fromMap(jsonDecode(raw) as Map<String, dynamic>),
        );
      } catch (_) {}
    }
    list.sort((a, b) => b.capturedAtMs.compareTo(a.capturedAtMs));
    return list;
  }

  static Future<PendingMealPhoto> addPhoto({
    required File sourceFile,
    required IntakeTypeEntity mealType,
    String note = '',
  }) async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/pending_meal_photos');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final id = 'pmp_$nowMs';
    final targetPath = '${dir.path}/$id.jpg';
    await sourceFile.copy(targetPath);

    final record = PendingMealPhoto(
      id: id,
      imagePath: targetPath,
      mealTypeName: mealType.name,
      capturedAtMs: nowMs,
      note: note.trim(),
    );
    final box = await _openBox();
    await box.put(id, jsonEncode(record.toMap()));
    revision.value++;
    return record;
  }

  static final _saving = <String>{};

  // Persist progress on the photo itself. A crash between the two Hive
  // writes is ambiguous: stop for reconciliation instead of replaying it.
  static Future<void> saveBatch({
    required String id,
    required String imagePath,
    required List<String> keys,
    required Future<void> Function(int) write,
    required bool complete,
  }) async {
    if (keys.isEmpty) return;
    if (!_saving.add(id)) throw StateError('正在保存这张照片');
    try {
      final box = await _openBox();
      final raw = box.get(id);
      if (raw == null) throw StateError('照片已处理');
      final record = jsonDecode(raw) as Map<String,dynamic>;
      if (record['imagePath'] != imagePath || record['saving'] != null) {
        throw StateError('请先核对日记中的记录');
      }
      final done = List<String>.from(record['saved'] ?? const []);
      final remaining = [...done];
      for (final key in keys) {
        remaining.remove(key);
      }
      if (remaining.isNotEmpty) throw StateError('已入账项目发生变化，请先核对日记');
      final skip = [...done];
      for (var i = 0; i < keys.length; i++) {
        if (skip.remove(keys[i])) continue;
        record['saving'] = keys[i];
        await box.put(id, jsonEncode(record));
        try {
          await write(i);
        } catch (_) {
          record.remove('saving');
          await box.put(id, jsonEncode(record));
          rethrow;
        }
        done.add(keys[i]);
        record.remove('saving');
        record['saved'] = done;
        await box.put(id, jsonEncode(record));
      }
      if (complete) await _remove(id);
    } finally {
      _saving.remove(id);
    }
  }

  static Future<void> remove(String id) async {
    if (!_saving.add(id)) return;
    try {
      await _remove(id);
    } finally {
      _saving.remove(id);
    }
  }

  static Future<void> _remove(String id) async {
    final box = await _openBox();
    final raw = box.get(id);
    await box.delete(id);
    revision.value++;
    if (raw != null) {
      try {
        final rec =
            PendingMealPhoto.fromMap(jsonDecode(raw) as Map<String, dynamic>);
        final file = File(rec.imagePath);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
    }
  }
}
