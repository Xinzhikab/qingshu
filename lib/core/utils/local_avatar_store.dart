import 'dart:io';

import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';

/// 本地头像与自定义昵称存储（纯本地离线，不上传云端）。
class LocalProfileMeta {
  final String? avatarPath;
  final String? nickname;

  const LocalProfileMeta({this.avatarPath, this.nickname});
}

class LocalAvatarStore {
  LocalAvatarStore._();
  static final LocalAvatarStore instance = LocalAvatarStore._();

  static const _boxName = 'LocalUserProfileMetaBox';
  static const _keyAvatar = 'avatar_path';
  static const _keyNickname = 'nickname';

  Box<String>? _box;

  Future<Box<String>> _openBox() async {
    if (_box != null && _box!.isOpen) return _box!;
    _box = await Hive.openBox<String>(_boxName);
    return _box!;
  }

  Future<LocalProfileMeta> load() async {
    try {
      final box = await _openBox();
      final path = box.get(_keyAvatar);
      final validPath =
          (path != null && File(path).existsSync()) ? path : null;
      return LocalProfileMeta(
        avatarPath: validPath,
        nickname: box.get(_keyNickname),
      );
    } catch (_) {
      return const LocalProfileMeta();
    }
  }

  Future<String> saveAvatarFromFile(File source) async {
    final dir = await getApplicationDocumentsDirectory();
    final target = File(
      '${dir.path}${Platform.pathSeparator}qingshu_avatar_${DateTime.now().millisecondsSinceEpoch}.jpg',
    );
    await source.copy(target.path);
    final box = await _openBox();
    final oldPath = box.get(_keyAvatar);
    await box.put(_keyAvatar, target.path);
    if (oldPath != null && oldPath != target.path) {
      try {
        final oldFile = File(oldPath);
        if (oldFile.existsSync()) await oldFile.delete();
      } catch (_) {}
    }
    return target.path;
  }

  Future<void> clearAvatar() async {
    final box = await _openBox();
    final oldPath = box.get(_keyAvatar);
    await box.delete(_keyAvatar);
    if (oldPath != null) {
      try {
        final f = File(oldPath);
        if (f.existsSync()) await f.delete();
      } catch (_) {}
    }
  }

  Future<void> saveNickname(String nickname) async {
    final box = await _openBox();
    final trimmed = nickname.trim();
    if (trimmed.isEmpty) {
      await box.delete(_keyNickname);
    } else {
      await box.put(_keyNickname, trimmed);
    }
  }
}
