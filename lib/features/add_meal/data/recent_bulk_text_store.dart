import 'dart:convert';
import 'package:hive_ce/hive.dart';

class RecentBulkTextStore {
  static Future<Box<String>> _open() =>
      Hive.openBox<String>('RecentBulkTextBox');
  static Future<List<String>> load() async {
    final raw = (await _open()).get('recent');
    return raw == null ? [] : List<String>.from(jsonDecode(raw) as List);
  }

  static Future<void> save(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final previous = await load();
    await (await _open()).put(
      'recent',
      jsonEncode(
        [
          trimmed,
          ...previous.where((entry) => entry != trimmed),
        ].take(5).toList(),
      ),
    );
  }
}
