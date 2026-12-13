import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';

typedef FoodPhotoCompressor = Future<Uint8List?> Function(String sourcePath);

/// 食物库实拍封面图存储（同时支持自建食物与内置标准食物/补剂，不修改 `cn_food_db.json`）：
/// - 持久化映射：`FoodLibraryPhotoBox`（Hive `Box<String>`：`foodId -> food_library_images/<safeId>.webp`）
/// - 图片文件：统一压缩为 WebP（短边 512px、质量 78、去除 EXIF），存于 `<appDocs>/food_library_images/`
/// - 内存缓存：初始化后同步解析绝对路径，保证 120Hz 列表滚动零 `FutureBuilder`、零掉帧
class FoodPhotoStore {
  FoodPhotoStore._();

  static final FoodPhotoStore instance = FoodPhotoStore._();

  static const String boxName = 'FoodLibraryPhotoBox';
  static const String imageSubdir = 'food_library_images';
  static const String _extension = 'webp';

  final ValueNotifier<int> _revision = ValueNotifier<int>(0);
  Box<String>? _box;
  Map<String, String>? _cache;
  String? _docsDirPath;
  bool _loaded = false;
  Future<void>? _ensureLoadedFuture;
  FoodPhotoCompressor? _compressorOverride;

  /// 封面图索引加载完成或增删改后自增，供首页 `IntakeCard` 等调用方无感同步刷新。
  ValueListenable<int> get revision => _revision;

  /// 内存映射与文档目录路径是否均已就绪。
  bool get isLoaded => _loaded && _cache != null && _docsDirPath != null;

  void _bumpRevision() {
    _revision.value++;
  }

  /// 将任意 `foodId` 转换为安全的文件名（仅保留 `[a-zA-Z0-9_-]`，含其他字符或超长时附加稳定哈希防碰撞）。
  static String safeFileStem(String foodId) {
    final trimmed = foodId.trim();
    if (trimmed.isEmpty) return 'food';
    final sanitized = trimmed.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final needsHash = sanitized != trimmed || sanitized.length > 64;
    if (!needsHash) return sanitized;
    final prefix = sanitized.length > 48 ? sanitized.substring(0, 48) : sanitized;
    final cleanPrefix = prefix.isEmpty ? 'food' : prefix;
    return '${cleanPrefix}_${_fnv1aHex(trimmed)}';
  }

  static String _fnv1aHex(String input) {
    var hash = 0x811c9dc5;
    for (final unit in input.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  /// 生成持久化使用的相对路径（如 `food_library_images/user_food_123.webp`）。
  static String relativePathFor(String foodId) =>
      '$imageSubdir/${safeFileStem(foodId)}.$_extension';

  /// 校验并规范化相对路径，拒绝越权路径或非本目录路径。
  static String? sanitizeRelative(String? relative) {
    if (relative == null) return null;
    final trimmed = relative.trim();
    if (trimmed.isEmpty || trimmed.contains('\\')) return null;
    final parts = trimmed.split('/');
    if (parts.length != 2) return null;
    if (parts[0] != imageSubdir) return null;
    final fileName = parts[1];
    if (fileName.isEmpty || fileName.contains('..')) return null;
    return '$imageSubdir/$fileName';
  }

  /// 同步拼接绝对路径，供列表卡片在 `build()` 中零异步读取。
  static String? resolveAbsolutePath(
    String? docsDirPath,
    String? relativePath,
  ) {
    if (docsDirPath == null || docsDirPath.isEmpty) return null;
    final sanitized = sanitizeRelative(relativePath);
    if (sanitized == null) return null;
    final sep = docsDirPath.endsWith('/') || docsDirPath.endsWith('\\')
        ? ''
        : Platform.pathSeparator;
    final normalizedRel = sanitized.replaceAll('/', Platform.pathSeparator);
    return '$docsDirPath$sep$normalizedRel';
  }

  Future<Box<String>> _openBox() async {
    if (_box != null && _box!.isOpen) return _box!;
    _box = await Hive.openBox<String>(boxName);
    return _box!;
  }

  /// 获取并缓存应用文档目录路径（整个进程生命周期仅查询一次）。
  Future<String> getDocsDirPath() async {
    if (_docsDirPath != null && _docsDirPath!.isNotEmpty) {
      return _docsDirPath!;
    }
    final dir = await getApplicationDocumentsDirectory();
    _docsDirPath = dir.path;
    return _docsDirPath!;
  }

  /// 幂等、防并发重入地确保全量封面图映射与文档目录路径加载入内存；首次加载完成后递增 [revision]。
  Future<void> ensureLoaded() {
    if (isLoaded) return Future<void>.value();
    final inFlight = _ensureLoadedFuture;
    if (inFlight != null) return inFlight;
    final future = _doEnsureLoaded();
    _ensureLoadedFuture = future;
    return future;
  }

  Future<void> _doEnsureLoaded() async {
    try {
      await Future.wait([
        loadAll(),
        getDocsDirPath(),
      ]);
      final wasLoaded = _loaded;
      if (_cache != null && _docsDirPath != null && _docsDirPath!.isNotEmpty) {
        _loaded = true;
        if (!wasLoaded) {
          _bumpRevision();
        }
      }
    } catch (_) {
      // 容错：加载异常时不抛出，保持同步接口安全返回 null
    } finally {
      _ensureLoadedFuture = null;
    }
  }

  /// 同步零异步读取某条食物的本地封面图绝对路径；未加载或无图时安全返回 `null`，绝不抛错。
  String? getAbsolutePathSync(String? foodId) {
    if (foodId == null) return null;
    final id = foodId.trim();
    if (id.isEmpty) return null;
    final cache = _cache;
    final docs = _docsDirPath;
    if (cache == null || docs == null || docs.isEmpty) return null;
    return resolveAbsolutePath(docs, cache[id]);
  }

  /// 加载全量 `foodId -> relativePath` 映射（优先走内存缓存）。
  Future<Map<String, String>> loadAll() async {
    if (_cache != null) return Map<String, String>.unmodifiable(_cache!);
    try {
      final box = await _openBox();
      final result = _readBoxMap(box);
      _cache = result;
      return Map<String, String>.unmodifiable(result);
    } catch (_) {
      return const {};
    }
  }

  Map<String, String> _readBoxMap(Box<String> box) {
    final result = <String, String>{};
    for (final entry in box.toMap().entries) {
      final key = entry.key.toString().trim();
      final rel = sanitizeRelative(entry.value);
      if (key.isNotEmpty && rel != null) {
        result[key] = rel;
      }
    }
    return result;
  }

  /// 查询单条食物的相对封面图路径。
  Future<String?> getRelativePath(String foodId) async {
    final id = foodId.trim();
    if (id.isEmpty) return null;
    final all = await loadAll();
    return all[id];
  }

  /// 压缩并保存食物封面图，返回持久化相对路径；若 [deleteSource] 为 true，结束后清理 picker 临时文件。
  Future<String?> saveFromFile({
    required String foodId,
    required String sourcePath,
    bool deleteSource = true,
  }) async {
    final id = foodId.trim();
    if (id.isEmpty || sourcePath.trim().isEmpty) return null;

    final sourceFile = File(sourcePath);
    if (!await sourceFile.exists()) return null;

    final docsPath = await getDocsDirPath();
    final relPath = relativePathFor(id);
    final destPath = resolveAbsolutePath(docsPath, relPath);
    if (destPath == null) return null;

    try {
      final dir = Directory(
        '$docsPath${Platform.pathSeparator}$imageSubdir',
      );
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }

      final compressed = await _compressToWebP(sourcePath);
      if (compressed != null && compressed.isNotEmpty) {
        await File(destPath).writeAsBytes(compressed, flush: true);
      } else if (sourceFile.absolute.path != File(destPath).absolute.path) {
        await sourceFile.copy(destPath);
      }

      final box = await _openBox();
      final previousRel = sanitizeRelative(box.get(id));
      await box.put(id, relPath);
      final updated = _cache != null
          ? Map<String, String>.from(_cache!)
          : _readBoxMap(box);
      updated[id] = relPath;
      _cache = updated;
      _docsDirPath = docsPath;
      _loaded = true;

      // 若历史上存在不同文件名的旧图，顺手清理避免孤立文件残留
      if (previousRel != null && previousRel != relPath) {
        final oldAbs = resolveAbsolutePath(docsPath, previousRel);
        if (oldAbs != null) {
          final oldFile = File(oldAbs);
          if (await oldFile.exists()) {
            await oldFile.delete();
          }
        }
      }
      _bumpRevision();
      return relPath;
    } finally {
      if (deleteSource) {
        try {
          if (sourceFile.absolute.path != File(destPath).absolute.path &&
              await sourceFile.exists()) {
            await sourceFile.delete();
          }
        } catch (_) {
          // 清理临时缓存失败不影响主流程
        }
      }
    }
  }

  /// 删除某条食物的封面图映射，并同步清理本地 `.webp` 文件。
  Future<void> remove(String foodId) async {
    final id = foodId.trim();
    if (id.isEmpty) return;
    try {
      if (_box == null &&
          !Hive.isBoxOpen(boxName) &&
          !await Hive.boxExists(boxName)) {
        return;
      }
      final box = await _openBox();
      final existingRel = sanitizeRelative(box.get(id));
      final hadKey = box.containsKey(id) || (_cache?.containsKey(id) ?? false);
      if (box.containsKey(id)) {
        await box.delete(id);
      }
      if (_cache != null) {
        final updated = Map<String, String>.from(_cache!)..remove(id);
        _cache = updated;
      }
      if (existingRel != null) {
        final docsPath = await getDocsDirPath();
        final absPath = resolveAbsolutePath(docsPath, existingRel);
        if (absPath != null) {
          final file = File(absPath);
          if (await file.exists()) {
            await file.delete();
          }
        }
      }
      if (hadKey) {
        _bumpRevision();
      }
    } catch (_) {
      // 忽略极端环境下的文件删除异常，确保删食物主流程不中断
    }
  }

  /// 同名自建合并时调用：若保留项 [keepId] 无图（或本地文件已缺失），
  /// 自动继承首个存在实拍图的被删项图片并复制到 [keepId] 对应文件。
  Future<bool> inheritIfMissing({
    required String keepId,
    required Iterable<String> removeIds,
  }) async {
    final targetKeep = keepId.trim();
    if (targetKeep.isEmpty) return false;
    if (_box == null &&
        !Hive.isBoxOpen(boxName) &&
        !await Hive.boxExists(boxName)) {
      return false;
    }
    final box = await _openBox();
    final keepRel = sanitizeRelative(box.get(targetKeep));
    String? docsPath;

    if (keepRel != null) {
      docsPath = await getDocsDirPath();
      final keepAbs = resolveAbsolutePath(docsPath, keepRel);
      if (keepAbs != null && await File(keepAbs).exists()) {
        return false;
      }
    }

    for (final rawId in removeIds) {
      final rid = rawId.trim();
      if (rid.isEmpty || rid == targetKeep) continue;
      final donorRel = sanitizeRelative(box.get(rid));
      if (donorRel == null) continue;
      docsPath ??= await getDocsDirPath();
      final donorAbs = resolveAbsolutePath(docsPath, donorRel);
      if (donorAbs == null) continue;
      final donorFile = File(donorAbs);
      if (!await donorFile.exists()) continue;

      final destRel = relativePathFor(targetKeep);
      final destAbs = resolveAbsolutePath(docsPath, destRel);
      if (destAbs == null) continue;
      final dir = Directory('$docsPath${Platform.pathSeparator}$imageSubdir');
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      if (donorFile.absolute.path != File(destAbs).absolute.path) {
        await donorFile.copy(destAbs);
      }
      await box.put(targetKeep, destRel);
      final updated = _cache != null
          ? Map<String, String>.from(_cache!)
          : _readBoxMap(box);
      updated[targetKeep] = destRel;
      _cache = updated;
      _docsDirPath = docsPath;
      _loaded = true;
      _bumpRevision();
      return true;
    }
    return false;
  }

  /// 预留给 2 号部门（WebDAV / ZIP 备份）读取所有有效相对路径映射。
  Future<Map<String, String>> exportAllRelativePaths() => loadAll();

  Future<Uint8List?> _compressToWebP(String sourcePath) async {
    final custom = _compressorOverride;
    if (custom != null) return custom(sourcePath);
    try {
      return await FlutterImageCompress.compressWithFile(
        sourcePath,
        format: CompressFormat.webp,
        quality: 78,
        minWidth: 512,
        minHeight: 512,
        keepExif: false,
      );
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  void resetForTest({
    Box<String>? box,
    String? docsDirPath,
    FoodPhotoCompressor? compressor,
  }) {
    _box = box;
    _cache = null;
    _docsDirPath = docsDirPath;
    _loaded = false;
    _ensureLoadedFuture = null;
    _compressorOverride = compressor;
    _bumpRevision();
  }
}
