import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/meal_type_suggester.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/core/utils/reload_diary_and_trends.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';
import 'package:opennutritracker/features/food_library/data/last_portion_store.dart';
import 'package:opennutritracker/features/food_library/data/nutrition_label_ai_service.dart';
import 'package:opennutritracker/features/food_library/presentation/edit_custom_food_page.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/meal_detail/presentation/bloc/meal_detail_bloc.dart';

/// MD3 × iOS 风格「食物库」主页面：
/// - 浏览/搜索内置《中国食物成分表（1,676 项）》、内置运动补给品与用户详细自建食物
/// - 支持常用收藏置顶 ⭐、多组自定义份量一键记餐、全功能新增/编辑自建食物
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

class _FoodLibraryPageState extends State<FoodLibraryPage> {
  static const _filters = [
    ('custom', '我的自建'),
    ('all', '全部'),
    ('favorite', '⭐ 常用'),
    ('supplement', '补给品'),
    ('curated', '常见中餐'),
    ('staple', '主食谷薯'),
    ('protein', '肉蛋奶'),
    ('veggie', '蔬菜水果'),
    ('drink', '饮品零食'),
  ];

  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  String _filterKey = 'custom';
  List<FoodLibraryItem> _items = const [];
  Set<String> _favIds = const {};
  bool _loading = true;

  DateTime get _day => widget.targetDay ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _searchFocus.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final favs = await CnFoodDataSource.instance.getFavoriteIds();
    final trimmedQuery = _searchCtrl.text.trim();
    // 默认停在「我的自建」时，输入关键词自动搜全库（自建仍优先置顶），清空后自动回到自建列表
    final effectiveFilter =
        (trimmedQuery.isNotEmpty && _filterKey == 'custom') ? 'all' : _filterKey;
    final list = await CnFoodDataSource.instance.browse(
      query: trimmedQuery,
      filterKey: effectiveFilter,
      limit: 100,
    );
    if (!mounted) return;
    setState(() {
      _favIds = favs;
      _items = list;
      _loading = false;
    });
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
          defaultSupplement: _filterKey == 'supplement',
          scanBanner: scanBanner,
        ),
      ),
    );
    if (saved != null) {
      await _reload();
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
      Navigator.of(context).pop(); // 关闭 loading
      await _openAddOrEditFood(
        editing: item,
        scanBanner: 'AI 已自动识别营养成分表，核对微调后点右上角「保存」即可入库',
      );
    } catch (e) {
      if (!mounted) return;
      Navigator.of(context).pop(); // 关闭 loading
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
    HapticFeedback.lightImpact();
    // 打开记录面板前先彻底收起搜索框焦点，避免关闭后输入法自动弹起
    _searchFocus.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _LogLibraryFoodSheet(
        item: item,
        day: _day,
        initialMealType:
            widget.initialMealType ?? MealTypeSuggester.suggestFromTime(DateTime.now()),
      ),
    );
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _searchFocus.unfocus();
        FocusManager.instance.primaryFocus?.unfocus();
      }
    });
  }

  Future<void> _toggleFav(FoodLibraryItem item) async {
    HapticFeedback.selectionClick();
    await CnFoodDataSource.instance.toggleFavorite(item.id);
    await _reload();
  }

  Future<void> _confirmDeleteCustom(FoodLibraryItem item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除自建食物'),
        content: Text('确定从食物库中删除「${item.name}」吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await CnFoodDataSource.instance.deleteCustomFood(item.id);
      await _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('食物库'),
        actions: [
          IconButton(
            tooltip: '拍营养成分表 AI 填表',
            onPressed: _scanNutritionLabelWithAi,
            icon: const Icon(Icons.document_scanner_outlined, size: 21),
          ),
          IconButton(
            tooltip: '组合套餐 / 食谱',
            onPressed: () {
              HapticFeedback.lightImpact();
              Navigator.of(context).pushNamed(NavigationOptions.recipesRoute);
            },
            icon: const Icon(Icons.menu_book_rounded, size: 21),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.tonalIcon(
              onPressed: () => _openAddOrEditFood(),
              icon: const Icon(Icons.add_rounded, size: 17),
              label: const Text('新增'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 34),
                padding: const EdgeInsets.symmetric(horizontal: 11),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          // 搜索框
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
            child: TextField(
              controller: _searchCtrl,
              focusNode: _searchFocus,
              onChanged: (_) => _reload(),
              decoration: InputDecoration(
                hintText: '搜索食物、补给品或品牌（如 蛋白粉、鸡胸肉、拿铁）',
                prefixIcon: Icon(Icons.search_rounded, color: palette.textMuted),
                suffixIcon: _searchCtrl.text.isNotEmpty
                    ? IconButton(
                        icon: Icon(Icons.close_rounded, size: 18, color: palette.textMuted),
                        onPressed: () {
                          _searchCtrl.clear();
                          _reload();
                        },
                      )
                    : null,
                filled: true,
                fillColor: palette.surfaceMuted,
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),

          // 分类胶囊横向筛选条
          SizedBox(
            height: 38,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              itemCount: _filters.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) {
                final (key, label) = _filters[i];
                final selected = _filterKey == key;
                return ChoiceChip(
                  label: Text(label),
                  selected: selected,
                  onSelected: (_) {
                    HapticFeedback.selectionClick();
                    setState(() => _filterKey = key);
                    _reload();
                  },
                  selectedColor: scheme.primary.withValues(alpha: 0.22),
                  labelStyle: text.labelMedium?.copyWith(
                    color: selected ? scheme.primary : palette.textStrong,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  side: BorderSide(
                    color: selected
                        ? scheme.primary.withValues(alpha: 0.6)
                        : Colors.transparent,
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),

          // 食物列表
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _items.isEmpty
                    ? Center(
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
                                _filterKey == 'favorite'
                                    ? '还没有收藏常用食物，点列表右侧星标即可置顶'
                                    : '没有找到匹配的条目，点下方按钮直接新增到你的食物库',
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
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
                        itemCount: _items.length,
                        itemBuilder: (context, index) {
                          final item = _items[index];
                          final isFav = _favIds.contains(item.id);
                          final primary = item.primaryServing;
                          final showPerServing = item.isSupplement && primary != null;
                          final displayKcal = showPerServing
                              ? (item.kcal100 * primary.grams / 100.0).round()
                              : item.kcal100.round();
                          final displayUnit = showPerServing
                              ? '/${primary.label}'
                              : '/100${item.baseUnit}';

                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: AppCard(
                              borderRadius: 18,
                              padding: EdgeInsets.zero,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(18),
                                onTap: () => _openLogFoodSheet(item),
                                onLongPress: item.isUserCustom
                                    ? () => _confirmDeleteCustom(item)
                                    : null,
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(14, 12, 10, 10),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      // 第一行：完整食物名（最多 2 行不被省略）+ 右侧热量
                                      Row(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Expanded(
                                            child: Text(
                                              item.name,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: text.titleSmall?.copyWith(
                                                color: palette.textStrong,
                                                fontWeight: FontWeight.w700,
                                                height: 1.3,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Column(
                                            crossAxisAlignment: CrossAxisAlignment.end,
                                            children: [
                                              Text(
                                                '$displayKcal 千卡',
                                                style: text.titleSmall?.copyWith(
                                                  color: scheme.primary,
                                                  fontWeight: FontWeight.w800,
                                                ),
                                              ),
                                              Text(
                                                displayUnit,
                                                style: text.labelSmall?.copyWith(
                                                  color: palette.textMuted,
                                                  fontSize: 10,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      // 第二行：分类标签 + 营养素/微量元素摘要 + 紧凑收藏/编辑按钮
                                      Row(
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: item.isSupplement
                                                  ? palette.fatColor.withValues(alpha: 0.16)
                                                  : (item.isUserCustom
                                                      ? scheme.primary.withValues(alpha: 0.16)
                                                      : palette.surfaceMuted),
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              item.isUserCustom
                                                  ? (item.isSupplement ? '自建补给' : '自建')
                                                  : item.category,
                                              style: text.labelSmall?.copyWith(
                                                color: item.isSupplement
                                                    ? palette.fatColor
                                                    : (item.isUserCustom
                                                        ? scheme.primary
                                                        : palette.textMuted),
                                                fontSize: 10,
                                              ),
                                            ),
                                          ),
                                          if (item.timingTag != null &&
                                              item.timingTag!.isNotEmpty) ...[
                                            const SizedBox(width: 4),
                                            Container(
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 5,
                                                vertical: 2,
                                              ),
                                              decoration: BoxDecoration(
                                                color: scheme.primary.withValues(alpha: 0.14),
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                item.timingTag!,
                                                style: text.labelSmall?.copyWith(
                                                  color: scheme.primary,
                                                  fontSize: 10,
                                                ),
                                              ),
                                            ),
                                          ],
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              item.micronutrients.isNotEmpty
                                                  ? item.micronutrients.entries
                                                      .take(3)
                                                      .map((e) => '${e.key} ${e.value}')
                                                      .join(' · ')
                                                  : '蛋 ${item.protein100.toStringAsFixed(1)}g · 碳 ${item.carbs100.toStringAsFixed(1)}g · 脂 ${item.fat100.toStringAsFixed(1)}g',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: text.bodySmall?.copyWith(
                                                color: palette.textMuted,
                                                fontSize: 11.5,
                                              ),
                                            ),
                                          ),
                                          InkWell(
                                            borderRadius: BorderRadius.circular(8),
                                            onTap: () => _toggleFav(item),
                                            child: Padding(
                                              padding: const EdgeInsets.all(4),
                                              child: Icon(
                                                isFav
                                                    ? Icons.star_rounded
                                                    : Icons.star_outline_rounded,
                                                size: 19,
                                                color: isFav
                                                    ? palette.fatColor
                                                    : palette.textMuted.withValues(alpha: 0.6),
                                              ),
                                            ),
                                          ),
                                          if (item.isUserCustom)
                                            InkWell(
                                              borderRadius: BorderRadius.circular(8),
                                              onTap: () => _openAddOrEditFood(editing: item),
                                              child: Padding(
                                                padding: const EdgeInsets.all(4),
                                                child: Icon(
                                                  Icons.edit_outlined,
                                                  size: 18,
                                                  color: palette.textMuted,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

/// 选择食物库食物/补给品并快速记入今日餐食面板
class _LogLibraryFoodSheet extends StatefulWidget {
  final FoodLibraryItem item;
  final DateTime day;
  final IntakeTypeEntity initialMealType;

  const _LogLibraryFoodSheet({
    required this.item,
    required this.day,
    required this.initialMealType,
  });

  @override
  State<_LogLibraryFoodSheet> createState() => _LogLibraryFoodSheetState();
}

class _LogLibraryFoodSheetState extends State<_LogLibraryFoodSheet> {
  static const _gramPresets = [50, 100, 150, 200, 300];
  late IntakeTypeEntity _mealType;
  late double _grams;
  late final TextEditingController _ctrl;
  bool _saving = false;
  bool _userEdited = false;
  String? _lastPortionHint;

  @override
  void initState() {
    super.initState();
    _mealType = widget.initialMealType;
    _grams = widget.item.servingGrams ?? 100.0;
    _ctrl = TextEditingController(
      text: _grams == _grams.roundToDouble()
          ? _grams.round().toString()
          : _grams.toStringAsFixed(1),
    );
    _restoreLastPortion();
  }

  Future<void> _restoreLastPortion() async {
    final rec = await LastPortionStore.load(
      LastPortionStore.keyForLibraryItem(widget.item),
      fallbackNameKey: LastPortionStore.nameKeyForLibraryItem(widget.item),
    );
    if (!mounted || rec == null || _userEdited) return;
    if (rec.unit == widget.item.baseUnit && rec.amount > 0) {
      setState(() {
        _grams = rec.amount;
        _ctrl.text = rec.formattedAmount;
        _lastPortionHint = '已预填上次份量 ${rec.formattedAmount}${rec.unit}';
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

    await locator<MealDetailBloc>().addIntake(
      context,
      widget.item.baseUnit,
      _grams.toStringAsFixed(1),
      _mealType,
      widget.item.toMealEntity(),
      widget.day,
    );
    locator<HomeBloc>().add(const LoadItemsEvent());
    reloadDiaryAndTrends();

    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final unit = widget.item.baseUnit;

    final ratio = _grams / 100.0;
    final kcal = (widget.item.kcal100 * ratio).round();
    final protein = widget.item.protein100 * ratio;
    final carbs = widget.item.carbs100 * ratio;
    final fat = widget.item.fat100 * ratio;
    final scaledMicros = widget.item.scaledMicronutrients(_grams);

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
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.item.name, style: text.titleMedium),
                      const SizedBox(height: 2),
                      Text(
                        '每 100$unit：${widget.item.kcal100.round()} 千卡 · 蛋 ${widget.item.protein100.toStringAsFixed(1)}g · 碳 ${widget.item.carbs100.toStringAsFixed(1)}g · 脂 ${widget.item.fat100.toStringAsFixed(1)}g',
                        style: text.labelSmall?.copyWith(color: palette.textMuted),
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
                          : palette.surfaceMuted,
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
                              color: selected ? scheme.primary : palette.textMuted,
                              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),

            // 份数倍率（如 0.5粒/1粒/1.5粒/2粒/3粒）+ 多组自定义份量 + 常规克数快捷胶囊
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (widget.item.primaryServing case final primary?)
                  for (final mult in const [0.5, 1.0, 1.5, 2.0, 3.0]) ...[
                    Builder(
                      builder: (context) {
                        final g = primary.grams * mult;
                        final unitName = primary.label.replaceFirst(RegExp(r'^1(?:\.0)?'), '');
                        final multText = mult == mult.roundToDouble()
                            ? mult.round().toString()
                            : mult.toStringAsFixed(1);
                        final chipLabel = unitName.isNotEmpty
                            ? '$multText$unitName (${g == g.roundToDouble() ? g.round() : g.toStringAsFixed(1)}$unit)'
                            : '$multText份';
                        return ChoiceChip(
                          label: Text(chipLabel),
                          selected: (_grams - g).abs() < 0.05,
                          onSelected: (_) {
                            HapticFeedback.selectionClick();
                            setState(() {
                              _userEdited = true;
                              _grams = g;
                              _ctrl.text = g == g.roundToDouble()
                                  ? g.round().toString()
                                  : g.toStringAsFixed(1);
                            });
                          },
                        );
                      },
                    ),
                  ],
                for (final s in widget.item.servings.skip(1))
                  ChoiceChip(
                    label: Text('${s.label} (${s.grams == s.grams.roundToDouble() ? s.grams.round() : s.grams.toStringAsFixed(1)}$unit)'),
                    selected: (_grams - s.grams).abs() < 0.05,
                    onSelected: (_) {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _userEdited = true;
                        _grams = s.grams;
                        _ctrl.text = s.grams == s.grams.roundToDouble()
                            ? s.grams.round().toString()
                            : s.grams.toStringAsFixed(1);
                      });
                    },
                  ),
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
            const SizedBox(height: 12),

            // 自定义数量 + 实时营养预览
            Row(
              children: [
                Expanded(
                  flex: 4,
                  child: TextField(
                    controller: _ctrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,1}')),
                    ],
                    onChanged: (v) {
                      final parsed = double.tryParse(v);
                      if (parsed != null && parsed > 0 && parsed <= 5000) {
                        setState(() => _grams = parsed);
                      }
                    },
                    decoration: InputDecoration(
                      labelText: '食用量',
                      suffixText: unit,
                      filled: true,
                      fillColor: palette.surfaceMuted,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: isDark ? 0.16 : 0.10),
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
                          '蛋 ${protein.toStringAsFixed(1)}g · 碳 ${carbs.toStringAsFixed(1)}g · 脂 ${fat.toStringAsFixed(1)}g',
                          maxLines: 1,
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
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: palette.surfaceMuted,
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
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
