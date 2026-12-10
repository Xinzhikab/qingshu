import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';

/// 内置氛围渐变壁纸与主题搭配预设（零网络依赖，开箱即享毛玻璃与协调配色）。
class WallpaperPreset {
  final String id;
  final String name;
  final String subtitle;
  final List<Color> lightColors;
  final List<Color> darkColors;
  final Color accentGlow;

  const WallpaperPreset({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.lightColors,
    required this.darkColors,
    required this.accentGlow,
  });

  /// 推荐搭配的主题强调色（与壁纸氛围色调协调）。
  Color get recommendedAccent => accentGlow;

  static const List<WallpaperPreset> all = [
    WallpaperPreset(
      id: 'aurora_teal',
      name: '晨雾青岚',
      subtitle: '清润青绿',
      lightColors: [Color(0xFFD9F3EA), Color(0xFFE7F0FD), Color(0xFFF6F2FA)],
      darkColors: [Color(0xFF0A2622), Color(0xFF0F202D), Color(0xFF141824)],
      accentGlow: Color(0xFF1F7A70),
    ),
    WallpaperPreset(
      id: 'sunset_peach',
      name: '暮光暖橘',
      subtitle: '温润朝霞',
      lightColors: [Color(0xFFFFE4D6), Color(0xFFFFF0DB), Color(0xFFFCE3EC)],
      darkColors: [Color(0xFF2D1917), Color(0xFF2A1D24), Color(0xFF181622)],
      accentGlow: Color(0xFFE06B3E),
    ),
    WallpaperPreset(
      id: 'midnight_ocean',
      name: '深海极光',
      subtitle: '澄澈靛蓝',
      lightColors: [Color(0xFFD6E6FF), Color(0xFFDCF6F3), Color(0xFFEAE3FF)],
      darkColors: [Color(0xFF0B1930), Color(0xFF0C2632), Color(0xFF1A1432)],
      accentGlow: Color(0xFF2B74DA),
    ),
    WallpaperPreset(
      id: 'sakura_mist',
      name: '樱落云霞',
      subtitle: '柔粉星云',
      lightColors: [Color(0xFFFDE2EC), Color(0xFFF3E8FF), Color(0xFFE6F4FF)],
      darkColors: [Color(0xFF2A1624), Color(0xFF1E172E), Color(0xFF141C2B)],
      accentGlow: Color(0xFFD14F82),
    ),
    WallpaperPreset(
      id: 'forest_moss',
      name: '森野松绿',
      subtitle: '冷杉清风',
      lightColors: [Color(0xFFDDF3DF), Color(0xFFEBF7E6), Color(0xFFF3F6E9)],
      darkColors: [Color(0xFF0F2418), Color(0xFF132920), Color(0xFF141E1C)],
      accentGlow: Color(0xFF2E8555),
    ),
    WallpaperPreset(
      id: 'lavender_dusk',
      name: '暮紫星河',
      subtitle: '微薰紫雾',
      lightColors: [Color(0xFFEAE2FF), Color(0xFFE6EEFF), Color(0xFFF9E8F6)],
      darkColors: [Color(0xFF1C1532), Color(0xFF161D33), Color(0xFF24162A)],
      accentGlow: Color(0xFF7357D6),
    ),
  ];

  static WallpaperPreset? byId(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final p in all) {
      if (p.id == id) return p;
    }
    return null;
  }
}

/// 首页底部同级 Tab（首页 / 进展 / 日用 / 我的）切换动效风格。
enum TabTransitionStyle {
  sharedAxis('shared_axis', '横向共享轴', 'M3 方向滑切'),
  swipe('swipe', '手势横划', '支持划页 · 随指联动'),
  verticalLift('vertical_lift', '纵向轻浮', '玻璃卡片轻盈浮现'),
  fadeThrough('fade_through', '微缩淡穿', '原地缩放柔和切换'),
  instant('instant', '极速直出', 'iOS 干脆零延迟');

  final String id;
  final String label;
  final String subtitle;

  const TabTransitionStyle(this.id, this.label, this.subtitle);

  static TabTransitionStyle fromId(String? id) {
    for (final v in values) {
      if (v.id == id) return v;
    }
    return TabTransitionStyle.sharedAxis;
  }
}

/// 二级页面（食物库 / 打卡日历 / 设置 / 详情页）打开与返回转场风格。
enum PageTransitionStyle {
  fadeForwards('fade_forwards', '横向平推', 'Android 16 M3 共享轴'),
  sharedZ('shared_z', '景深缩放', '澎湃 / Pixel Z 轴浮现'),
  bottomLift('bottom_lift', '玻璃微浮', '现代卡片轻柔上浮'),
  parallaxPush('parallax_push', '全幅视差', 'iOS / OriginOS 侧推');

  final String id;
  final String label;
  final String subtitle;

  const PageTransitionStyle(this.id, this.label, this.subtitle);

  static PageTransitionStyle fromId(String? id) {
    for (final v in values) {
      if (v.id == id) return v;
    }
    return PageTransitionStyle.fadeForwards;
  }
}

/// 壁纸与毛玻璃、全局切换动效配置。
class WallpaperConfig {
  final String? imagePath;
  final String? presetId;
  final double wallpaperBlur; // 0.0 ~ 30.0（固定背景模糊，GPU 纹理缓存）
  final double glassBlur; // 0.0 ~ 24.0（卡片/底栏毛玻璃 BackdropFilter）
  final double cardOpacity; // 0.25 ~ 0.95（玻璃卡片不透明度）
  final double navOpacity; // 0.40 ~ 1.00（底部导航栏独立不透明度）
  final double overlayOpacity; // 0.0 ~ 0.70（背景柔光/暗角遮罩深浅）
  final int imageVersion;
  final TabTransitionStyle tabTransition;
  final PageTransitionStyle pageTransition;

  const WallpaperConfig({
    this.imagePath,
    this.presetId,
    this.wallpaperBlur = 6.0,
    this.glassBlur = 14.0,
    this.cardOpacity = 0.72,
    this.navOpacity = 0.94,
    this.overlayOpacity = 0.16,
    this.imageVersion = 0,
    this.tabTransition = TabTransitionStyle.sharedAxis,
    this.pageTransition = PageTransitionStyle.fadeForwards,
  });

  bool get hasCustomImage => imagePath != null && imagePath!.isNotEmpty;
  bool get hasPreset => WallpaperPreset.byId(presetId) != null;
  bool get hasWallpaper => hasCustomImage || hasPreset;

  WallpaperConfig copyWith({
    String? imagePath,
    bool clearImagePath = false,
    String? presetId,
    bool clearPresetId = false,
    double? wallpaperBlur,
    double? glassBlur,
    double? cardOpacity,
    double? navOpacity,
    double? overlayOpacity,
    int? imageVersion,
    TabTransitionStyle? tabTransition,
    PageTransitionStyle? pageTransition,
  }) {
    return WallpaperConfig(
      imagePath: clearImagePath ? null : (imagePath ?? this.imagePath),
      presetId: clearPresetId ? null : (presetId ?? this.presetId),
      wallpaperBlur:
          (wallpaperBlur ?? this.wallpaperBlur).clamp(0.0, 30.0),
      glassBlur: (glassBlur ?? this.glassBlur).clamp(0.0, 24.0),
      cardOpacity: (cardOpacity ?? this.cardOpacity).clamp(0.25, 0.95),
      navOpacity: (navOpacity ?? this.navOpacity).clamp(0.40, 1.00),
      overlayOpacity:
          (overlayOpacity ?? this.overlayOpacity).clamp(0.0, 0.70),
      imageVersion: imageVersion ?? this.imageVersion,
      tabTransition: tabTransition ?? this.tabTransition,
      pageTransition: pageTransition ?? this.pageTransition,
    );
  }

  Map<String, dynamic> toMap() => {
        'imagePath': imagePath,
        'presetId': presetId,
        'wallpaperBlur': wallpaperBlur,
        'glassBlur': glassBlur,
        'cardOpacity': cardOpacity,
        'navOpacity': navOpacity,
        'overlayOpacity': overlayOpacity,
        'imageVersion': imageVersion,
        'tabTransition': tabTransition.id,
        'pageTransition': pageTransition.id,
      };

  factory WallpaperConfig.fromMap(Map<String, dynamic> map) => WallpaperConfig(
        imagePath: map['imagePath'] as String?,
        presetId: map['presetId'] as String?,
        wallpaperBlur:
            ((map['wallpaperBlur'] as num?)?.toDouble() ?? 6.0).clamp(0.0, 30.0),
        glassBlur:
            ((map['glassBlur'] as num?)?.toDouble() ?? 14.0).clamp(0.0, 24.0),
        cardOpacity:
            ((map['cardOpacity'] as num?)?.toDouble() ?? 0.72).clamp(0.25, 0.95),
        navOpacity:
            ((map['navOpacity'] as num?)?.toDouble() ?? 0.94).clamp(0.40, 1.00),
        overlayOpacity:
            ((map['overlayOpacity'] as num?)?.toDouble() ?? 0.16).clamp(0.0, 0.70),
        imageVersion: (map['imageVersion'] as num?)?.toInt() ?? 0,
        tabTransition: TabTransitionStyle.fromId(map['tabTransition'] as String?),
        pageTransition:
            PageTransitionStyle.fromId(map['pageTransition'] as String?),
      );
}

/// 全局壁纸与毛玻璃状态管理（Hive 持久化，启动即加载，改动实时生效）。
class WallpaperProvider extends ChangeNotifier {
  static const _boxName = 'WallpaperSettingsBox';
  static const _configKey = 'config_v1';

  Box<String>? _box;
  WallpaperConfig _config = const WallpaperConfig();

  WallpaperConfig get config => _config;
  bool get hasWallpaper => _config.hasWallpaper;

  Future<Box<String>> _openBox() async {
    if (_box != null && _box!.isOpen) return _box!;
    _box = await Hive.openBox<String>(_boxName);
    return _box!;
  }

  Future<void> load() async {
    try {
      final box = await _openBox();
      final raw = box.get(_configKey);
      if (raw == null || raw.isEmpty) return;
      final parsed = WallpaperConfig.fromMap(
        jsonDecode(raw) as Map<String, dynamic>,
      );
      if (parsed.hasCustomImage && !File(parsed.imagePath!).existsSync()) {
        _config = parsed.copyWith(clearImagePath: true);
      } else {
        _config = parsed;
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _persist() async {
    try {
      final box = await _openBox();
      await box.put(_configKey, jsonEncode(_config.toMap()));
    } catch (_) {}
  }

  /// 将相册选中的图片拷贝至应用私有目录持久化，避免原图被清理导致壁纸失效。
  Future<void> setCustomImage(String sourcePath) async {
    final src = File(sourcePath);
    if (!await src.exists()) return;

    final docDir = await getApplicationDocumentsDirectory();
    final dir = Directory('${docDir.path}/wallpaper');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final oldPath = _config.imagePath;
    final nextVersion = _config.imageVersion + 1;
    final ext = sourcePath.toLowerCase().endsWith('.png') ? 'png' : 'jpg';
    final destPath = '${dir.path}/bg_$nextVersion.$ext';
    await src.copy(destPath);

    // 清理旧壁纸文件与图片缓存
    if (oldPath != null && oldPath != destPath) {
      try {
        final oldFile = File(oldPath);
        if (await oldFile.exists()) {
          await oldFile.delete();
        }
        PaintingBinding.instance.imageCache.evict(FileImage(oldFile));
      } catch (_) {}
    }

    _config = _config.copyWith(
      imagePath: destPath,
      clearPresetId: true,
      imageVersion: nextVersion,
    );
    notifyListeners();
    await _persist();
  }

  Future<void> setPreset(String presetId) async {
    if (WallpaperPreset.byId(presetId) == null) return;
    _config = _config.copyWith(
      presetId: presetId,
      clearImagePath: true,
    );
    notifyListeners();
    await _persist();
  }

  Future<void> updateEffects({
    double? wallpaperBlur,
    double? glassBlur,
    double? cardOpacity,
    double? navOpacity,
    double? overlayOpacity,
    bool persist = true,
  }) async {
    _config = _config.copyWith(
      wallpaperBlur: wallpaperBlur,
      glassBlur: glassBlur,
      cardOpacity: cardOpacity,
      navOpacity: navOpacity,
      overlayOpacity: overlayOpacity,
    );
    notifyListeners();
    if (persist) {
      await _persist();
    }
  }

  /// 更新首页同级 Tab 切换或二级页面转场动效风格，立即全局生效并持久化。
  Future<void> updateMotion({
    TabTransitionStyle? tabTransition,
    PageTransitionStyle? pageTransition,
  }) async {
    if (tabTransition == null && pageTransition == null) return;
    _config = _config.copyWith(
      tabTransition: tabTransition,
      pageTransition: pageTransition,
    );
    notifyListeners();
    await _persist();
  }

  Future<void> clearWallpaper() async {
    final oldPath = _config.imagePath;
    if (oldPath != null) {
      try {
        final oldFile = File(oldPath);
        if (await oldFile.exists()) {
          await oldFile.delete();
        }
        PaintingBinding.instance.imageCache.evict(FileImage(oldFile));
      } catch (_) {}
    }
    _config = _config.copyWith(
      clearImagePath: true,
      clearPresetId: true,
    );
    notifyListeners();
    await _persist();
  }
}
