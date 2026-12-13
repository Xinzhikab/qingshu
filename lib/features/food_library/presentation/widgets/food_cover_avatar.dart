import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';

enum FoodPhotoSheetAction { camera, gallery, remove }

/// 食物库封面缩略图与分类占位组件（零 `FutureBuilder`、零 `BackdropFilter`）：
/// - 有实拍图时使用 `cacheWidth = (size * dpr).round()` 按实际像素解码，避免 120Hz 列表掉帧
/// - 本地文件缺失或解码失败时优雅回退至低饱和分类占位图标
class FoodCoverAvatar extends StatelessWidget {
  final String category;
  final bool isSupplement;
  final String? absPhotoPath;
  final double size;
  final double borderRadius;
  final bool circular;
  final bool showEmptyCameraBadge;
  final int photoRevision;

  const FoodCoverAvatar({
    super.key,
    required this.category,
    required this.isSupplement,
    this.absPhotoPath,
    this.size = 44,
    this.borderRadius = 10,
    this.circular = false,
    this.showEmptyCameraBadge = false,
    this.photoRevision = 0,
  });

  factory FoodCoverAvatar.forItem(
    FoodLibraryItem item, {
    Key? key,
    String? absPhotoPath,
    double size = 44,
    double borderRadius = 10,
    bool circular = false,
    bool showEmptyCameraBadge = false,
    int photoRevision = 0,
  }) {
    return FoodCoverAvatar(
      key: key,
      category: item.category,
      isSupplement: item.isSupplement,
      absPhotoPath: absPhotoPath,
      size: size,
      borderRadius: borderRadius,
      circular: circular,
      showEmptyCameraBadge: showEmptyCameraBadge,
      photoRevision: photoRevision,
    );
  }

  static IconData iconForCategory(String category, {required bool isSupplement}) {
    if (isSupplement || category.contains('补给') || category.contains('补剂')) {
      return Icons.medication_outlined;
    }
    if (category.contains('主食') || category.contains('谷') || category.contains('薯')) {
      return Icons.rice_bowl_outlined;
    }
    if (category.contains('肉') || category.contains('蛋') || category.contains('奶')) {
      return Icons.egg_alt_outlined;
    }
    if (category.contains('蔬') || category.contains('果')) {
      return Icons.eco_outlined;
    }
    if (category.contains('饮') || category.contains('零食') || category.contains('茶') || category.contains('咖啡')) {
      return Icons.local_cafe_outlined;
    }
    if (category.contains('调味') || category.contains('酱')) {
      return Icons.science_outlined;
    }
    if (category.contains('快餐') || category.contains('菜')) {
      return Icons.lunch_dining_outlined;
    }
    return Icons.restaurant_outlined;
  }

  static Color accentForCategory(
    String category, {
    required bool isSupplement,
    required AppPalette palette,
    required ColorScheme scheme,
  }) {
    if (isSupplement || category.contains('补给') || category.contains('补剂')) {
      return palette.fatColor;
    }
    if (category.contains('蔬') || category.contains('果')) {
      return const Color(0xFF4CAF50);
    }
    if (category.contains('肉') || category.contains('蛋') || category.contains('奶')) {
      return palette.proteinColor;
    }
    if (category.contains('主食') || category.contains('谷') || category.contains('薯')) {
      return palette.carbsColor;
    }
    return scheme.primary;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final accent = accentForCategory(
      category,
      isSupplement: isSupplement,
      palette: palette,
      scheme: scheme,
    );
    final icon = iconForCategory(category, isSupplement: isSupplement);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cachePx = (size * dpr).round().clamp(32, 512);

    Widget buildPlaceholder() {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: accent.withValues(alpha: isDark ? 0.16 : 0.10),
          shape: circular ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: circular ? null : BorderRadius.circular(borderRadius),
          border: Border.all(
            color: accent.withValues(alpha: isDark ? 0.24 : 0.16),
            width: 0.75,
          ),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Icon(
              icon,
              size: (size * 0.46).clamp(12.0, 28.0),
              color: accent.withValues(alpha: isDark ? 0.85 : 0.78),
            ),
            if (showEmptyCameraBadge)
              Positioned(
                right: 3,
                bottom: 3,
                child: Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.photo_camera_outlined,
                    size: 11,
                    color: scheme.onPrimary,
                  ),
                ),
              ),
          ],
        ),
      );
    }

    final path = absPhotoPath;
    if (path == null || path.isEmpty) {
      return buildPlaceholder();
    }

    final image = Image.file(
      File(path),
      key: ValueKey('$path#$photoRevision'),
      width: size,
      height: size,
      fit: BoxFit.cover,
      cacheWidth: cachePx,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => buildPlaceholder(),
    );

    if (circular) {
      return ClipOval(child: SizedBox(width: size, height: size, child: image));
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: SizedBox(width: size, height: size, child: image),
    );
  }
}

/// 食物实拍图通用选图与预览弹窗工具。
class FoodPhotoActions {
  const FoodPhotoActions._();

  static void evictImageCache() {
    PaintingBinding.instance.imageCache.clear();
  }

  /// 弹出底部操作表：拍照 / 从相册选择（已有图时附带移除选项）。
  static Future<FoodPhotoSheetAction?> showPickSheet(
    BuildContext context, {
    required String title,
    required bool hasPhoto,
  }) {
    HapticFeedback.lightImpact();
    return showModalBottomSheet<FoodPhotoSheetAction>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Text(
                hasPhoto ? '更换「$title」实拍图' : '给「$title」拍一张封面图',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(ctx).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
              ),
            ),
            Semantics(
              identifier: 'food-library-photo-camera',
              child: ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: const Text('拍照'),
                subtitle: const Text('拍下食物或包装外观，下次一眼认出'),
                onTap: () => Navigator.of(ctx).pop(FoodPhotoSheetAction.camera),
              ),
            ),
            Semantics(
              identifier: 'food-library-photo-gallery',
              child: ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('从相册选择'),
                onTap: () =>
                    Navigator.of(ctx).pop(FoodPhotoSheetAction.gallery),
              ),
            ),
            if (hasPhoto)
              Semantics(
                identifier: 'food-library-photo-remove',
                child: ListTile(
                  leading: Icon(
                    Icons.delete_outline_rounded,
                    color: Theme.of(ctx).colorScheme.error,
                  ),
                  title: Text(
                    '移除图片',
                    style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                  ),
                  onTap: () =>
                      Navigator.of(ctx).pop(FoodPhotoSheetAction.remove),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 调用系统相机或相册选图。
  static Future<XFile?> pickImage(ImageSource source) async {
    try {
      return await ImagePicker().pickImage(source: source);
    } catch (_) {
      return null;
    }
  }

  /// 轻量大图预览弹窗，底部附「更换图片 / 移除图片」操作。
  static Future<void> showPreviewDialog(
    BuildContext context, {
    required String title,
    required String absPhotoPath,
    required VoidCallback onReplace,
    required VoidCallback onRemove,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(ctx).pop(),
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(ctx).size.height * 0.56,
              ),
              child: InteractiveViewer(
                minScale: 1,
                maxScale: 3.5,
                child: Image.file(
                  File(absPhotoPath),
                  width: double.infinity,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => const SizedBox(
                    height: 180,
                    child: Center(child: Text('本地图片文件已不存在')),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      identifier: 'food-library-preview-remove',
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          onRemove();
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: scheme.error,
                        ),
                        icon: const Icon(Icons.delete_outline_rounded, size: 17),
                        label: const Text('移除图片'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Semantics(
                      identifier: 'food-library-preview-replace',
                      child: FilledButton.icon(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          onReplace();
                        },
                        icon: const Icon(Icons.photo_camera_outlined, size: 17),
                        label: const Text('更换图片'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
