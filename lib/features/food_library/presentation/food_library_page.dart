import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:opennutritracker/core/data/data_source/intake_data_source.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/hive_db_provider.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/meal_type_suggester.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/core/utils/reload_diary_and_trends.dart';
import 'package:opennutritracker/core/utils/wallpaper_provider.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';
import 'package:opennutritracker/features/food_library/data/common_layer_filter.dart';
import 'package:opennutritracker/features/food_library/data/food_addon_option.dart';
import 'package:opennutritracker/features/food_library/data/food_meal_slot_store.dart';
import 'package:opennutritracker/features/food_library/data/food_photo_store.dart';
import 'package:opennutritracker/features/food_library/data/last_portion_store.dart';
import 'package:opennutritracker/features/food_library/data/nutrition_label_ai_service.dart';
import 'package:opennutritracker/features/food_library/presentation/edit_custom_food_page.dart';
import 'package:opennutritracker/features/food_library/presentation/widgets/food_cover_avatar.dart';
import 'package:opennutritracker/features/food_library/util/zh_pinyin_initial.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/meal_detail/presentation/bloc/meal_detail_bloc.dart';
import 'package:opennutritracker/features/supplies/data/supplies_repository.dart';
import 'package:opennutritracker/features/supplies/domain/supply_item.dart';
import 'package:provider/provider.dart';

/// MD3 × iOS 风格「食物库」主页面：
/// - 第一层「常用」：顶部收藏横滑速记条 + 去重后的最近用过 & 高频常吃，支持列表右侧「+」按上次份量一键秒记
/// - 第二层「搜索」：零卡顿本地倒排索引，按「匹配度 + 个人使用频次」排序
/// - 第三层「分类与自建」：我的自建支持「全部/食物/补剂」筛选、持久化「默认/首字母 A-Z」排序及字母快捷跳转条
class FoodLibraryPage extends StatefulWidget {
  final DateTime? targetDay;
  final IntakeTypeEntity? initialMealType;

  const FoodLibraryPage({
    super.key,
    this.targetDay,
    this.initialMealType,
  });

  @override
  State<FoodLibraryPage> createState() => _FoodLibraryPageState();
}

enum _CustomSubFilter { all, food, supplement }

enum _LogSheetResult { logged, edit }

typedef _MealHistoryEntry = ({
  String? code,
  String name,
  DateTime at,
  IntakeTypeEntity mealType,
});

/// 进程级轻量内存快照：二次进入食物库时首帧直接同步呈现「常用」层内容，消除空白等待与闪跳。
class _FoodLibrarySnapshot {
  final String profileId;
  final bool customSortByInitial;
  final List<FoodLibraryItem> fallbackCommonItems;
  final List<FoodLibraryItem> recentItems;
  final List<FoodLibraryItem> frequentItems;
  final List<FoodLibraryItem> favoriteItems;
  final Map<IntakeTypeEntity, List<FoodLibraryItem>> mealSlotItems;
  final Map<String, int> useCounts;
  final Map<String, LastPortionRecord> lastPortions;
  final List<SupplyItem> supplies;
  final Set<String> favIds;
  final Map<String, List<FoodLibraryItem>> duplicateCustomGroups;
  final List<_MealHistoryEntry> historyCache;
  final Map<String, String> photoMap;
  final Map<String, Set<IntakeTypeEntity>> manualMealSlots;
  final String? docsDirPath;

  const _FoodLibrarySnapshot({
    required this.profileId,
    required this.customSortByInitial,
    required this.fallbackCommonItems,
    required this.recentItems,
    required this.frequentItems,
    required this.favoriteItems,
    required this.mealSlotItems,
    required this.useCounts,
    required this.lastPortions,
    required this.supplies,
    required this.favIds,
    required this.duplicateCustomGroups,
    required this.historyCache,
    required this.photoMap,
    required this.manualMealSlots,
    required this.docsDirPath,
  });

  _FoodLibrarySnapshot copyWith({
    bool? customSortByInitial,
    List<FoodLibraryItem>? fallbackCommonItems,
    List<FoodLibraryItem>? recentItems,
    List<FoodLibraryItem>? frequentItems,
    List<FoodLibraryItem>? favoriteItems,
    Map<IntakeTypeEntity, List<FoodLibraryItem>>? mealSlotItems,
    Map<String, int>? useCounts,
    Map<String, LastPortionRecord>? lastPortions,
    List<SupplyItem>? supplies,
    Set<String>? favIds,
    Map<String, List<FoodLibraryItem>>? duplicateCustomGroups,
    List<_MealHistoryEntry>? historyCache,
    Map<String, String>? photoMap,
    Map<String, Set<IntakeTypeEntity>>? manualMealSlots,
    String? docsDirPath,
  }) {
    return _FoodLibrarySnapshot(
      profileId: profileId,
      customSortByInitial: customSortByInitial ?? this.customSortByInitial,
      fallbackCommonItems: fallbackCommonItems ?? this.fallbackCommonItems,
      recentItems: recentItems ?? this.recentItems,
      frequentItems: frequentItems ?? this.frequentItems,
      favoriteItems: favoriteItems ?? this.favoriteItems,
      mealSlotItems: mealSlotItems ?? this.mealSlotItems,
      useCounts: useCounts ?? this.useCounts,
      lastPortions: lastPortions ?? this.lastPortions,
      supplies: supplies ?? this.supplies,
      favIds: favIds ?? this.favIds,
      duplicateCustomGroups:
          duplicateCustomGroups ?? this.duplicateCustomGroups,
      historyCache: historyCache ?? this.historyCache,
      photoMap: photoMap ?? this.photoMap,
      manualMealSlots: manualMealSlots ?? this.manualMealSlots,
      docsDirPath: docsDirPath ?? this.docsDirPath,
    );
  }
}

/// 与 [AppCard]、[SectionHeader] 及全局 `app_theme.dart` 保持一致的壁纸感知静态半透视觉令牌。
class _GlassTokens {
  final bool hasWallpaper;
  final bool isDark;
  final double fillAlpha;
  final Color glassFill;
  final Color glassBorder;
  final Color pillFill;
  final Color pillBorder;
  final Color mutedFill;

  const _GlassTokens({
    required this.hasWallpaper,
    required this.isDark,
    required this.fillAlpha,
    required this.glassFill,
    required this.glassBorder,
    required this.pillFill,
    required this.pillBorder,
    required this.mutedFill,
  });

  factory _GlassTokens.of(BuildContext context, AppPalette palette) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final wallpaper = context.watch<WallpaperProvider?>();
    final hasWallpaper = wallpaper != null && wallpaper.hasWallpaper;
    final wpConfig = wallpaper?.config;
    final frostFactor =
        hasWallpaper ? (wpConfig!.glassBlur / 24.0).clamp(0.0, 1.0) : 0.0;
    final fillAlpha = hasWallpaper
        ? (wpConfig!.cardOpacity + frostFactor * 0.04).clamp(0.25, 0.96)
        : 1.0;

    final glassFill = hasWallpaper
        ? (isDark ? const Color(0xFF1A2020) : Colors.white)
            .withValues(alpha: fillAlpha)
        : palette.surface;
    final glassBorder = isDark
        ? Colors.white.withValues(
            alpha: hasWallpaper ? (0.14 + frostFactor * 0.14) : 0.08,
          )
        : (hasWallpaper
            ? Colors.white.withValues(alpha: 0.55 + frostFactor * 0.30)
            : palette.border.withValues(alpha: 0.65));
    final pillFill = (isDark ? const Color(0xFF151B1B) : Colors.white)
        .withValues(alpha: isDark ? 0.72 : 0.80);
    final pillBorder = isDark
        ? Colors.white.withValues(alpha: 0.16)
        : Colors.white.withValues(alpha: 0.72);
    final mutedFill = hasWallpaper
        ? (isDark ? Colors.white : const Color(0xFF153432))
            .withValues(alpha: isDark ? 0.08 : 0.06)
        : palette.surfaceMuted;

    return _GlassTokens(
      hasWallpaper: hasWallpaper,
      isDark: isDark,
      fillAlpha: fillAlpha,
      glassFill: glassFill,
      glassBorder: glassBorder,
      pillFill: pillFill,
      pillBorder: pillBorder,
      mutedFill: mutedFill,
    );
  }
}

class _FoodLibraryPageState extends State<FoodLibraryPage> {
  static _FoodLibrarySnapshot? _memoryCache;

  static const _filters = [
    ('common', '常用'),
    ('custom', '我的自建'),
    ('supplement', '补给品'),
    ('staple', '主食谷薯'),
    ('protein', '肉蛋奶'),
    ('veggie', '蔬菜水果'),
    ('drink', '饮品零食'),
    ('curated', '常见中餐'),
    ('all', '全部'),
  ];

  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();

  late IntakeTypeEntity _selectedMealType;
  bool _onlyCurrentMealSlot = true;
  bool _commonShowSupplements = false;
  String _filterKey = 'common';
  bool _customSortByInitial = false;
  _CustomSubFilter _customSubFilter = _CustomSubFilter.all;

  List<FoodLibraryItem> _items = const [];
  List<FoodLibraryItem> _recentItems = const [];
  List<FoodLibraryItem> _frequentItems = const [];
  List<FoodLibraryItem> _favoriteItems = const [];
  Map<IntakeTypeEntity, List<FoodLibraryItem>> _mealSlotItems = const {};
  Map<String, int> _useCounts = const {};
  Map<String, LastPortionRecord> _lastPortions = const {};
  List<SupplyItem> _supplies = const [];
  Set<String> _favIds = const {};
  Map<String, List<FoodLibraryItem>> _duplicateCustomGroups = const {};
  Map<String, String> _photoMap = const {};
  Map<String, Set<IntakeTypeEntity>> _manualMealSlots = const {};
  String? _docsDirPath;
  int _photoRevision = 0;
  bool _deletingCustom = false;
  final Set<String> _justLoggedIds = <String>{};
  final Map<String, GlobalKey> _letterKeys = <String, GlobalKey>{};

  List<_MealHistoryEntry>? _historyCache;
  bool _loading = true;
  int _reloadSeq = 0;

  DateTime get _day => widget.targetDay ?? DateTime.now();

  String? _absPhotoPathOf(String foodId) =>
      FoodPhotoStore.resolveAbsolutePath(_docsDirPath, _photoMap[foodId]);

  static String _activeProfileId() {
    if (locator.isRegistered<HiveDBProvider>()) {
      return locator<HiveDBProvider>().activeProfileId;
    }
    return '';
  }

  @override
  void initState() {
    super.initState();
    _selectedMealType = widget.initialMealType ??
        MealTypeSuggester.suggestFromTime(DateTime.now());
    final cached = _memoryCache;
    if (cached != null && cached.profileId == _activeProfileId()) {
      _customSortByInitial = cached.customSortByInitial;
      _items = cached.fallbackCommonItems;
      _recentItems = cached.recentItems;
      _frequentItems = cached.frequentItems;
      _favoriteItems = cached.favoriteItems;
      _mealSlotItems = cached.mealSlotItems;
      _useCounts = cached.useCounts;
      _lastPortions = cached.lastPortions;
      _supplies = cached.supplies;
      _favIds = cached.favIds;
      _duplicateCustomGroups = cached.duplicateCustomGroups;
      _historyCache = cached.historyCache;
      _photoMap = cached.photoMap;
      _manualMealSlots = cached.manualMealSlots;
      _docsDirPath = cached.docsDirPath;
      _loading = false;
    }
    SuppliesRepository.revision.addListener(_onSuppliesChanged);
    _initLoad();
  }

  @override
  void dispose() {
    SuppliesRepository.revision.removeListener(_onSuppliesChanged);
    _searchFocus.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onSuppliesChanged() {
    if (!mounted) return;
    SuppliesRepository().loadAll().then((list) {
      if (!mounted) return;
      final cached = _memoryCache;
      if (cached != null && cached.profileId == _activeProfileId()) {
        _memoryCache = cached.copyWith(supplies: list);
      }
      setState(() => _supplies = list);
    });
  }

  static String _mealLabel(IntakeTypeEntity t) => switch (t) {
        IntakeTypeEntity.breakfast => '早餐',
        IntakeTypeEntity.lunch => '午餐',
        IntakeTypeEntity.dinner => '晚餐',
        IntakeTypeEntity.snack => '加餐',
      };

  static String _fmtGrams(double v) {
    if ((v - v.roundToDouble()).abs() < 0.005) return v.round().toString();
    return v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  }

  Future<void> _initLoad() async {
    final sortFuture = CnFoodDataSource.instance.getCustomSortByInitial();
    await _reload(refreshHistory: true, pendingSortFuture: sortFuture);
  }

  Future<List<_MealHistoryEntry>> _loadRecentHistory({
    bool force = false,
  }) async {
    if (!force && _historyCache != null) return _historyCache!;
    try {
      final all = await locator<IntakeDataSource>().getAllIntakes();
      final cutoff = DateTime.now().subtract(const Duration(days: 30));
      _historyCache = [
        for (final i in all)
          if (i.dateTime.isAfter(cutoff))
            (
              code: i.meal.code,
              name: (i.meal.name ?? '').trim(),
              at: i.dateTime,
              mealType: IntakeTypeEntity.fromIntakeTypeDBO(i.type),
            ),
      ];
      return _historyCache!;
    } catch (_) {
      return const [];
    }
  }

  void _saveMemoryCache({
    required Set<String> favs,
    required Map<String, List<FoodLibraryItem>> duplicateGroups,
    List<FoodLibraryItem>? fallbackCommonItems,
  }) {
    final profileId = _activeProfileId();
    final existing = _memoryCache;
    final fallback = fallbackCommonItems ??
        (existing != null && existing.profileId == profileId
            ? existing.fallbackCommonItems
            : const <FoodLibraryItem>[]);
    _memoryCache = _FoodLibrarySnapshot(
      profileId: profileId,
      customSortByInitial: _customSortByInitial,
      fallbackCommonItems: fallback,
      recentItems: _recentItems,
      frequentItems: _frequentItems,
      favoriteItems: _favoriteItems,
      mealSlotItems: _mealSlotItems,
      useCounts: _useCounts,
      lastPortions: _lastPortions,
      supplies: _supplies,
      favIds: favs,
      duplicateCustomGroups: duplicateGroups,
      historyCache: _historyCache ?? const [],
      photoMap: _photoMap,
      manualMealSlots: _manualMealSlots,
      docsDirPath: _docsDirPath,
    );
  }

  /// 刷新列表：输入搜索词时 [refreshHistory] 为 false，直接走内存倒排索引避免卡顿。
  Future<void> _reload({
    bool refreshHistory = false,
    Future<bool>? pendingSortFuture,
  }) async {
    final seq = ++_reloadSeq;
    final favsFuture = CnFoodDataSource.instance.getFavoriteIds();
    final dupFuture = CnFoodDataSource.instance.findDuplicateCustomNameGroups();
    final photoFuture = FoodPhotoStore.instance.loadAll();
    final docsDirFuture = _docsDirPath != null
        ? Future<String>.value(_docsDirPath!)
        : FoodPhotoStore.instance.getDocsDirPath();
    final mealSlotFuture = FoodMealSlotStore.instance.loadAll();

    if (refreshHistory || _historyCache == null) {
      final results = await Future.wait([
        _loadRecentHistory(force: refreshHistory),
        LastPortionStore.loadAll(),
        SuppliesRepository().loadAll(),
        photoFuture,
        docsDirFuture,
        mealSlotFuture,
      ]);
      if (!mounted) return;
      final history = results[0] as List<_MealHistoryEntry>;
      _lastPortions = results[1] as Map<String, LastPortionRecord>;
      _supplies = results[2] as List<SupplyItem>;
      _photoMap = results[3] as Map<String, String>;
      _docsDirPath = results[4] as String;
      _manualMealSlots = results[5] as Map<String, Set<IntakeTypeEntity>>;
      final common = await CnFoodDataSource.instance.buildCommonLayer(
        const [],
        mealHistory: history,
        manualMealSlots: _manualMealSlots,
        recentLimit: 24,
        frequentLimit: 24,
        mealSlotLimit: 24,
      );
      if (!mounted) return;
      _recentItems = common.recent;
      _frequentItems = common.frequent;
      _favoriteItems = common.favorites;
      _mealSlotItems = common.byMealType;
      _useCounts = common.useCounts;
    } else {
      final meta = await Future.wait([
        photoFuture,
        docsDirFuture,
        mealSlotFuture,
      ]);
      if (!mounted) return;
      _photoMap = meta[0] as Map<String, String>;
      _docsDirPath = meta[1] as String;
      _manualMealSlots = meta[2] as Map<String, Set<IntakeTypeEntity>>;
    }

    final favs = await favsFuture;
    final duplicateGroups = await dupFuture;
    final savedSort = pendingSortFuture != null ? await pendingSortFuture : null;
    if (!mounted) return;
    if (savedSort != null) {
      _customSortByInitial = savedSort;
    }
    if (seq != _reloadSeq) return;

    final trimmedQuery = _searchCtrl.text.trim();
    final currentFilter = _filterKey;

    if (trimmedQuery.isEmpty && currentFilter == 'common') {
      final hasCommon = _recentItems.isNotEmpty ||
          _frequentItems.isNotEmpty ||
          _favoriteItems.isNotEmpty ||
          _mealSlotItems.values.any((list) => list.isNotEmpty);
      final fallbackList = hasCommon
          ? const <FoodLibraryItem>[]
          : await CnFoodDataSource.instance.browse(
              filterKey: 'curated',
              limit: 40,
            );
      if (!mounted || seq != _reloadSeq) return;
      _saveMemoryCache(
        favs: favs,
        duplicateGroups: duplicateGroups,
        fallbackCommonItems: fallbackList,
      );
      setState(() {
        _favIds = favs;
        _duplicateCustomGroups = duplicateGroups;
        _items = fallbackList;
        _loading = false;
      });
      return;
    }

    final effectiveFilter = (trimmedQuery.isNotEmpty &&
            (currentFilter == 'common' || currentFilter == 'custom'))
        ? 'all'
        : currentFilter;
    final list = await CnFoodDataSource.instance.browse(
      query: trimmedQuery,
      filterKey: effectiveFilter,
      limit: effectiveFilter == 'custom' ? 500 : 100,
    );
    if (!mounted || seq != _reloadSeq) return;
    _saveMemoryCache(
      favs: favs,
      duplicateGroups: duplicateGroups,
    );
    setState(() {
      _favIds = favs;
      _duplicateCustomGroups = duplicateGroups;
      _items = list;
      _loading = false;
    });
  }

  bool _isDuplicateCustom(FoodLibraryItem item) =>
      item.isUserCustom &&
      _duplicateCustomGroups
          .containsKey(CnFoodDataSource.normalizeFoodName(item.name));

  /// 计算该食物一键秒记时采用的默认重量/体积与上次口味（优先上次记录，其次主份量，最后 100g/ml）。
  /// 若存在同名自建条目，仅按唯一 ID 读取份量记忆，避免同名兄弟之间互相串台。
  ({
    double grams,
    String label,
    bool isLastPortion,
    FoodAddonOption? addon,
    double addonMultiplier,
  }) _quickPortionOf(FoodLibraryItem item) {
    final rec = _lastPortions[LastPortionStore.keyForLibraryItem(item)] ??
        (_isDuplicateCustom(item)
            ? null
            : _lastPortions[LastPortionStore.nameKeyForLibraryItem(item)]);
    final resolvedAddon = rec?.resolveAddon(item.addons);
    final resolvedMult = rec?.effectiveAddonMultiplier ?? 1.0;
    if (rec != null && rec.unit == item.baseUnit && rec.amount > 0) {
      return (
        grams: rec.amount,
        label: '${_fmtGrams(rec.amount)}${item.baseUnit}',
        isLastPortion: true,
        addon: resolvedAddon,
        addonMultiplier: resolvedMult,
      );
    }
    final primary = item.primaryServing;
    if (primary != null && primary.grams > 0) {
      return (
        grams: primary.grams,
        label: primary.label,
        isLastPortion: false,
        addon: resolvedAddon,
        addonMultiplier: resolvedMult,
      );
    }
    return (
      grams: 100.0,
      label: '100${item.baseUnit}',
      isLastPortion: false,
      addon: resolvedAddon,
      addonMultiplier: resolvedMult,
    );
  }

  Future<void> _quickLogItem(FoodLibraryItem item) async {
    if (_justLoggedIds.contains(item.id)) return;
    HapticFeedback.mediumImpact();
    final portion = _quickPortionOf(item);
    final composed = composeMealWithAddon(
      item: item,
      baseGrams: portion.grams,
      addon: portion.addon,
      addonMultiplier: portion.addonMultiplier,
    );
    final amountStr = _fmtGrams(composed.amount);

    setState(() => _justLoggedIds.add(item.id));
    try {
      final bloc = locator<MealDetailBloc>();
      await bloc.addIntake(
        context,
        item.baseUnit,
        amountStr,
        _selectedMealType,
        composed.meal,
        _day,
      );
      await LastPortionStore.save(
        key: LastPortionStore.keyForLibraryItem(item),
        amount: portion.grams,
        unit: item.baseUnit,
        fallbackNameKey: _isDuplicateCustom(item)
            ? null
            : LastPortionStore.nameKeyForLibraryItem(item),
        addonId: portion.addon?.id,
        addonMultiplier: portion.addonMultiplier,
        setAddon: true,
      );
      locator<HomeBloc>().add(const LoadItemsEvent());
      reloadDiaryAndTrends();
      if (!mounted) return;
      final totalKcal =
          ((composed.meal.nutriments.energyKcal100 ?? item.kcal100) *
                  composed.amount /
                  100.0)
              .round();
      final loggedName = composed.meal.name ?? item.name;
      final supplyNote = bloc.lastSupplyDeductions.isNotEmpty
          ? ' · 日用-${bloc.lastSupplyDeductions.map((r) => '${SupplyItem.formatQty(r.delta)}${r.unit}').join('/')}'
          : '';
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(milliseconds: 2200),
          content: Text(
            portion.addon != null
                ? '已记入${_mealLabel(_selectedMealType)}：$loggedName（$totalKcal千卡）$supplyNote'
                : '已记入${_mealLabel(_selectedMealType)}：$loggedName $amountStr${item.baseUnit}（$totalKcal千卡）$supplyNote',
          ),
        ),
      );
      unawaited(_reload(refreshHistory: true));
    } finally {
      Future<void>.delayed(const Duration(milliseconds: 900), () {
        if (mounted) {
          setState(() => _justLoggedIds.remove(item.id));
        }
      });
    }
  }

  Future<void> _openAddOrEditFood({
    FoodLibraryItem? editing,
    String? scanBanner,
  }) async {
    HapticFeedback.lightImpact();
    final saved = await Navigator.of(context).push<FoodLibraryItem>(
      MaterialPageRoute<FoodLibraryItem>(
        builder: (_) => EditCustomFoodPage(
          editing: editing,
          defaultSupplement: _filterKey == 'supplement' ||
              (_filterKey == 'custom' &&
                  _customSubFilter == _CustomSubFilter.supplement),
          scanBanner: scanBanner,
        ),
      ),
    );
    if (saved != null) {
      _photoRevision++;
      await _reload(refreshHistory: true);
    }
  }

  Future<void> _scanNutritionLabelWithAi() async {
    HapticFeedback.lightImpact();
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('拍摄包装营养成分表'),
              subtitle: const Text('AI 自动识别热量、三大营养素与微量元素'),
              onTap: () => Navigator.of(ctx).pop(ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('从相册选择营养成分表'),
              onTap: () => Navigator.of(ctx).pop(ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;

    final picked = await ImagePicker().pickImage(source: source);
    if (picked == null || !mounted) return;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        content: Row(
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            SizedBox(width: 16),
            Expanded(child: Text('AI 正在识别营养成分表...')),
          ],
        ),
      ),
    );

    try {
      final item = await NutritionLabelAiService.analyzePhoto(File(picked.path));
      if (!mounted) return;
      Navigator.of(context).pop();
      await _openAddOrEditFood(
        editing: item,
        scanBanner: 'AI 已识别营养成分表，核对微调后点「保存」即可入库',
      );
    } catch (e) {
      if (!mounted) return;
      Navigator.of(context).pop();
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('AI 识表未完成'),
          content: Text(e.toString()),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
    }
  }

  Future<void> _openLogFoodSheet(FoodLibraryItem item) async {
    _searchFocus.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
    HapticFeedback.lightImpact();
    var metaChanged = false;
    final result = await showModalBottomSheet<_LogSheetResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => _LogLibraryFoodSheet(
        item: item,
        day: _day,
        initialMealType: _selectedMealType,
        avoidNameFallback: _isDuplicateCustom(item),
        docsDirPath: _docsDirPath,
        initialPhotoRelPath: _photoMap[item.id],
        initialMealSlots: _manualMealSlots[item.id] ?? const {},
        initialIsFavorite: _favIds.contains(item.id),
        photoRevision: _photoRevision,
        onMetaChanged: () {
          metaChanged = true;
        },
      ),
    );
    if (!mounted) return;
    if (result == _LogSheetResult.edit) {
      await _openAddOrEditFood(editing: item);
      return;
    }
    if (result == _LogSheetResult.logged || metaChanged) {
      if (metaChanged) {
        _photoRevision++;
      }
      await _reload(refreshHistory: true);
    }
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _searchFocus.unfocus();
        FocusManager.instance.primaryFocus?.unfocus();
      }
    });
  }

  Future<void> _pickAndSavePhotoForItem(FoodLibraryItem item) async {
    final hasPhoto = _photoMap.containsKey(item.id);
    final action = await FoodPhotoActions.showPickSheet(
      context,
      title: item.name,
      hasPhoto: hasPhoto,
    );
    if (action == null || !mounted) return;
    if (action == FoodPhotoSheetAction.remove) {
      await _removePhotoForItem(item);
      return;
    }
    final source = action == FoodPhotoSheetAction.camera
        ? ImageSource.camera
        : ImageSource.gallery;
    final picked = await FoodPhotoActions.pickImage(source);
    if (picked == null || !mounted) return;

    final savedRel = await FoodPhotoStore.instance.saveFromFile(
      foodId: item.id,
      sourcePath: picked.path,
      deleteSource: true,
    );
    if (!mounted) return;
    if (savedRel == null) return;

    FoodPhotoActions.evictImageCache();
    final updatedMap = await FoodPhotoStore.instance.loadAll();
    final docsDir = _docsDirPath ?? await FoodPhotoStore.instance.getDocsDirPath();
    if (!mounted) return;
    setState(() {
      _docsDirPath = docsDir;
      _photoMap = updatedMap;
      _photoRevision++;
    });
    _saveMemoryCache(
      favs: _favIds,
      duplicateGroups: _duplicateCustomGroups,
    );
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(milliseconds: 1800),
        content: Text('已保存「${item.name}」实拍图'),
      ),
    );
  }

  Future<void> _removePhotoForItem(FoodLibraryItem item) async {
    await FoodPhotoStore.instance.remove(item.id);
    FoodPhotoActions.evictImageCache();
    final updatedMap = await FoodPhotoStore.instance.loadAll();
    if (!mounted) return;
    setState(() {
      _photoMap = updatedMap;
      _photoRevision++;
    });
    _saveMemoryCache(
      favs: _favIds,
      duplicateGroups: _duplicateCustomGroups,
    );
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(milliseconds: 1600),
        content: Text('已移除「${item.name}」实拍图'),
      ),
    );
  }

  Future<void> _handleCoverTap(FoodLibraryItem item) async {
    final absPath = _absPhotoPathOf(item.id);
    if (absPath != null && await File(absPath).exists()) {
      if (!mounted) return;
      await FoodPhotoActions.showPreviewDialog(
        context,
        title: item.name,
        absPhotoPath: absPath,
        onReplace: () => unawaited(_pickAndSavePhotoForItem(item)),
        onRemove: () => unawaited(_removePhotoForItem(item)),
      );
      return;
    }
    if (!mounted) return;
    await _pickAndSavePhotoForItem(item);
  }

  Future<void> _openItemLongPressSheet(FoodLibraryItem item) async {
    HapticFeedback.mediumImpact();
    final hasPhoto = _photoMap.containsKey(item.id);
    final isFav = _favIds.contains(item.id);
    var slots = Set<IntakeTypeEntity>.from(
      _manualMealSlots[item.id] ?? const {},
    );
    var slotsChanged = false;
    final action = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final isDark = Theme.of(ctx).brightness == Brightness.dark;
          final palette = isDark ? AppPalette.dark : AppPalette.light;
          final scheme = Theme.of(ctx).colorScheme;
          final text = Theme.of(ctx).textTheme;
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: Text(
                    item.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: text.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '常吃时段（打标后在对应餐次置顶）',
                        style: text.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: IntakeTypeEntity.values.map((slot) {
                          final selected = slots.contains(slot);
                          return FilterChip(
                            label: Text(_mealLabel(slot)),
                            selected: selected,
                            onSelected: (v) async {
                              HapticFeedback.selectionClick();
                              setSheetState(() {
                                if (v) {
                                  slots.add(slot);
                                } else {
                                  slots.remove(slot);
                                }
                              });
                              slotsChanged = true;
                              await FoodMealSlotStore.instance.setSlots(
                                item.id,
                                slots,
                              );
                            },
                            selectedColor:
                                scheme.primary.withValues(alpha: 0.22),
                          );
                        }).toList(),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 8),
                Semantics(
                  identifier: 'food-library-action-favorite',
                  child: ListTile(
                    leading: Icon(
                      isFav ? Icons.star_rounded : Icons.star_outline_rounded,
                      color: isFav ? palette.fatColor : null,
                    ),
                    title: Text(isFav ? '取消收藏' : '加入收藏'),
                    onTap: () => Navigator.of(ctx).pop('favorite'),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.photo_camera_outlined),
                  title: Text(hasPhoto ? '更换实拍图' : '添加实拍图（拍照 / 相册）'),
                  onTap: () => Navigator.of(ctx).pop('photo'),
                ),
                if (hasPhoto)
                  ListTile(
                    leading: Icon(
                      Icons.hide_image_outlined,
                      color: scheme.error,
                    ),
                    title: Text(
                      '移除实拍图',
                      style: TextStyle(color: scheme.error),
                    ),
                    onTap: () => Navigator.of(ctx).pop('remove_photo'),
                  ),
                if (item.isUserCustom) ...[
                  ListTile(
                    leading: const Icon(Icons.edit_outlined),
                    title: const Text('编辑自建食物'),
                    onTap: () => Navigator.of(ctx).pop('edit'),
                  ),
                  ListTile(
                    leading: Icon(
                      Icons.delete_outline_rounded,
                      color: scheme.error,
                    ),
                    title: Text(
                      '删除自建食物',
                      style: TextStyle(color: scheme.error),
                    ),
                    onTap: () => Navigator.of(ctx).pop('delete'),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
    if (!mounted) return;
    if (slotsChanged) {
      await _reload(refreshHistory: true);
    }
    if (!mounted) return;
    switch (action) {
      case 'favorite':
        await _toggleFav(item);
      case 'photo':
        await _pickAndSavePhotoForItem(item);
      case 'remove_photo':
        await _removePhotoForItem(item);
      case 'edit':
        await _openAddOrEditFood(editing: item);
      case 'delete':
        await _confirmDeleteCustom(item);
    }
  }

  Future<void> _toggleFav(FoodLibraryItem item) async {
    HapticFeedback.selectionClick();
    await CnFoodDataSource.instance.toggleFavorite(item.id);
    await _reload(refreshHistory: true);
  }

  String _itemFingerprint(FoodLibraryItem item) {
    final parts = <String>[];
    final b = item.brand?.trim();
    if (b != null && b.isNotEmpty) parts.add(b);
    final primary = item.primaryServing;
    if (primary != null && primary.grams > 0) {
      final kcal = (item.kcal100 * primary.grams / 100.0).round();
      parts.add('$kcal千卡/${primary.label}(${_fmtGrams(primary.grams)}${item.baseUnit})');
    } else {
      parts.add('${item.kcal100.round()}千卡/100${item.baseUnit}');
    }
    if (item.micronutrients.isNotEmpty) {
      parts.add(
        item.micronutrients.entries
            .take(2)
            .map((e) => '${e.key} ${e.value}')
            .join(' · '),
      );
    } else {
      parts.add(
        '每100${item.baseUnit} 蛋${_fmtMacro(item.protein100)} 碳${_fmtMacro(item.carbs100)} 脂${_fmtMacro(item.fat100)}',
      );
    }
    return parts.join(' · ');
  }

  Future<void> _confirmDeleteCustom(FoodLibraryItem item) async {
    if (_deletingCustom) return;
    _deletingCustom = true;
    try {
      final normName = CnFoodDataSource.normalizeFoodName(item.name);
      final dupGroup = _duplicateCustomGroups[normName];
      final siblingCount = (dupGroup != null && dupGroup.length > 1)
          ? dupGroup.length - 1
          : 0;
      final fingerprint = _itemFingerprint(item);
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('删除自建食物'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('确定从食物库中删除「${item.name}」吗？'),
              const SizedBox(height: 6),
              Text(
                fingerprint,
                style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                      color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                    ),
              ),
              if (siblingCount > 0) ...[
                const SizedBox(height: 8),
                Text(
                  '当前共有 ${siblingCount + 1} 条同名条目，本次仅按唯一 ID 删除这一条，其余 $siblingCount 条不受影响。',
                  style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                        color: Theme.of(ctx).colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('仅删此条'),
            ),
          ],
        ),
      );
      if (ok == true) {
        await CnFoodDataSource.instance.deleteCustomFood(item.id);
        await LastPortionStore.deleteByCode(item.id);
        await _reload(refreshHistory: true);
      }
    } finally {
      _deletingCustom = false;
    }
  }

  Future<void> _openDuplicateCleanupSheet() async {
    HapticFeedback.lightImpact();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => _DuplicateCustomFoodsSheet(
        useCounts: _useCounts,
        supplies: _supplies,
        onChanged: () => _reload(refreshHistory: true),
      ),
    );
    if (mounted) {
      _photoRevision++;
      await _reload(refreshHistory: true);
    }
  }

  Widget _buildDuplicateBanner(
    AppPalette palette,
    ColorScheme scheme,
    TextTheme text,
    _GlassTokens glass,
  ) {
    final groupCount = _duplicateCustomGroups.length;
    final extraCount = _duplicateCustomGroups.values
        .fold<int>(0, (sum, list) => sum + list.length - 1);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(13),
          onTap: _openDuplicateCleanupSheet,
          child: Ink(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: glass.glassFill,
              borderRadius: BorderRadius.circular(13),
              border: Border.all(
                color: palette.fatColor.withValues(alpha: 0.45),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.content_copy_rounded,
                  size: 16,
                  color: palette.fatColor,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '发现 $groupCount 组同名自建（多出 $extraCount 条），点此改名区分或合并去重',
                    style: text.labelMedium?.copyWith(
                      color: palette.textStrong,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '整理',
                  style: text.labelMedium?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: scheme.primary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSectionTitle(
    String title,
    String? subtitle,
    AppPalette palette,
    ColorScheme scheme,
    TextTheme text,
    _GlassTokens glass, {
    Key? sectionKey,
    Widget? trailing,
  }) {
    if (!glass.hasWallpaper) {
      return Padding(
        key: sectionKey,
        padding: const EdgeInsets.fromLTRB(2, 10, 0, 6),
        child: Row(
          children: [
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.labelMedium?.copyWith(
                  color: palette.textStrong,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            if (subtitle != null) ...[
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.labelSmall?.copyWith(
                    color: palette.textMuted,
                    fontSize: 10.5,
                  ),
                ),
              ),
            ] else if (trailing != null)
              const Spacer(),
            if (trailing != null) ...[
              const SizedBox(width: 8),
              trailing,
            ],
          ],
        ),
      );
    }

    return Padding(
      key: sectionKey,
      padding: const EdgeInsets.fromLTRB(0, 10, 0, 6),
      child: Row(
        children: [
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
              decoration: BoxDecoration(
                color: glass.pillFill,
                borderRadius: BorderRadius.circular(99),
                border: Border.all(color: glass.pillBorder, width: 0.85),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 5,
                    height: 5,
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.labelMedium?.copyWith(
                      color: palette.textStrong,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.labelSmall?.copyWith(
                          color: palette.textMuted,
                          fontSize: 10.5,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing,
          ],
        ],
      ),
    );
  }

  static String _fmtMacro(double v) {
    if (v < 0.05) return '0';
    if (v >= 10 || (v - v.roundToDouble()).abs() < 0.05) {
      return v.round().toString();
    }
    return v.toStringAsFixed(1);
  }

  /// 极简防省略三件套卡片：
  /// 左侧 44×44 封面图/占位块 + 中间两行（完整食物名独占整行 + 热量份量与核心营养）+ 右侧单个「+」秒记按钮。
  /// 收藏、编辑与删除统一收进长按菜单和点击卡片打开的底部记餐面板。
  Widget _buildFoodCard(
    FoodLibraryItem item,
    AppPalette palette,
    ColorScheme scheme,
    TextTheme text,
  ) {
    final justLogged = _justLoggedIds.contains(item.id);
    final portion = _quickPortionOf(item);
    final ratio = portion.grams / 100.0;
    final addon = portion.addon;
    final addonMult = portion.addonMultiplier;
    final quickKcal = (item.kcal100 * ratio +
            (addon != null ? addon.kcal * addonMult : 0.0))
        .round();
    final isSup = CommonLayerFilter.isSupplementItem(item);

    final scaledMicros = item.scaledMicronutrients(portion.grams);
    final baseDetail = scaledMicros.isNotEmpty
        ? scaledMicros.entries
            .take(2)
            .map((e) => '${e.key} ${e.value}')
            .join(' · ')
        : '蛋${_fmtMacro(item.protein100 * ratio + (addon != null ? addon.protein * addonMult : 0.0))} '
            '碳${_fmtMacro(item.carbs100 * ratio + (addon != null ? addon.carbs * addonMult : 0.0))} '
            '脂${_fmtMacro(item.fat100 * ratio + (addon != null ? addon.fat * addonMult : 0.0))}';
    final timingHint =
        (isSup && (item.timingTag?.trim().isNotEmpty ?? false))
            ? '${item.timingTag!.trim()} · '
            : '';
    final addonSuffix = item.addons.isNotEmpty
        ? (addon != null
            ? ' · ${addon.name}'
            : ' · ${item.addons.length}种口味')
        : '';
    final detailText = '$timingHint$baseDetail$addonSuffix';
    final absPhotoPath = _absPhotoPathOf(item.id);

    return Padding(
      key: ValueKey(item.id),
      padding: const EdgeInsets.only(bottom: 6),
      child: AppCard(
        borderRadius: 15,
        padding: EdgeInsets.zero,
        child: InkWell(
          borderRadius: BorderRadius.circular(15),
          onTap: () => _openLogFoodSheet(item),
          onLongPress: () => _openItemLongPressSheet(item),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
            child: Row(
              children: [
                // 左侧 44×44 实拍封面 / 分类占位块（无图点此直接拍照/相册补图，有图点此看大图）
                Semantics(
                  identifier: 'food-library-item-photo',
                  button: true,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => _handleCoverTap(item),
                    child: FoodCoverAvatar.forItem(
                      item,
                      absPhotoPath: absPhotoPath,
                      size: 44,
                      borderRadius: 10,
                      photoRevision: _photoRevision,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 第一行：完整食物名称独占整行，绝不被徽章/按钮挤占省略
                      Text(
                        item.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodyMedium?.copyWith(
                          color: palette.textStrong,
                          fontWeight: FontWeight.w700,
                          height: 1.25,
                        ),
                      ),
                      const SizedBox(height: 3),
                      // 第二行：一行简洁热量/份量 + 核心营养摘要
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: '$quickKcal千卡/${portion.label}',
                              style: text.labelSmall?.copyWith(
                                color: scheme.primary,
                                fontWeight: FontWeight.w700,
                                fontSize: 11,
                              ),
                            ),
                            TextSpan(
                              text: ' · $detailText',
                              style: text.bodySmall?.copyWith(
                                color: palette.textMuted,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                // 右侧仅保留单个一键秒记「+」按钮
                Tooltip(
                  message: '一键记入${_mealLabel(_selectedMealType)}（${portion.label}）',
                  child: Material(
                    color: justLogged
                        ? Colors.green.withValues(alpha: 0.18)
                        : scheme.primary.withValues(alpha: 0.14),
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => _quickLogItem(item),
                      child: SizedBox(
                        width: 32,
                        height: 32,
                        child: Icon(
                          justLogged ? Icons.check_rounded : Icons.add_rounded,
                          size: 19,
                          color: justLogged ? Colors.green.shade600 : scheme.primary,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 「常用」首屏左侧轻量分段胶囊：「食物」 | 「补剂 N」
  Widget _buildCommonKindSegmentedPill(
    int supplementCount,
    AppPalette palette,
    ColorScheme scheme,
    TextTheme text,
    _GlassTokens glass,
  ) {
    final supLabel = supplementCount > 0 ? '补剂 $supplementCount' : '补剂';

    Widget segment({
      required String id,
      required String label,
      required bool selected,
      required VoidCallback onTap,
    }) {
      return Semantics(
        identifier: id,
        button: true,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(99),
            onTap: onTap,
            child: Ink(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
              decoration: BoxDecoration(
                color: selected ? scheme.primary : Colors.transparent,
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.labelSmall?.copyWith(
                  color: selected ? scheme.onPrimary : palette.textStrong,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  fontSize: 11.5,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        color: glass.pillFill,
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: glass.pillBorder, width: 0.85),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          segment(
            id: 'food-library-common-tab-food',
            label: '食物',
            selected: !_commonShowSupplements,
            onTap: () {
              if (!_commonShowSupplements) return;
              HapticFeedback.selectionClick();
              setState(() => _commonShowSupplements = false);
            },
          ),
          segment(
            id: 'food-library-common-tab-supplement',
            label: supLabel,
            selected: _commonShowSupplements,
            onTap: () {
              if (_commonShowSupplements) return;
              HapticFeedback.selectionClick();
              setState(() => _commonShowSupplements = true);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildMealScopeTogglePill(
    AppPalette palette,
    ColorScheme scheme,
    TextTheme text,
    _GlassTokens glass,
  ) {
    final mealName = _mealLabel(_selectedMealType);
    return Semantics(
      identifier: 'food-library-meal-scope-toggle',
      button: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(99),
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _onlyCurrentMealSlot = !_onlyCurrentMealSlot);
          },
          child: Ink(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: _onlyCurrentMealSlot
                  ? scheme.primary.withValues(alpha: glass.isDark ? 0.24 : 0.14)
                  : glass.pillFill,
              borderRadius: BorderRadius.circular(99),
              border: Border.all(
                color: _onlyCurrentMealSlot
                    ? scheme.primary.withValues(alpha: 0.45)
                    : glass.pillBorder,
                width: 0.85,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _onlyCurrentMealSlot
                      ? Icons.schedule_rounded
                      : Icons.apps_rounded,
                  size: 13,
                  color: _onlyCurrentMealSlot
                      ? scheme.primary
                      : palette.textMuted,
                ),
                const SizedBox(width: 4),
                Text(
                  _onlyCurrentMealSlot ? '仅看$mealName' : '全部时段',
                  style: text.labelSmall?.copyWith(
                    color: _onlyCurrentMealSlot
                        ? scheme.primary
                        : palette.textStrong,
                    fontWeight: FontWeight.w700,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFavoriteStrip(
    List<FoodLibraryItem> orderedFavorites,
    AppPalette palette,
    ColorScheme scheme,
    TextTheme text,
    _GlassTokens glass,
  ) {
    return SizedBox(
      height: 38,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: orderedFavorites.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final item = orderedFavorites[index];
          final portion = _quickPortionOf(item);
          final justLogged = _justLoggedIds.contains(item.id);
          final absPhotoPath = _absPhotoPathOf(item.id);
          return Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => _openLogFoodSheet(item),
              onLongPress: () => _openItemLongPressSheet(item),
              child: Ink(
                decoration: BoxDecoration(
                  color: glass.glassFill,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: glass.glassBorder,
                    width: Dimens.hairline,
                  ),
                ),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    absPhotoPath != null ? 6 : 10,
                    0,
                    4,
                    0,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (absPhotoPath != null) ...[
                        FoodCoverAvatar.forItem(
                          item,
                          absPhotoPath: absPhotoPath,
                          size: 22,
                          circular: true,
                          photoRevision: _photoRevision,
                        ),
                        const SizedBox(width: 6),
                      ],
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 120),
                        child: Text(
                          item.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.labelMedium?.copyWith(
                            color: palette.textStrong,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        portion.label,
                        style: text.labelSmall?.copyWith(
                          color: palette.textMuted,
                          fontSize: 10.5,
                        ),
                      ),
                      const SizedBox(width: 4),
                      InkWell(
                        borderRadius: BorderRadius.circular(99),
                        onTap: () => _quickLogItem(item),
                        child: Padding(
                          padding: const EdgeInsets.all(5),
                          child: Icon(
                            justLogged
                                ? Icons.check_circle_rounded
                                : Icons.add_circle_rounded,
                            size: 18,
                            color: justLogged
                                ? Colors.green.shade600
                                : scheme.primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// 「常用」首屏：
  /// - 顶部控制行：左侧 `食物 | 补剂 N` 轻量分段胶囊 + 右侧 `仅看当前餐次 / 全部时段` 切换胶囊
  /// - 默认选中「食物」，彻底隔离食物与补剂（含收藏速记与不足 3 条时的兜底补齐均不跨界混杂）
  Widget _buildCommonLayerBody(
    AppPalette palette,
    ColorScheme scheme,
    TextTheme text,
    _GlassTokens glass,
  ) {
    final mealItems = _mealSlotItems[_selectedMealType] ?? const [];
    final hasAnyCommon = _recentItems.isNotEmpty ||
        _frequentItems.isNotEmpty ||
        _favoriteItems.isNotEmpty ||
        mealItems.isNotEmpty;

    final slice = CommonLayerFilter.resolve(
      selectedMealType: _selectedMealType,
      onlyCurrentMealSlot: _onlyCurrentMealSlot,
      showSupplements: _commonShowSupplements,
      mealItems: mealItems,
      recentItems: _recentItems,
      frequentItems: _frequentItems,
      favoriteItems: _favoriteItems,
      manualMealSlots: _manualMealSlots,
      useCounts: _useCounts,
    );

    final mealLabel = _mealLabel(_selectedMealType);
    final kindLabel = _commonShowSupplements ? '补剂' : '食物';
    final topControlRow = Padding(
      padding: const EdgeInsets.fromLTRB(0, 6, 0, 8),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: _buildCommonKindSegmentedPill(
                slice.supplementCount,
                palette,
                scheme,
                text,
                glass,
              ),
            ),
          ),
          const SizedBox(width: 8),
          _buildMealScopeTogglePill(palette, scheme, text, glass),
        ],
      ),
    );

    if (!hasAnyCommon) {
      final fallbackPool = _items
          .where(
            (i) => _commonShowSupplements
                ? CommonLayerFilter.isSupplementItem(i)
                : !CommonLayerFilter.isSupplementItem(i),
          )
          .toList(growable: false);
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
        children: [
          topControlRow,
          _buildSectionTitle(
            '$mealLabel推荐$kindLabel',
            '记过几餐后这里会自动记住你每个时段的常吃$kindLabel',
            palette,
            scheme,
            text,
            glass,
          ),
          if (fallbackPool.isEmpty)
            _buildCommonKindEmptyCard(palette, scheme, text)
          else
            for (final item in fallbackPool)
              _buildFoodCard(item, palette, scheme, text),
        ],
      );
    }

    if (slice.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
        children: [
          topControlRow,
          _buildCommonKindEmptyCard(palette, scheme, text),
        ],
      );
    }

    if (!_onlyCurrentMealSlot) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
        children: [
          topControlRow,
          if (slice.orderedFavorites.isNotEmpty) ...[
            _buildSectionTitle(
              '⭐ 收藏$kindLabel',
              '点名调量 · 点+秒记',
              palette,
              scheme,
              text,
              glass,
            ),
            _buildFavoriteStrip(
              slice.orderedFavorites,
              palette,
              scheme,
              text,
              glass,
            ),
            const SizedBox(height: 2),
          ],
          if (slice.remainingRecentItems.isNotEmpty) ...[
            _buildSectionTitle(
              '最近用过',
              '点右侧 + 秒记入$mealLabel',
              palette,
              scheme,
              text,
              glass,
            ),
            for (final item in slice.remainingRecentItems)
              _buildFoodCard(item, palette, scheme, text),
          ],
          if (slice.remainingFrequentItems.isNotEmpty) ...[
            _buildSectionTitle(
              '其余高频常吃',
              '近 30 天反复吃过',
              palette,
              scheme,
              text,
              glass,
            ),
            for (final item in slice.remainingFrequentItems)
              _buildFoodCard(item, palette, scheme, text),
          ],
        ],
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
      children: [
        topControlRow,
        if (slice.primaryMealItems.isNotEmpty) ...[
          for (final item in slice.primaryMealItems)
            _buildFoodCard(item, palette, scheme, text),
        ],
        if (slice.fallbackRecentItems.isNotEmpty) ...[
          _buildSectionTitle(
            slice.primaryMealItems.isEmpty
                ? '最近用过的$kindLabel'
                : '其余最近用过',
            '长按或点开可设为$mealLabel常吃',
            palette,
            scheme,
            text,
            glass,
          ),
          for (final item in slice.fallbackRecentItems)
            _buildFoodCard(item, palette, scheme, text),
        ],
        if (slice.orderedFavorites.isNotEmpty) ...[
          _buildSectionTitle(
            '⭐ 收藏$kindLabel',
            '已优先排列$mealLabel常用',
            palette,
            scheme,
            text,
            glass,
          ),
          _buildFavoriteStrip(
            slice.orderedFavorites,
            palette,
            scheme,
            text,
            glass,
          ),
          const SizedBox(height: 2),
        ],
        if (slice.remainingRecentItems.isNotEmpty) ...[
          _buildSectionTitle(
            '其他时段最近用过',
            '跨餐次快捷补记',
            palette,
            scheme,
            text,
            glass,
          ),
          for (final item in slice.remainingRecentItems)
            _buildFoodCard(item, palette, scheme, text),
        ],
        if (slice.remainingFrequentItems.isNotEmpty) ...[
          _buildSectionTitle(
            '其余高频常吃',
            '近 30 天反复吃过',
            palette,
            scheme,
            text,
            glass,
          ),
          for (final item in slice.remainingFrequentItems)
            _buildFoodCard(item, palette, scheme, text),
        ],
      ],
    );
  }

  Widget _buildCommonKindEmptyCard(
    AppPalette palette,
    ColorScheme scheme,
    TextTheme text,
  ) {
    final isSup = _commonShowSupplements;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: AppCard(
        borderRadius: 16,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isSup ? Icons.medication_outlined : Icons.restaurant_outlined,
              size: 32,
              color: palette.textMuted.withValues(alpha: 0.7),
            ),
            const SizedBox(height: 8),
            Text(
              isSup ? '当前暂无常用补剂记录' : '当前暂无常用食物记录',
              style: text.titleSmall?.copyWith(
                color: palette.textStrong,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              isSup
                  ? '可前往「补给品」分类挑选，或直接新增自建补剂'
                  : '可搜索添加食物，记过几餐后会自动按时段整理',
              textAlign: TextAlign.center,
              style: text.bodySmall?.copyWith(color: palette.textMuted),
            ),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: () {
                HapticFeedback.selectionClick();
                if (isSup) {
                  setState(() => _filterKey = 'supplement');
                  _reload(refreshHistory: false);
                } else {
                  _searchFocus.requestFocus();
                }
              },
              icon: Icon(
                isSup ? Icons.medication_outlined : Icons.search_rounded,
                size: 16,
              ),
              label: Text(isSup ? '浏览补给品库' : '搜索食物'),
            ),
          ],
        ),
      ),
    );
  }

  /// 「我的自建」：支持「全部/食物/补剂」筛选、持久化「默认/A-Z」排序与字母快捷跳转条。
  Widget _buildCustomListBody(
    AppPalette palette,
    ColorScheme scheme,
    TextTheme text,
    _GlassTokens glass,
  ) {
    final filtered = _items.where((item) {
      return switch (_customSubFilter) {
        _CustomSubFilter.all => true,
        _CustomSubFilter.food => !CommonLayerFilter.isSupplementItem(item),
        _CustomSubFilter.supplement => CommonLayerFilter.isSupplementItem(item),
      };
    }).toList();

    final controlBar = Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: AppCard(
        borderRadius: 14,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
        child: Row(
          children: [
            for (final entry in const [
              (_CustomSubFilter.all, '全部'),
              (_CustomSubFilter.food, '食物'),
              (_CustomSubFilter.supplement, '补剂'),
            ]) ...[
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: InkWell(
                  borderRadius: BorderRadius.circular(9),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _customSubFilter = entry.$1);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: _customSubFilter == entry.$1
                          ? scheme.primary
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Text(
                      entry.$2,
                      style: text.labelSmall?.copyWith(
                        color: _customSubFilter == entry.$1
                            ? scheme.onPrimary
                            : palette.textStrong,
                        fontWeight: _customSubFilter == entry.$1
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
            ],
            const Spacer(),
            SegmentedButton<bool>(
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, label: Text('最近')),
                ButtonSegment(value: true, label: Text('A-Z')),
              ],
              selected: {_customSortByInitial},
              onSelectionChanged: (sel) {
                HapticFeedback.selectionClick();
                final next = sel.first;
                setState(() => _customSortByInitial = next);
                final cached = _memoryCache;
                if (cached != null && cached.profileId == _activeProfileId()) {
                  _memoryCache = cached.copyWith(customSortByInitial: next);
                }
                unawaited(CnFoodDataSource.instance.setCustomSortByInitial(next));
              },
            ),
          ],
        ),
      ),
    );

    if (filtered.isEmpty) {
      return Column(
        children: [
          controlBar,
          if (_duplicateCustomGroups.isNotEmpty)
            _buildDuplicateBanner(palette, scheme, text, glass),
          Expanded(
            child: Center(
              child: Text(
                '当前筛选下暂无自建条目',
                style: text.bodyMedium?.copyWith(color: palette.textMuted),
              ),
            ),
          ),
        ],
      );
    }

    if (!_customSortByInitial) {
      return Column(
        children: [
          controlBar,
          if (_duplicateCustomGroups.isNotEmpty)
            _buildDuplicateBanner(palette, scheme, text, glass),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
              itemCount: filtered.length,
              itemBuilder: (context, index) => _buildFoodCard(
                filtered[index],
                palette,
                scheme,
                text,
              ),
            ),
          ),
        ],
      );
    }

    final sorted = List<FoodLibraryItem>.from(filtered)
      ..sort(
        (a, b) => ZhPinyinInitial.sortKey(a.name)
            .compareTo(ZhPinyinInitial.sortKey(b.name)),
      );
    final grouped = <String, List<FoodLibraryItem>>{};
    for (final item in sorted) {
      final letter = ZhPinyinInitial.initialOf(item.name);
      (grouped[letter] ??= <FoodLibraryItem>[]).add(item);
    }
    final letters = grouped.keys.toList()
      ..sort((a, b) {
        if (a == '#') return 1;
        if (b == '#') return -1;
        return a.compareTo(b);
      });
    for (final l in letters) {
      _letterKeys.putIfAbsent(l, () => GlobalKey());
    }

    return Column(
      children: [
        controlBar,
        if (_duplicateCustomGroups.isNotEmpty)
          _buildDuplicateBanner(palette, scheme, text, glass),
        if (letters.length >= 3)
          SizedBox(
            height: 30,
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              scrollDirection: Axis.horizontal,
              itemCount: letters.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (context, i) {
                final l = letters[i];
                return Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () {
                      HapticFeedback.selectionClick();
                      final ctx = _letterKeys[l]?.currentContext;
                      if (ctx != null) {
                        Scrollable.ensureVisible(
                          ctx,
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutCubic,
                          alignment: 0.02,
                        );
                      }
                    },
                    child: Ink(
                      width: 26,
                      decoration: BoxDecoration(
                        color: glass.glassFill,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: glass.glassBorder,
                          width: Dimens.hairline,
                        ),
                      ),
                      child: Center(
                        child: Text(
                          l,
                          style: text.labelSmall?.copyWith(
                            color: scheme.primary,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final letter in letters) ...[
                  _buildSectionTitle(
                    letter,
                    '${grouped[letter]!.length} 项',
                    palette,
                    scheme,
                    text,
                    glass,
                    sectionKey: _letterKeys[letter],
                  ),
                  for (final item in grouped[letter]!)
                    _buildFoodCard(item, palette, scheme, text),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTopGlassIconAction({
    required String tooltip,
    required IconData icon,
    required VoidCallback onTap,
    required AppPalette palette,
    required _GlassTokens glass,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(99),
          onTap: onTap,
          child: Ink(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: glass.glassFill,
              shape: BoxShape.circle,
              border: Border.all(
                color: glass.glassBorder,
                width: Dimens.hairline,
              ),
            ),
            child: Icon(icon, size: 19, color: palette.textStrong),
          ),
        ),
      ),
    );
  }

  Widget _buildTopAddAction(
    ColorScheme scheme,
    TextTheme text,
    AppPalette palette,
    _GlassTokens glass,
  ) {
    final baseSurface = glass.hasWallpaper
        ? (glass.isDark ? const Color(0xFF1A2020) : Colors.white)
        : palette.surface;
    final tintedFill = Color.lerp(
      baseSurface,
      scheme.primary,
      glass.isDark ? 0.22 : 0.12,
    )!
        .withValues(alpha: glass.fillAlpha);
    final tintedBorder = scheme.primary.withValues(
      alpha: glass.isDark ? 0.40 : 0.28,
    );

    return Tooltip(
      message: '新增自建食物',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(99),
          onTap: () => _openAddOrEditFood(),
          child: Ink(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: tintedFill,
              borderRadius: BorderRadius.circular(99),
              border: Border.all(
                color: tintedBorder,
                width: Dimens.hairline,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.add_rounded, size: 17, color: scheme.primary),
                const SizedBox(width: 4),
                Text(
                  '新增',
                  style: text.labelMedium?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 首次冷启动数据尚未就绪时的轻量柔和骨架（零 BackdropFilter、零重型 Shader），
  /// 与真实卡片保持一致的圆角、间距与静态毛玻璃质感，待数据就绪后平滑过渡。
  Widget _buildLoadingSkeleton(
    ColorScheme scheme,
    _GlassTokens glass,
  ) {
    final barColor = (glass.isDark ? Colors.white : const Color(0xFF153432))
        .withValues(alpha: glass.isDark ? 0.10 : 0.08);
    final accentTint = scheme.primary.withValues(
      alpha: glass.isDark ? 0.16 : 0.11,
    );
    const titleWidths = [112.0, 142.0, 96.0, 128.0, 118.0, 136.0];
    const subWidths = [156.0, 134.0, 168.0, 140.0, 150.0, 126.0];

    Widget bar(double width, double height, {double radius = 6, Color? color}) {
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: color ?? barColor,
          borderRadius: BorderRadius.circular(radius),
        ),
      );
    }

    Widget sectionPill(double width) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(0, 10, 0, 8),
        child: Align(
          alignment: Alignment.centerLeft,
          child: glass.hasWallpaper
              ? Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    color: glass.pillFill,
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(color: glass.pillBorder, width: 0.85),
                  ),
                  child: bar(width, 11, radius: 5),
                )
              : bar(width, 13, radius: 6),
        ),
      );
    }

    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
      children: [
        sectionPill(86),
        SizedBox(
          height: 38,
          child: ListView(
            scrollDirection: Axis.horizontal,
            physics: const NeverScrollableScrollPhysics(),
            children: [
              for (final w in const [88.0, 104.0, 92.0]) ...[
                Container(
                  width: w,
                  height: 38,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: glass.glassFill,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: glass.glassBorder,
                      width: Dimens.hairline,
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(child: bar(w - 44, 11, radius: 5)),
                      const SizedBox(width: 6),
                      Container(
                        width: 16,
                        height: 16,
                        decoration: BoxDecoration(
                          color: accentTint,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
              ],
            ],
          ),
        ),
        const SizedBox(height: 2),
        sectionPill(74),
        for (var i = 0; i < titleWidths.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: AppCard(
              borderRadius: 15,
              padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: barColor,
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        bar(titleWidths[i], 14, radius: 6),
                        const SizedBox(height: 6),
                        bar(subWidths[i], 11, radius: 5),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: accentTint,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildLoadedBody(
    AppPalette palette,
    ColorScheme scheme,
    TextTheme text,
    _GlassTokens glass,
  ) {
    if (_filterKey == 'common' && _searchCtrl.text.trim().isEmpty) {
      return _buildCommonLayerBody(palette, scheme, text, glass);
    }
    if (_items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.restaurant_menu_rounded,
                size: 42,
                color: palette.textMuted.withValues(alpha: 0.5),
              ),
              const SizedBox(height: 10),
              Text(
                '没有找到匹配的条目，点下方按钮直接新增到你的食物库',
                textAlign: TextAlign.center,
                style: text.bodyMedium?.copyWith(color: palette.textMuted),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: () => _openAddOrEditFood(),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('添加到食物库'),
              ),
            ],
          ),
        ),
      );
    }
    if (_filterKey == 'custom' && _searchCtrl.text.trim().isEmpty) {
      return _buildCustomListBody(palette, scheme, text, glass);
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
      itemCount: _items.length,
      itemBuilder: (context, index) => _buildFoodCard(
        _items[index],
        palette,
        scheme,
        text,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final glass = _GlassTokens.of(context, palette);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('食物库'),
        actions: [
          _buildTopGlassIconAction(
            tooltip: '拍营养成分表 AI 填表',
            icon: Icons.document_scanner_outlined,
            onTap: _scanNutritionLabelWithAi,
            palette: palette,
            glass: glass,
          ),
          const SizedBox(width: 8),
          _buildTopGlassIconAction(
            tooltip: '组合套餐 / 食谱',
            icon: Icons.menu_book_rounded,
            onTap: () {
              HapticFeedback.lightImpact();
              Navigator.of(context).pushNamed(NavigationOptions.recipesRoute);
            },
            palette: palette,
            glass: glass,
          ),
          const SizedBox(width: 8),
          _buildTopAddAction(scheme, text, palette, glass),
          const SizedBox(width: 16),
        ],
      ),
      body: Column(
        children: [
          // 搜索框：直接继承全局 app_theme.dart 的壁纸半透毛玻璃 inputDecorationTheme
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              controller: _searchCtrl,
              focusNode: _searchFocus,
              onChanged: (_) => _reload(refreshHistory: false),
              decoration: InputDecoration(
                hintText: '搜索食物、补剂或品牌（如 鸡胸肉、肌酸、牛奶）',
                prefixIcon: Icon(Icons.search_rounded, color: palette.textMuted),
                suffixIcon: _searchCtrl.text.isNotEmpty
                    ? IconButton(
                        icon: Icon(
                          Icons.close_rounded,
                          size: 18,
                          color: palette.textMuted,
                        ),
                        onPressed: () {
                          _searchCtrl.clear();
                          _reload(refreshHistory: false);
                        },
                      )
                    : null,
              ),
            ),
          ),

          // 目标餐次快捷切换条（包在磨砂卡片里，自定义壁纸下也清晰醒目）
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: AppCard(
              borderRadius: 14,
              padding: const EdgeInsets.all(4),
              child: Row(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      '记入',
                      style: text.labelSmall?.copyWith(
                        color: palette.textMuted,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  for (final t in IntakeTypeEntity.values) ...[
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(
                          right: t != IntakeTypeEntity.values.last ? 4 : 0,
                        ),
                        child: Semantics(
                          identifier:
                              'food-library-meal-${FoodMealSlotStore.encodeSlot(t)}',
                          button: true,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _selectedMealType = t);
                            },
                            child: Container(
                              height: 28,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: _selectedMealType == t
                                    ? scheme.primary
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                _mealLabel(t),
                                style: text.labelSmall?.copyWith(
                                  color: _selectedMealType == t
                                      ? scheme.onPrimary
                                      : palette.textStrong,
                                  fontWeight: _selectedMealType == t
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),

          // 分类胶囊横向筛选条（壁纸感知半透毛玻璃质感，零不透明白块）
          SizedBox(
            height: 36,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              itemCount: _filters.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) {
                final (key, label) = _filters[i];
                final selected = _filterKey == key;
                return Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _filterKey = key);
                      _reload(refreshHistory: false);
                    },
                    child: AnimatedContainer(
                      duration: reduceMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 160),
                      curve: Curves.easeOut,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: selected ? scheme.primary : glass.glassFill,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: selected ? scheme.primary : glass.glassBorder,
                          width: Dimens.hairline,
                        ),
                      ),
                      child: Text(
                        label,
                        style: text.labelMedium?.copyWith(
                          color:
                              selected ? scheme.onPrimary : palette.textStrong,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 8),

          // 食物列表（仅在加载态与就绪态切换时平滑交叉淡入，其余检索/切分类保持瞬时跟手）
          Expanded(
            child: AnimatedSwitcher(
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 200),
              switchInCurve: Curves.easeOut,
              switchOutCurve: Curves.easeIn,
              layoutBuilder: (currentChild, previousChildren) => Stack(
                fit: StackFit.expand,
                children: [
                  ...previousChildren,
                  ?currentChild,
                ],
              ),
              child: KeyedSubtree(
                key: ValueKey<bool>(_loading),
                child: _loading
                    ? _buildLoadingSkeleton(scheme, glass)
                    : _buildLoadedBody(palette, scheme, text, glass),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 选择食物库食物/补给品并精细调节份量记入餐食面板
class _LogLibraryFoodSheet extends StatefulWidget {
  final FoodLibraryItem item;
  final DateTime day;
  final IntakeTypeEntity initialMealType;
  final bool avoidNameFallback;
  final String? docsDirPath;
  final String? initialPhotoRelPath;
  final Set<IntakeTypeEntity> initialMealSlots;
  final bool initialIsFavorite;
  final int photoRevision;
  final VoidCallback? onMetaChanged;

  const _LogLibraryFoodSheet({
    required this.item,
    required this.day,
    required this.initialMealType,
    this.avoidNameFallback = false,
    this.docsDirPath,
    this.initialPhotoRelPath,
    this.initialMealSlots = const {},
    this.initialIsFavorite = false,
    this.photoRevision = 0,
    this.onMetaChanged,
  });

  @override
  State<_LogLibraryFoodSheet> createState() => _LogLibraryFoodSheetState();
}

class _LogLibraryFoodSheetState extends State<_LogLibraryFoodSheet> {
  static const _gramPresets = [50, 100, 150, 200, 250, 300];
  static const _addonMultipliers = [
    (0.5, '半包 0.5x'),
    (1.0, '整包 1x'),
    (1.5, '1.5包'),
    (2.0, '2包'),
  ];
  static final _servingLabelPattern = RegExp(r'^(\d+(?:\.\d+)?)\s*(.*)$');

  late IntakeTypeEntity _mealType;
  late double _grams;
  late final TextEditingController _ctrl;
  late String? _docsDirPath;
  late String? _photoRelPath;
  late Set<IntakeTypeEntity> _mealSlots;
  late bool _isFavorite;
  late int _photoRevision;
  FoodAddonOption? _selectedAddon;
  double _addonMultiplier = 1.0;
  bool _saving = false;
  bool _userEdited = false;
  String? _lastPortionHint;

  static String _fmtNum(double v) {
    if ((v - v.roundToDouble()).abs() < 0.005) return v.round().toString();
    return v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  }

  /// 将主份量标签（如 `1勺`、`2片`、`1粒`）按倍率 [mult] 正确缩放，修复 `2片 × 2` 变成 `22片` 的问题。
  static String _scaledServingLabel(
    FoodServingOption primary,
    double mult,
    String baseUnit,
  ) {
    final g = primary.grams * mult;
    final gText = '${_fmtNum(g)}$baseUnit';
    final m = _servingLabelPattern.firstMatch(primary.label.trim());
    if (m != null) {
      final baseQty = double.tryParse(m.group(1)!) ?? 1.0;
      final unitName = m.group(2)!.trim();
      final totalQty = baseQty * mult;
      if (unitName.isNotEmpty) {
        return '${_fmtNum(totalQty)}$unitName ($gText)';
      }
    }
    return '${_fmtNum(mult)}份 ($gText)';
  }

  @override
  void initState() {
    super.initState();
    _mealType = widget.initialMealType;
    _grams = widget.item.servingGrams ?? 100.0;
    _ctrl = TextEditingController(text: _fmtNum(_grams));
    _docsDirPath = widget.docsDirPath;
    _photoRelPath = widget.initialPhotoRelPath;
    _mealSlots = Set<IntakeTypeEntity>.from(widget.initialMealSlots);
    _isFavorite = widget.initialIsFavorite;
    _photoRevision = widget.photoRevision;
    _restoreLastPortion();
  }

  Future<void> _toggleSheetFavorite() async {
    HapticFeedback.selectionClick();
    final next = await CnFoodDataSource.instance.toggleFavorite(widget.item.id);
    if (!mounted) return;
    setState(() => _isFavorite = next);
    widget.onMetaChanged?.call();
  }

  String? get _absPhotoPath =>
      FoodPhotoStore.resolveAbsolutePath(_docsDirPath, _photoRelPath);

  Future<void> _pickOrReplacePhoto() async {
    final action = await FoodPhotoActions.showPickSheet(
      context,
      title: widget.item.name,
      hasPhoto: _photoRelPath != null,
    );
    if (action == null || !mounted) return;
    if (action == FoodPhotoSheetAction.remove) {
      await _removePhoto();
      return;
    }
    final source = action == FoodPhotoSheetAction.camera
        ? ImageSource.camera
        : ImageSource.gallery;
    final picked = await FoodPhotoActions.pickImage(source);
    if (picked == null || !mounted) return;
    final savedRel = await FoodPhotoStore.instance.saveFromFile(
      foodId: widget.item.id,
      sourcePath: picked.path,
      deleteSource: true,
    );
    if (!mounted || savedRel == null) return;
    final docsDir = _docsDirPath ?? await FoodPhotoStore.instance.getDocsDirPath();
    if (!mounted) return;
    FoodPhotoActions.evictImageCache();
    setState(() {
      _docsDirPath = docsDir;
      _photoRelPath = savedRel;
      _photoRevision++;
    });
    widget.onMetaChanged?.call();
  }

  Future<void> _removePhoto() async {
    await FoodPhotoStore.instance.remove(widget.item.id);
    if (!mounted) return;
    FoodPhotoActions.evictImageCache();
    setState(() {
      _photoRelPath = null;
      _photoRevision++;
    });
    widget.onMetaChanged?.call();
  }

  Future<void> _handleSheetCoverTap() async {
    final absPath = _absPhotoPath;
    if (absPath != null && await File(absPath).exists()) {
      if (!mounted) return;
      await FoodPhotoActions.showPreviewDialog(
        context,
        title: widget.item.name,
        absPhotoPath: absPath,
        onReplace: () => unawaited(_pickOrReplacePhoto()),
        onRemove: () => unawaited(_removePhoto()),
      );
      return;
    }
    if (!mounted) return;
    await _pickOrReplacePhoto();
  }

  Future<void> _toggleMealSlot(IntakeTypeEntity slot, bool selected) async {
    HapticFeedback.selectionClick();
    setState(() {
      if (selected) {
        _mealSlots.add(slot);
      } else {
        _mealSlots.remove(slot);
      }
    });
    await FoodMealSlotStore.instance.setSlots(widget.item.id, _mealSlots);
    widget.onMetaChanged?.call();
  }

  Future<void> _restoreLastPortion() async {
    final rec = await LastPortionStore.load(
      LastPortionStore.keyForLibraryItem(widget.item),
      fallbackNameKey: widget.avoidNameFallback
          ? null
          : LastPortionStore.nameKeyForLibraryItem(widget.item),
    );
    if (!mounted || rec == null || _userEdited) return;
    if (rec.unit == widget.item.baseUnit && rec.amount > 0) {
      final restoredAddon = rec.resolveAddon(widget.item.addons);
      final restoredMult = rec.effectiveAddonMultiplier;
      setState(() {
        _grams = rec.amount;
        _ctrl.text = _fmtNum(rec.amount);
        _selectedAddon = restoredAddon;
        _addonMultiplier = restoredMult;
        final addonHint = restoredAddon != null
            ? ' · ${restoredAddon.name}${(restoredMult - 1.0).abs() < 0.005 ? '' : '×${_fmtNum(restoredMult)}'}'
            : '';
        _lastPortionHint = '已预填上次 ${_fmtNum(rec.amount)}${rec.unit}$addonHint';
      });
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  String _mealLabel(IntakeTypeEntity t) => switch (t) {
        IntakeTypeEntity.breakfast => '早餐',
        IntakeTypeEntity.lunch => '午餐',
        IntakeTypeEntity.dinner => '晚餐',
        IntakeTypeEntity.snack => '加餐',
      };

  Future<void> _submit() async {
    if (_saving || _grams <= 0) return;
    setState(() => _saving = true);
    HapticFeedback.lightImpact();

    final composed = composeMealWithAddon(
      item: widget.item,
      baseGrams: _grams,
      addon: _selectedAddon,
      addonMultiplier: _addonMultiplier,
    );

    await locator<MealDetailBloc>().addIntake(
      context,
      widget.item.baseUnit,
      _fmtNum(composed.amount),
      _mealType,
      composed.meal,
      widget.day,
    );
    await LastPortionStore.save(
      key: LastPortionStore.keyForLibraryItem(widget.item),
      amount: _grams,
      unit: widget.item.baseUnit,
      fallbackNameKey: widget.avoidNameFallback
          ? null
          : LastPortionStore.nameKeyForLibraryItem(widget.item),
      addonId: _selectedAddon?.id,
      addonMultiplier: _addonMultiplier,
      setAddon: true,
    );
    locator<HomeBloc>().add(const LoadItemsEvent());
    reloadDiaryAndTrends();

    if (!mounted) return;
    Navigator.of(context).pop(_LogSheetResult.logged);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final glass = _GlassTokens.of(context, palette);
    final unit = widget.item.baseUnit;

    final ratio = _grams / 100.0;
    final addon = _selectedAddon;
    final mult = _addonMultiplier;
    final kcal = (widget.item.kcal100 * ratio +
            (addon != null ? addon.kcal * mult : 0.0))
        .round();
    final protein =
        widget.item.protein100 * ratio + (addon != null ? addon.protein * mult : 0.0);
    final carbs =
        widget.item.carbs100 * ratio + (addon != null ? addon.carbs * mult : 0.0);
    final fat =
        widget.item.fat100 * ratio + (addon != null ? addon.fat * mult : 0.0);
    final hasSodium =
        widget.item.sodiumMg100 != null || addon?.sodiumMg != null;
    final totalSodiumMg = hasSodium
        ? (widget.item.sodiumMg100 ?? 0.0) * ratio +
            (addon?.sodiumMg ?? 0.0) * mult
        : null;
    final scaledMicros = widget.item.scaledMicronutrients(_grams);

    final primary = widget.item.primaryServing;
    final isSmallSupplement =
        widget.item.isSupplement && primary != null && primary.grams < 20.0;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        4,
        20,
        MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Semantics(
                  identifier: 'food-library-sheet-photo',
                  button: true,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: _handleSheetCoverTap,
                    child: FoodCoverAvatar.forItem(
                      widget.item,
                      absPhotoPath: _absPhotoPath,
                      size: 52,
                      borderRadius: 12,
                      showEmptyCameraBadge: true,
                      photoRevision: _photoRevision,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.item.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        isSmallSupplement
                            ? '每 ${primary.label} (${_fmtNum(primary.grams)}$unit)：${(widget.item.kcal100 * primary.grams / 100.0).round()} 千卡'
                            : '每 100$unit：${widget.item.kcal100.round()} 千卡 · 蛋 ${widget.item.protein100.toStringAsFixed(1)}g · 碳 ${widget.item.carbs100.toStringAsFixed(1)}g · 脂 ${widget.item.fat100.toStringAsFixed(1)}g',
                        style:
                            text.labelSmall?.copyWith(color: palette.textMuted),
                      ),
                      if (_lastPortionHint != null) ...[
                        const SizedBox(height: 5),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2.5,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.primary.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            _lastPortionHint!,
                            style: text.labelSmall?.copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.w700,
                              fontSize: 10.5,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                if (widget.item.isUserCustom)
                  Semantics(
                    identifier: 'food-library-sheet-edit',
                    child: IconButton(
                      tooltip: '编辑食物',
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        HapticFeedback.lightImpact();
                        Navigator.of(context).pop(_LogSheetResult.edit);
                      },
                      icon: Icon(
                        Icons.edit_outlined,
                        size: 20,
                        color: palette.textMuted,
                      ),
                    ),
                  ),
                Semantics(
                  identifier: 'food-library-sheet-favorite',
                  child: IconButton(
                    tooltip: _isFavorite ? '取消收藏' : '加入收藏',
                    visualDensity: VisualDensity.compact,
                    onPressed: _toggleSheetFavorite,
                    icon: Icon(
                      _isFavorite
                          ? Icons.star_rounded
                          : Icons.star_outline_rounded,
                      size: 22,
                      color: _isFavorite
                          ? palette.fatColor
                          : palette.textMuted,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // 餐次选择
            Row(
              children: IntakeTypeEntity.values.map((t) {
                final selected = _mealType == t;
                return Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(
                      right: t != IntakeTypeEntity.values.last ? 8 : 0,
                    ),
                    child: Material(
                      color: selected
                          ? scheme.primary.withValues(alpha: 0.20)
                          : glass.mutedFill,
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => _mealType = t);
                        },
                        child: Container(
                          height: 40,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: selected
                                  ? scheme.primary.withValues(alpha: 0.7)
                                  : Colors.transparent,
                            ),
                          ),
                          child: Text(
                            _mealLabel(t),
                            style: text.labelLarge?.copyWith(
                              color:
                                  selected ? scheme.primary : palette.textMuted,
                              fontWeight:
                                  selected ? FontWeight.w700 : FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 10),
            // 常吃时段快捷多选（支持自建与内置标准食物/补剂）
            Row(
              children: [
                Text(
                  '常吃时段',
                  style: text.labelSmall?.copyWith(
                    color: palette.textMuted,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: IntakeTypeEntity.values.map((slot) {
                      final selected = _mealSlots.contains(slot);
                      return Semantics(
                        identifier:
                            'food-library-sheet-slot-${FoodMealSlotStore.encodeSlot(slot)}',
                        child: FilterChip(
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          label: Text(
                            _mealLabel(slot),
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          selected: selected,
                          onSelected: (v) => _toggleMealSlot(slot, v),
                          selectedColor: scheme.primary.withValues(alpha: 0.20),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // 份数倍率 + 多组自定义份量 + （仅常规食物显示）克数快捷胶囊
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (primary != null)
                  for (final mult in const [0.5, 1.0, 1.5, 2.0, 3.0]) ...[
                    Builder(
                      builder: (context) {
                        final g = primary.grams * mult;
                        final chipLabel =
                            _scaledServingLabel(primary, mult, unit);
                        return ChoiceChip(
                          label: Text(chipLabel),
                          selected: (_grams - g).abs() < 0.01,
                          onSelected: (_) {
                            HapticFeedback.selectionClick();
                            setState(() {
                              _userEdited = true;
                              _grams = g;
                              _ctrl.text = _fmtNum(g);
                            });
                          },
                        );
                      },
                    ),
                  ],
                for (final s in widget.item.servings.skip(1))
                  ChoiceChip(
                    label: Text('${s.label} (${_fmtNum(s.grams)}$unit)'),
                    selected: (_grams - s.grams).abs() < 0.01,
                    onSelected: (_) {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _userEdited = true;
                        _grams = s.grams;
                        _ctrl.text = _fmtNum(s.grams);
                      });
                    },
                  ),
                if (!isSmallSupplement)
                  for (final g in _gramPresets)
                    ChoiceChip(
                      label: Text('$g$unit'),
                      selected: (_grams - g).abs() < 0.05,
                      onSelected: (_) {
                        HapticFeedback.selectionClick();
                        setState(() {
                          _userEdited = true;
                          _grams = g.toDouble();
                          _ctrl.text = '$g';
                        });
                      },
                    ),
              ],
            ),
            if (widget.item.addons.isNotEmpty) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '口味 / 调料包',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.labelMedium?.copyWith(
                        color: palette.textStrong,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (widget.item.isUserCustom)
                    Semantics(
                      identifier: 'food-library-sheet-manage-addons',
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () {
                          HapticFeedback.lightImpact();
                          Navigator.of(context).pop(_LogSheetResult.edit);
                        },
                        icon: const Icon(Icons.add_rounded, size: 15),
                        label: const Text('管理口味'),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  Semantics(
                    identifier: 'food-library-sheet-addon-none',
                    child: ChoiceChip(
                      label: const Text('不加调料'),
                      selected: _selectedAddon == null,
                      onSelected: (_) {
                        HapticFeedback.selectionClick();
                        setState(() {
                          _userEdited = true;
                          _selectedAddon = null;
                          _addonMultiplier = 1.0;
                        });
                      },
                    ),
                  ),
                  for (final opt in widget.item.addons)
                    Semantics(
                      identifier: 'food-library-sheet-addon-${opt.id}',
                      child: ChoiceChip(
                        label: Text(
                          '${opt.name} +${opt.kcal.round()}千卡',
                        ),
                        selected: _selectedAddon?.id == opt.id,
                        onSelected: (_) {
                          HapticFeedback.selectionClick();
                          setState(() {
                            _userEdited = true;
                            _selectedAddon = opt;
                          });
                        },
                      ),
                    ),
                ],
              ),
              if (_selectedAddon != null) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final entry in _addonMultipliers)
                      Semantics(
                        identifier:
                            'food-library-sheet-addon-mult-${entry.$1}',
                        child: ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          label: Text(
                            entry.$2,
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          selected: (_addonMultiplier - entry.$1).abs() < 0.01,
                          onSelected: (_) {
                            HapticFeedback.selectionClick();
                            setState(() {
                              _userEdited = true;
                              _addonMultiplier = entry.$1;
                            });
                          },
                        ),
                      ),
                  ],
                ),
              ],
            ],
            const SizedBox(height: 12),

            // 自定义数量 + 实时营养预览
            Row(
              children: [
                Expanded(
                  flex: 4,
                  child: TextField(
                    controller: _ctrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(
                        RegExp(r'^\d*\.?\d{0,2}'),
                      ),
                    ],
                    onChanged: (v) {
                      final parsed = double.tryParse(v);
                      if (parsed != null && parsed > 0 && parsed <= 5000) {
                        setState(() {
                          _userEdited = true;
                          _grams = parsed;
                        });
                      }
                    },
                    decoration: InputDecoration(
                      labelText: '食用量',
                      suffixText: unit,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color:
                          scheme.primary.withValues(alpha: isDark ? 0.16 : 0.10),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$kcal 千卡',
                          style: text.titleMedium?.copyWith(
                            color: scheme.primary,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          '蛋 ${protein.toStringAsFixed(1)}g · 碳 ${carbs.toStringAsFixed(1)}g · 脂 ${fat.toStringAsFixed(1)}g'
                          '${totalSodiumMg != null ? ' · 钠 ${totalSodiumMg.round()}mg' : ''}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: text.labelSmall?.copyWith(
                            color: palette.textMuted,
                            fontSize: 10.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            if (scaledMicros.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: glass.mutedFill,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 4,
                  children: scaledMicros.entries.map((e) {
                    return Text(
                      '${e.key} ${e.value}',
                      style: text.labelSmall?.copyWith(
                        color: palette.fatColor,
                        fontWeight: FontWeight.w700,
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
            const SizedBox(height: 16),

            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                onPressed: _saving ? null : _submit,
                style: FilledButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: Text(
                  '记入${_mealLabel(_mealType)} · $kcal 千卡',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 同名自建食物整理面板：支持逐条改名区分、保留一条合并其余（自动继承收藏与日用绑定）或仅删单条。
class _DuplicateCustomFoodsSheet extends StatefulWidget {
  final Map<String, int> useCounts;
  final List<SupplyItem> supplies;
  final Future<void> Function() onChanged;

  const _DuplicateCustomFoodsSheet({
    required this.useCounts,
    required this.supplies,
    required this.onChanged,
  });

  @override
  State<_DuplicateCustomFoodsSheet> createState() =>
      _DuplicateCustomFoodsSheetState();
}

class _DuplicateCustomFoodsSheetState
    extends State<_DuplicateCustomFoodsSheet> {
  Map<String, List<FoodLibraryItem>> _groups = const {};
  Set<String> _favIds = const {};
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final results = await Future.wait([
      CnFoodDataSource.instance.findDuplicateCustomNameGroups(),
      CnFoodDataSource.instance.getFavoriteIds(),
    ]);
    if (!mounted) return;
    setState(() {
      _groups = results[0] as Map<String, List<FoodLibraryItem>>;
      _favIds = results[1] as Set<String>;
      _loading = false;
    });
  }

  static String _fmtNum(double v) {
    if ((v - v.roundToDouble()).abs() < 0.005) return v.round().toString();
    return v.toStringAsFixed(1).replaceFirst(RegExp(r'\.?0+$'), '');
  }

  String _summaryOf(FoodLibraryItem item) {
    final parts = <String>[];
    final b = item.brand?.trim();
    if (b != null && b.isNotEmpty) parts.add('品牌:$b');
    parts.add('${item.kcal100.round()}千卡/100${item.baseUnit}');
    final p = item.primaryServing;
    if (p != null && p.grams > 0) {
      parts.add('份量:${p.label}(${_fmtNum(p.grams)}${item.baseUnit})');
    }
    if (item.micronutrients.isNotEmpty) {
      parts.add(
        item.micronutrients.entries
            .take(2)
            .map((e) => '${e.key} ${e.value}')
            .join(' · '),
      );
    } else {
      parts.add(
        '蛋${_fmtNum(item.protein100)} 碳${_fmtNum(item.carbs100)} 脂${_fmtNum(item.fat100)}',
      );
    }
    return parts.join(' · ');
  }

  Future<void> _renameItem(FoodLibraryItem item) async {
    if (_busy) return;
    final suggested = await CnFoodDataSource.instance.suggestUniqueCustomName(
      item.name,
      brand: item.brand,
      servingLabel: item.primaryServing?.label,
      excludeId: item.id,
    );
    if (!mounted) return;
    final ctrl = TextEditingController(text: suggested);
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('改名区分'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: '新名称',
            hintText: '如 钙片（迪巧） / 鸡胸肉（山姆）',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('保存名称'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (newName == null || newName.isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      await CnFoodDataSource.instance.renameCustomFood(item.id, newName);
      await widget.onChanged();
      await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _keepAndMerge(
    FoodLibraryItem keep,
    List<FoodLibraryItem> group,
  ) async {
    if (_busy) return;
    final removeIds = [
      for (final other in group)
        if (other.id != keep.id) other.id,
    ];
    if (removeIds.isEmpty) return;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('保留此条并合并其余'),
        content: Text(
          '将保留「${keep.name}」（${_summaryOf(keep)}），并删除同组其余 ${removeIds.length} 条重复项。\n\n原收藏标记与日用库绑定会自动迁移到保留项。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认合并'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final remapped = await SuppliesRepository().remapLinkedFoodId(
        fromFoodIds: removeIds,
        toFoodId: keep.id,
      );
      final removed = await CnFoodDataSource.instance.mergeDuplicateCustomFood(
        keepId: keep.id,
        removeIds: removeIds,
      );
      for (final rid in removeIds) {
        await LastPortionStore.deleteByCode(rid);
      }
      await widget.onChanged();
      await _load();
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            '已合并去重 $removed 条「${keep.name}」${remapped > 0 ? '，并自动保留 $remapped 项日用绑定' : ''}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteSingle(FoodLibraryItem item) async {
    if (_busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('仅删除这一条'),
        content: Text(
          '确定仅删除「${item.name}」（${_summaryOf(item)}）吗？其余同名条目会保留。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('仅删此条'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await CnFoodDataSource.instance.deleteCustomFood(item.id);
      await LastPortionStore.deleteByCode(item.id);
      await widget.onChanged();
      await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final glass = _GlassTokens.of(context, palette);

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.82,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('同名自建整理', style: text.titleMedium),
                      const SizedBox(height: 2),
                      Text(
                        '改名加上品牌/规格区分，或保留一条并自动合并收藏与日用绑定',
                        style: text.labelSmall?.copyWith(
                          color: palette.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('完成'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_groups.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.check_circle_outline_rounded,
                        size: 40,
                        color: scheme.primary,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '已全部整理完成，目前没有同名自建条目',
                        style: text.bodyMedium?.copyWith(
                          color: palette.textStrong,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final entry in _groups.entries) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 6, bottom: 6),
                        child: Text(
                          '「${entry.value.first.name}」· 共 ${entry.value.length} 条',
                          style: text.labelLarge?.copyWith(
                            color: palette.textStrong,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      for (final item in entry.value)
                        Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(11),
                          decoration: BoxDecoration(
                            color: glass.mutedFill,
                            borderRadius: BorderRadius.circular(13),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      _summaryOf(item),
                                      style: text.bodySmall?.copyWith(
                                        color: palette.textStrong,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  if (_favIds.contains(item.id)) ...[
                                    const SizedBox(width: 4),
                                    Icon(
                                      Icons.star_rounded,
                                      size: 15,
                                      color: palette.fatColor,
                                    ),
                                  ],
                                  if ((widget.useCounts[item.id] ?? 0) > 0) ...[
                                    const SizedBox(width: 4),
                                    Text(
                                      '近30天×${widget.useCounts[item.id]}',
                                      style: text.labelSmall?.copyWith(
                                        color: scheme.primary,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              if (widget.supplies.any(
                                (s) => s.linkedFoodId?.trim() == item.id,
                              )) ...[
                                const SizedBox(height: 4),
                                Text(
                                  '已绑定日用：${widget.supplies.where((s) => s.linkedFoodId?.trim() == item.id).map((s) => s.name).join('、')}',
                                  style: text.labelSmall?.copyWith(
                                    color: scheme.primary,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                children: [
                                  OutlinedButton.icon(
                                    onPressed: _busy
                                        ? null
                                        : () => _renameItem(item),
                                    icon: const Icon(
                                      Icons.drive_file_rename_outline_rounded,
                                      size: 15,
                                    ),
                                    label: const Text('改名区分'),
                                    style: OutlinedButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                      ),
                                    ),
                                  ),
                                  FilledButton.tonalIcon(
                                    onPressed: _busy
                                        ? null
                                        : () => _keepAndMerge(
                                              item,
                                              entry.value,
                                            ),
                                    icon: const Icon(
                                      Icons.merge_type_rounded,
                                      size: 15,
                                    ),
                                    label: const Text('保留此条并合并'),
                                    style: FilledButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                      ),
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: _busy
                                        ? null
                                        : () => _deleteSingle(item),
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      foregroundColor: scheme.error,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                    ),
                                    child: const Text('仅删此条'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
