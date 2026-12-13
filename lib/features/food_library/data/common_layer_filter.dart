import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';

/// 食物库「常用」首屏按「食物 / 补剂」严格隔离切片结果。
class CommonLayerSlice {
  /// 当前时段命中项（仅「仅看本餐」模式下有值）。
  final List<FoodLibraryItem> primaryMealItems;

  /// 当本餐命中不足 3 条时，同类型兜底补齐的最近/高频项（严禁食物与补剂跨界混杂）。
  final List<FoodLibraryItem> fallbackRecentItems;

  /// 当前类型过滤后的收藏速记（命中当前时段者排前）。
  final List<FoodLibraryItem> orderedFavorites;

  /// 去重后的其余同类型最近用过。
  final List<FoodLibraryItem> remainingRecentItems;

  /// 去重后的其余同类型高频常吃。
  final List<FoodLibraryItem> remainingFrequentItems;

  /// 当前时段/范围下匹配到的补剂数量，用于「补剂 N」胶囊角标。
  final int supplementCount;

  const CommonLayerSlice({
    required this.primaryMealItems,
    required this.fallbackRecentItems,
    required this.orderedFavorites,
    required this.remainingRecentItems,
    required this.remainingFrequentItems,
    required this.supplementCount,
  });

  bool get isEmpty =>
      primaryMealItems.isEmpty &&
      fallbackRecentItems.isEmpty &&
      orderedFavorites.isEmpty &&
      remainingRecentItems.isEmpty &&
      remainingFrequentItems.isEmpty;
}

/// 食物与补剂严格隔离过滤工具：
/// - 统一定义补剂判定：`item.isSupplement || item.category == '补给品'`
/// - 「常用」页中无论时段切换、全部时段、收藏速记或不足 3 条时的兜底补齐，均严格按同类型隔离。
class CommonLayerFilter {
  const CommonLayerFilter._();

  static bool isSupplementItem(FoodLibraryItem item) =>
      item.isSupplement || item.category == '补给品';

  static CommonLayerSlice resolve({
    required IntakeTypeEntity selectedMealType,
    required bool onlyCurrentMealSlot,
    required bool showSupplements,
    required List<FoodLibraryItem> mealItems,
    required List<FoodLibraryItem> recentItems,
    required List<FoodLibraryItem> frequentItems,
    required List<FoodLibraryItem> favoriteItems,
    required Map<String, Set<IntakeTypeEntity>> manualMealSlots,
    required Map<String, int> useCounts,
  }) {
    bool matchesKind(FoodLibraryItem item) =>
        showSupplements ? isSupplementItem(item) : !isSupplementItem(item);

    // 计算「补剂 N」胶囊计数：仅看本餐时统计本餐匹配补剂数，全部时段时统计全局常用去重补剂数
    final int supplementCount;
    if (onlyCurrentMealSlot) {
      final seenSup = <String>{};
      for (final item in mealItems) {
        if (isSupplementItem(item)) seenSup.add(item.id);
      }
      supplementCount = seenSup.length;
    } else {
      final seenSup = <String>{};
      for (final item in [...favoriteItems, ...recentItems, ...frequentItems]) {
        if (isSupplementItem(item)) seenSup.add(item.id);
      }
      supplementCount = seenSup.length;
    }

    final kindMealItems = mealItems.where(matchesKind).toList(growable: false);
    final kindRecent = recentItems.where(matchesKind).toList(growable: false);
    final kindFrequent =
        frequentItems.where(matchesKind).toList(growable: false);

    final mealIdSet = {for (final item in kindMealItems) item.id};
    final orderedFavorites = favoriteItems.where(matchesKind).toList()
      ..sort((a, b) {
        final aMatch = mealIdSet.contains(a.id) ||
            (manualMealSlots[a.id]?.contains(selectedMealType) ?? false);
        final bMatch = mealIdSet.contains(b.id) ||
            (manualMealSlots[b.id]?.contains(selectedMealType) ?? false);
        if (aMatch != bMatch) return bMatch ? 1 : -1;
        return (useCounts[b.id] ?? 0).compareTo(useCounts[a.id] ?? 0);
      });
    final favIdSet = {for (final f in orderedFavorites) f.id};

    if (!onlyCurrentMealSlot) {
      return CommonLayerSlice(
        primaryMealItems: const [],
        fallbackRecentItems: const [],
        orderedFavorites: orderedFavorites,
        remainingRecentItems: kindRecent
            .where((i) => !favIdSet.contains(i.id))
            .toList(growable: false),
        remainingFrequentItems: kindFrequent
            .where((i) => !favIdSet.contains(i.id))
            .toList(growable: false),
        supplementCount: supplementCount,
      );
    }

    final shownIds = <String>{...mealIdSet};
    final fallbackRecent = <FoodLibraryItem>[];
    if (kindMealItems.length < 3) {
      for (final item in [...kindRecent, ...kindFrequent]) {
        if (shownIds.add(item.id)) {
          fallbackRecent.add(item);
          if (kindMealItems.length + fallbackRecent.length >= 6) break;
        }
      }
    }

    final remainingRecent = kindRecent
        .where((i) => !shownIds.contains(i.id) && !favIdSet.contains(i.id))
        .toList(growable: false);
    final remainingFrequent = kindFrequent
        .where((i) => !shownIds.contains(i.id) && !favIdSet.contains(i.id))
        .toList(growable: false);

    return CommonLayerSlice(
      primaryMealItems: kindMealItems,
      fallbackRecentItems: fallbackRecent,
      orderedFavorites: orderedFavorites,
      remainingRecentItems: remainingRecent,
      remainingFrequentItems: remainingFrequent,
      supplementCount: supplementCount,
    );
  }
}
