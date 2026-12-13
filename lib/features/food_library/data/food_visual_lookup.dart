import 'package:flutter/foundation.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';
import 'package:opennutritracker/features/food_library/data/food_photo_store.dart';

/// 食物库视觉元数据（用于首页 `IntakeCard` 等场景零异步渲染对应封面图与彩色分类图标）。
@immutable
class FoodVisualMeta {
  final String foodId;
  final String category;
  final bool isSupplement;

  const FoodVisualMeta({
    required this.foodId,
    required this.category,
    required this.isSupplement,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FoodVisualMeta &&
          foodId == other.foodId &&
          category == other.category &&
          isSupplement == other.isSupplement;

  @override
  int get hashCode => Object.hash(foodId, category, isSupplement);

  @override
  String toString() =>
      'FoodVisualMeta(foodId: $foodId, category: $category, isSupplement: $isSupplement)';
}

/// 食物库视觉索引与封面图统一查询门面（供首页 `IntakeCard` 等直接同步消费，零 `FutureBuilder`）。
class FoodVisualLookup {
  const FoodVisualLookup._();

  /// 内置库或自建库加载/增删改完成后自增通知。
  static ValueListenable<int> get visualVersion =>
      CnFoodDataSource.instance.visualVersion;

  /// 封面图索引加载或变更后自增通知。
  static ValueListenable<int> get photoRevision =>
      FoodPhotoStore.instance.revision;

  /// 幂等、防并发重入预热：并行确保 `CnFoodDataSource` 视觉索引与 `FoodPhotoStore` 均已就绪。
  static Future<void> prewarmVisualIndex() =>
      CnFoodDataSource.instance.prewarmVisualIndex();

  /// 同步 O(1) 解析视觉元数据：优先按 `code`（`foodId`）精确匹配，未命中时兜底按规范名称匹配。
  static FoodVisualMeta? resolveVisualMetaSync({
    String? code,
    String? name,
  }) =>
      CnFoodDataSource.instance.resolveVisualMetaSync(code: code, name: name);

  /// 一次同步查询同时解析视觉元数据与实拍封面图绝对路径（历史记录/AI 识餐无 `code` 时也可通过命中的 `meta.foodId` 亮图）。
  static ({FoodVisualMeta? meta, String? absPhotoPath}) resolveForIntakeSync({
    String? code,
    String? name,
  }) {
    final meta = CnFoodDataSource.instance.resolveVisualMetaSync(
      code: code,
      name: name,
    );
    final trimmedCode = code?.trim();
    final absPhotoPath = (trimmedCode != null && trimmedCode.isNotEmpty
            ? FoodPhotoStore.instance.getAbsolutePathSync(trimmedCode)
            : null) ??
        (meta != null
            ? FoodPhotoStore.instance.getAbsolutePathSync(meta.foodId)
            : null);
    return (meta: meta, absPhotoPath: absPhotoPath);
  }
}
