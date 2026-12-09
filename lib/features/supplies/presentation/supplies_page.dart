import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/data/data_source/intake_data_source.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';
import 'package:opennutritracker/features/supplies/data/supplies_repository.dart';
import 'package:opennutritracker/features/supplies/domain/supply_item.dart';

/// 「日用」高频消耗品管理页（融合 (s, Q) 补货点模型 × Grocy 零摩擦微交互）：
/// - 默认紧凑单行卡片（~68dp 高，一屏看 7~8 件），右上角可一键切换「双列磁贴」视图
/// - 向右滑动（→ 补货）：拉出翡翠绿补货区，支持 1 键整份补货或自定义补货量
/// - 顶部「待补货」聚合提醒条 + 预计用完日期 + 点击打卡轻震动
class SuppliesPage extends StatefulWidget {
  const SuppliesPage({super.key});

  @override
  State<SuppliesPage> createState() => _SuppliesPageState();
}

class _SuppliesPageState extends State<SuppliesPage> {
  static const _categories = ['全部', '待补货', '补剂', '食品', '饮品', '日用'];

  final _repo = SuppliesRepository();
  List<SupplyItem> _items = [];
  bool _loading = true;
  bool _gridMode = false;
  bool _showArchivedToday = false;
  String _selectedCategory = '全部';

  @override
  void initState() {
    super.initState();
    SuppliesRepository.revision.addListener(_onExternalChange);
    _load();
  }

  @override
  void dispose() {
    SuppliesRepository.revision.removeListener(_onExternalChange);
    super.dispose();
  }

  void _onExternalChange() {
    if (mounted) _load();
  }

  Future<void> _load() async {
    final loaded = await _repo.loadAll();
    if (!mounted) return;
    setState(() {
      _items = loaded;
      _loading = false;
    });
  }

  List<SupplyItem> get _filteredItems {
    if (_selectedCategory == '全部') return _items;
    if (_selectedCategory == '待补货') {
      return _items.where((e) => e.isLowStock).toList();
    }
    return _items.where((e) => e.category == _selectedCategory).toList();
  }

  Future<void> _checkIn(SupplyItem item) async {
    HapticFeedback.lightImpact();
    final todayKey = SupplyItem.todayDateKey();
    final nextChecked = item.checkedTodayFor(todayKey) + 1;
    final updated = item.copyWith(
      consumedQuantity: item.consumedQuantity + item.consumePerUse,
      lastCheckDateKey: todayKey,
      checkedCountToday: nextChecked,
    );
    await _repo.upsert(updated);
    await _load();
  }

  Future<void> _undoOneCheckIn(SupplyItem item) async {
    HapticFeedback.mediumImpact();
    final todayKey = SupplyItem.todayDateKey();
    final currentChecked = item.checkedTodayFor(todayKey);
    final nextConsumed =
        (item.consumedQuantity - item.consumePerUse).clamp(0.0, double.infinity);
    final updated = item.copyWith(
      consumedQuantity: nextConsumed,
      lastCheckDateKey: todayKey,
      checkedCountToday: currentChecked > 0 ? currentChecked - 1 : 0,
    );
    await _repo.upsert(updated);
    await _load();
  }

  Future<void> _quickRestockSheet(SupplyItem item) async {
    HapticFeedback.mediumImpact();
    final ctrl = TextEditingController(text: SupplyItem.formatQty(item.capacity));
    final addAmount = await showModalBottomSheet<double>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        final palette = isDark ? AppPalette.dark : AppPalette.light;
        final scheme = Theme.of(ctx).colorScheme;
        final text = Theme.of(ctx).textTheme;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            4,
            20,
            MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.add_shopping_cart_rounded, color: scheme.primary, size: 22),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('快速补货 · ${item.name}', style: text.titleMedium),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '当前剩余 ${SupplyItem.formatQty(item.remainingQuantity)} ${item.unit}（标准规格 ${SupplyItem.formatQty(item.capacity)} ${item.unit}）',
                style: text.bodySmall?.copyWith(color: palette.textMuted),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonal(
                      onPressed: () => Navigator.of(ctx).pop(item.capacity),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 46),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(
                        '+1 整份 (${SupplyItem.formatQty(item.capacity)}${item.unit})',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.tonal(
                      onPressed: () => Navigator.of(ctx).pop(item.capacity * 2),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 46),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(
                        '+2 份 (${SupplyItem.formatQty(item.capacity * 2)}${item.unit})',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: ctrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: '自定义补货量',
                        suffixText: item.unit,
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
                  FilledButton(
                    onPressed: () {
                      final v = double.tryParse(ctrl.text.trim()) ?? 0;
                      if (v > 0) Navigator.of(ctx).pop(v);
                    },
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(76, 52),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: const Text('确认', style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
    ctrl.dispose();

    if (addAmount != null && addAmount > 0) {
      HapticFeedback.lightImpact();
      final updated = item.copyWith(
        capacity: item.capacity + addAmount,
        stockedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      await _repo.upsert(updated);
      await _load();
    }
  }

  Future<void> _openEditor({SupplyItem? existing}) async {
    final result = await showModalBottomSheet<SupplyItem>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _SupplyEditSheet(
        existing: existing,
        nextSortOrder: _items.length,
      ),
    );
    if (result != null) {
      await _repo.upsert(result);
      await _load();
    }
  }

  Future<void> _openDetail(SupplyItem item) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetCtx) => _SupplyDetailSheet(
        item: item,
        onRestock: (addAmount) async {
          final updated = item.copyWith(
            capacity: item.capacity + addAmount,
            stockedAtMs: DateTime.now().millisecondsSinceEpoch,
          );
          await _repo.upsert(updated);
          if (sheetCtx.mounted) Navigator.pop(sheetCtx);
          await _load();
        },
        onStocktake: (actualRemaining) async {
          final adj = item.capacity - item.consumedQuantity - actualRemaining;
          final updated = item.copyWith(stocktakeAdjustment: adj);
          await _repo.upsert(updated);
          if (sheetCtx.mounted) Navigator.pop(sheetCtx);
          await _load();
        },
        onEdit: () {
          Navigator.pop(sheetCtx);
          _openEditor(existing: item);
        },
        onDelete: () async {
          await _repo.delete(item.id);
          if (sheetCtx.mounted) Navigator.pop(sheetCtx);
          await _load();
        },
      ),
    );
  }

  String _forecastText(SupplyItem item) {
    final days = item.estimatedDaysLeft;
    if (days == null) {
      return '${SupplyItem.formatQty(item.remainingQuantity)}/${SupplyItem.formatQty(item.capacity)}${item.unit}';
    }
    if (days <= 0) return '已用尽 · 建议立即补货';
    final end = DateTime.now().add(Duration(days: days));
    return '剩 $days 天 · 约 ${end.month}/${end.day} 用完';
  }

  Color _healthColor(SupplyItem item, ColorScheme scheme, AppPalette palette) {
    if (item.remainingQuantity <= 0) return scheme.error;
    if (item.isLowStock || (item.estimatedDaysLeft != null && item.estimatedDaysLeft! <= 5)) {
      return palette.fatColor;
    }
    return scheme.primary;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final lowItems = _items.where((e) => e.isLowStock).toList();
    final visible = _filteredItems;
    final todayKey = SupplyItem.todayDateKey();
    final doneTodayCount = _items.where((e) => e.isDoneTodayFor(todayKey)).length;

    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    return Column(
      children: [
        // 顶部紧凑工具栏：磨砂卡片衬底，在壁纸上保持高对比度清晰可读
        Padding(
          padding: const EdgeInsets.fromLTRB(Dimens.spacing16, 4, Dimens.spacing16, 8),
          child: AppCard(
            borderRadius: 18,
            padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '今日打卡 $doneTodayCount/${_items.length}',
                        style: textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: palette.textStrong,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        '右滑补货 · 左滑撤销',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelSmall?.copyWith(
                          color: palette.textMuted,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: _gridMode ? '切换紧凑列表' : '切换双列磁贴',
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    setState(() => _gridMode = !_gridMode);
                  },
                  icon: Icon(
                    _gridMode ? Icons.view_agenda_outlined : Icons.grid_view_rounded,
                    size: 20,
                    color: palette.textStrong,
                  ),
                  visualDensity: VisualDensity.compact,
                ),
                FilledButton.tonalIcon(
                  onPressed: () => _openEditor(),
                  icon: const Icon(Icons.add_rounded, size: 17),
                  label: const Text('新增'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 34),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                ),
              ],
            ),
          ),
        ),

        // 待补货聚合提醒条（高对比度暖色磨砂底）
        if (lowItems.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(Dimens.spacing16, 0, Dimens.spacing16, 8),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() {
                  _selectedCategory =
                      _selectedCategory == '待补货' ? '全部' : '待补货';
                });
              },
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xE62B1E12)
                      : const Color(0xF2FFF7ED),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isDark
                        ? const Color(0x88F59E0B)
                        : const Color(0x66EA580C),
                    width: 1.0,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.notifications_active_rounded,
                      size: 16,
                      color: isDark
                          ? const Color(0xFFFBBF24)
                          : const Color(0xFFC2410C),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '待补货 (${lowItems.length})：${lowItems.map((e) => e.name).take(3).join('、')}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelMedium?.copyWith(
                          color: isDark
                              ? const Color(0xFFFDE68A)
                              : const Color(0xFF9A3412),
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    Text(
                      _selectedCategory == '待补货' ? '看全部' : '去补货 >',
                      style: textTheme.labelSmall?.copyWith(
                        color: isDark
                            ? const Color(0xFFFBBF24)
                            : const Color(0xFFC2410C),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

        // 分类筛选胶囊
        SizedBox(
          height: 36,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: Dimens.spacing16),
            scrollDirection: Axis.horizontal,
            itemCount: _categories.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final cat = _categories[index];
              final selected = cat == _selectedCategory;
              return ChoiceChip(
                label: Text(cat),
                selected: selected,
                onSelected: (_) {
                  HapticFeedback.selectionClick();
                  setState(() => _selectedCategory = cat);
                },
                selectedColor: scheme.primary.withValues(alpha: 0.22),
                labelStyle: textTheme.labelMedium?.copyWith(
                  color: selected ? scheme.primary : palette.textStrong,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                side: BorderSide(
                  color: selected
                      ? scheme.primary.withValues(alpha: 0.6)
                      : Colors.transparent,
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 8),

        // 列表 / 双列磁贴主体（今日打完的自动归档隐藏，底部可展开查看）
        Expanded(
          child: Builder(
            builder: (context) {
              final activeItems = _selectedCategory == '待补货'
                  ? visible
                  : visible.where((e) => !e.isDoneTodayFor(todayKey)).toList();
              final archivedItems = _selectedCategory == '待补货'
                  ? const <SupplyItem>[]
                  : visible.where((e) => e.isDoneTodayFor(todayKey)).toList();

              if (activeItems.isEmpty && archivedItems.isEmpty) {
                return Center(
                  child: Text(
                    _selectedCategory == '待补货'
                        ? '库存都很充足，暂无待补货物品'
                        : '暂无日用品，点右上角「新增」添加',
                    style: textTheme.bodyMedium?.copyWith(color: palette.textMuted),
                  ),
                );
              }

              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 116),
                children: [
                  if (activeItems.isEmpty && archivedItems.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Column(
                        children: [
                          Icon(Icons.check_circle_outline_rounded,
                              size: 40, color: scheme.primary),
                          const SizedBox(height: 8),
                          Text(
                            '今日日用已全部打卡归档',
                            style: textTheme.titleSmall?.copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '明天 0 点自动恢复待办，也可展开下方已归档列表补货',
                            style: textTheme.bodySmall?.copyWith(
                              color: palette.textMuted,
                            ),
                          ),
                        ],
                      ),
                    )
                  else if (_gridMode)
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: activeItems.length,
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 2,
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                        childAspectRatio: 1.18,
                      ),
                      itemBuilder: (context, i) => _buildGridTile(
                        context,
                        activeItems[i],
                        palette,
                        scheme,
                        todayKey,
                      ),
                    )
                  else
                    for (final item in activeItems)
                      _buildCompactRow(context, item, palette, scheme, todayKey),

                  // 今日已归档折叠栏
                  if (archivedItems.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() => _showArchivedToday = !_showArchivedToday);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: palette.surfaceMuted,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.inventory_2_outlined,
                                size: 16, color: palette.textMuted),
                            const SizedBox(width: 8),
                            Text(
                              '今日已完成已归档 (${archivedItems.length})',
                              style: textTheme.labelLarge?.copyWith(
                                color: palette.textMuted,
                              ),
                            ),
                            const Spacer(),
                            Icon(
                              _showArchivedToday
                                  ? Icons.keyboard_arrow_up_rounded
                                  : Icons.keyboard_arrow_down_rounded,
                              size: 20,
                              color: palette.textMuted,
                            ),
                          ],
                        ),
                      ),
                    ),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      child: _showArchivedToday
                          ? Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Column(
                                children: [
                                  for (final item in archivedItems)
                                    Opacity(
                                      opacity: 0.72,
                                      child: _buildCompactRow(
                                        context,
                                        item,
                                        palette,
                                        scheme,
                                        todayKey,
                                      ),
                                    ),
                                ],
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildCompactRow(
    BuildContext context,
    SupplyItem item,
    AppPalette palette,
    ColorScheme scheme,
    String todayKey,
  ) {
    final text = Theme.of(context).textTheme;
    final healthColor = _healthColor(item, scheme, palette);
    final checkedToday = item.checkedTodayFor(todayKey);
    final done = item.isDoneTodayFor(todayKey);

    return Padding(
      key: ValueKey(item.id),
      padding: const EdgeInsets.only(bottom: 8),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Dismissible(
          key: ValueKey('swipe_${item.id}'),
          direction: DismissDirection.horizontal,
          dismissThresholds: const {
            DismissDirection.startToEnd: 0.32,
            DismissDirection.endToStart: 0.32,
          },
          confirmDismiss: (direction) async {
            if (direction == DismissDirection.startToEnd) {
              await _quickRestockSheet(item);
            } else {
              await _undoOneCheckIn(item);
            }
            return false; // 弹回不移除
          },
          background: Container(
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.only(left: 20),
            decoration: BoxDecoration(
              color: scheme.primary,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              children: [
                Icon(Icons.add_shopping_cart_rounded,
                    color: scheme.onPrimary, size: 20),
                const SizedBox(width: 8),
                Text(
                  '快速补货',
                  style: text.labelLarge?.copyWith(
                    color: scheme.onPrimary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
          secondaryBackground: Container(
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: 20),
            decoration: BoxDecoration(
              color: palette.fatColor,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text(
                  '撤销一次',
                  style: text.labelLarge?.copyWith(
                    color: const Color(0xFF1D1300),
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(width: 8),
                const Icon(Icons.undo_rounded, color: Color(0xFF1D1300), size: 20),
              ],
            ),
          ),
          child: AppCard(
            borderRadius: 18,
            padding: EdgeInsets.zero,
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: () => _openDetail(item),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                child: Row(
                  children: [
                    // 左侧三色健康竖条
                    Container(
                      width: 4,
                      height: 40,
                      decoration: BoxDecoration(
                        color: healthColor,
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  item.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: text.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '${SupplyItem.formatQty(item.remainingQuantity)}/${SupplyItem.formatQty(item.capacity)}${item.unit}',
                                style: text.labelSmall?.copyWith(
                                  color: palette.textMuted,
                                  fontSize: 10.5,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 5),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(99),
                            child: LinearProgressIndicator(
                              value: item.remainingRatio,
                              minHeight: 4,
                              backgroundColor: palette.surfaceMuted,
                              valueColor: AlwaysStoppedAnimation<Color>(healthColor),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              if (item.usesPerDay > 1) ...[
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 1.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: (done ? scheme.primary : palette.fatColor)
                                        .withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '今日 $checkedToday/${item.usesPerDay}次',
                                    style: text.labelSmall?.copyWith(
                                      color: done ? scheme.primary : palette.fatColor,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 10,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                              Expanded(
                                child: Text(
                                  _forecastText(item),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: text.labelSmall?.copyWith(
                                    color: item.isLowStock
                                        ? healthColor
                                        : palette.textMuted,
                                    fontSize: 10.5,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    FilledButton.tonal(
                      onPressed: () => _checkIn(item),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(68, 38),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        backgroundColor: done
                            ? scheme.primary.withValues(alpha: 0.22)
                            : palette.surfaceMuted,
                        foregroundColor: done ? scheme.primary : palette.textStrong,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text(
                        done
                            ? '✓ 已打'
                            : '-${SupplyItem.formatQty(item.consumePerUse)}${item.unit}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGridTile(
    BuildContext context,
    SupplyItem item,
    AppPalette palette,
    ColorScheme scheme,
    String todayKey,
  ) {
    final text = Theme.of(context).textTheme;
    final healthColor = _healthColor(item, scheme, palette);
    final checkedToday = item.checkedTodayFor(todayKey);
    final done = item.isDoneTodayFor(todayKey);
    final days = item.estimatedDaysLeft;

    return AppCard(
      borderRadius: 20,
      padding: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => _openDetail(item),
        onLongPress: () => _quickRestockSheet(item),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: healthColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                days != null
                    ? (days <= 0 ? '已用尽' : '剩 $days 天')
                    : '${SupplyItem.formatQty(item.remainingQuantity)} ${item.unit}',
                style: text.titleMedium?.copyWith(
                  color: item.isLowStock ? healthColor : palette.textStrong,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: item.remainingRatio,
                  minHeight: 4,
                  backgroundColor: palette.surfaceMuted,
                  valueColor: AlwaysStoppedAnimation<Color>(healthColor),
                ),
              ),
              const Spacer(),
              SizedBox(
                width: double.infinity,
                height: 34,
                child: FilledButton.tonal(
                  onPressed: () => _checkIn(item),
                  style: FilledButton.styleFrom(
                    padding: EdgeInsets.zero,
                    backgroundColor: done
                        ? scheme.primary.withValues(alpha: 0.20)
                        : palette.surfaceMuted,
                    foregroundColor: done ? scheme.primary : palette.textStrong,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: Text(
                    done
                        ? '✓ 今日已打卡'
                        : (item.usesPerDay > 1
                            ? '打卡 ($checkedToday/${item.usesPerDay}) -${SupplyItem.formatQty(item.consumePerUse)}${item.unit}'
                            : '打卡 -${SupplyItem.formatQty(item.consumePerUse)}${item.unit}'),
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SupplyDetailSheet extends StatefulWidget {
  final SupplyItem item;
  final Future<void> Function(double addAmount) onRestock;
  final Future<void> Function(double actualRemaining) onStocktake;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _SupplyDetailSheet({
    required this.item,
    required this.onRestock,
    required this.onStocktake,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  State<_SupplyDetailSheet> createState() => _SupplyDetailSheetState();
}

class _SupplyDetailSheetState extends State<_SupplyDetailSheet> {
  late final TextEditingController _restockCtrl;
  late final TextEditingController _stocktakeCtrl;

  @override
  void initState() {
    super.initState();
    _restockCtrl = TextEditingController(
      text: SupplyItem.formatQty(widget.item.capacity),
    );
    _stocktakeCtrl = TextEditingController(
      text: SupplyItem.formatQty(widget.item.remainingQuantity),
    );
  }

  @override
  void dispose() {
    _restockCtrl.dispose();
    _stocktakeCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final text = Theme.of(context).textTheme;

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
                  child: Text(widget.item.name, style: text.titleLarge),
                ),
                IconButton(
                  onPressed: widget.onEdit,
                  icon: const Icon(Icons.edit_outlined),
                ),
                IconButton(
                  onPressed: widget.onDelete,
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ],
            ),
            Text(
              '分类：${widget.item.category} · 每次 ${SupplyItem.formatQty(widget.item.consumePerUse)}${widget.item.unit} × 每日 ${widget.item.usesPerDay} 次 · 今日已打 ${widget.item.checkedTodayFor(SupplyItem.todayDateKey())}/${widget.item.usesPerDay} 次',
              style: text.bodySmall?.copyWith(color: palette.textMuted),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _restockCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: '补货数量',
                      suffixText: widget.item.unit,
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
                FilledButton(
                  onPressed: () {
                    final v = double.tryParse(_restockCtrl.text.trim()) ?? 0;
                    if (v > 0) widget.onRestock(v);
                  },
                  child: const Text('补货'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _stocktakeCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: '盘点实际剩余量',
                      suffixText: widget.item.unit,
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
                FilledButton.tonal(
                  onPressed: () {
                    final v = double.tryParse(_stocktakeCtrl.text.trim());
                    if (v != null && v >= 0) widget.onStocktake(v);
                  },
                  child: const Text('校准'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SupplyEditSheet extends StatefulWidget {
  final SupplyItem? existing;
  final int nextSortOrder;

  const _SupplyEditSheet({
    this.existing,
    required this.nextSortOrder,
  });

  @override
  State<_SupplyEditSheet> createState() => _SupplyEditSheetState();
}

class _SupplyEditSheetState extends State<_SupplyEditSheet> {
  static const _cats = ['补剂', '食品', '饮品', '日用'];

  late final TextEditingController _nameCtrl;
  late final TextEditingController _unitCtrl;
  late final TextEditingController _capacityCtrl;
  late final TextEditingController _consumeCtrl;
  late final TextEditingController _usesCtrl;
  late final TextEditingController _thresholdCtrl;
  late String _category;
  String? _linkedFoodId;
  double? _gramsPerUnit;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _unitCtrl = TextEditingController(text: e?.unit ?? 'g');
    _capacityCtrl = TextEditingController(
      text: e != null ? SupplyItem.formatQty(e.capacity) : '1000',
    );
    _consumeCtrl = TextEditingController(
      text: e != null ? SupplyItem.formatQty(e.consumePerUse) : '30',
    );
    _usesCtrl = TextEditingController(text: (e?.usesPerDay ?? 1).toString());
    _thresholdCtrl = TextEditingController(
      text: e != null ? SupplyItem.formatQty(e.thresholdQuantity) : '150',
    );
    _category = (e != null && _cats.contains(e.category)) ? e.category : '补剂';
    _linkedFoodId = e?.linkedFoodId;
    _gramsPerUnit = e?.gramsPerUnit;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _unitCtrl.dispose();
    _capacityCtrl.dispose();
    _consumeCtrl.dispose();
    _usesCtrl.dispose();
    _thresholdCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickFromFoodLibrary() async {
    HapticFeedback.lightImpact();
    final picked = await showModalBottomSheet<FoodLibraryItem>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => const _FoodLibraryPickerSheet(),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _nameCtrl.text = picked.name;
      _linkedFoodId = picked.id;
      if (picked.isSupplement || picked.category == '补给品') {
        _category = '补剂';
      } else if (picked.category.contains('饮') || picked.baseUnit == 'ml') {
        _category = '饮品';
      } else {
        _category = '食品';
      }

      final primary = picked.primaryServing;
      if (primary != null && primary.grams > 0) {
        final match = RegExp(r'^(\d+(?:\.\d+)?)\s*(.*)$')
            .firstMatch(primary.label.trim());
        final baseQty = match != null
            ? (double.tryParse(match.group(1)!) ?? 1.0)
            : 1.0;
        final unitName = match != null
            ? match.group(2)!.trim()
            : primary.label.trim();
        const discreteUnits = [
          '片', '粒', '颗', '袋', '瓶', '支', '根', '个', '盒', '罐', '包', '条', '块',
        ];
        if (discreteUnits.contains(unitName) && baseQty > 0) {
          _unitCtrl.text = unitName;
          _consumeCtrl.text = SupplyItem.formatQty(baseQty);
          _gramsPerUnit = primary.grams / baseQty;
          _capacityCtrl.text = SupplyItem.formatQty(baseQty * 30);
          _thresholdCtrl.text = SupplyItem.formatQty(baseQty * 5);
        } else {
          _unitCtrl.text = picked.baseUnit;
          _consumeCtrl.text = SupplyItem.formatQty(primary.grams);
          _gramsPerUnit = null;
          _capacityCtrl.text = SupplyItem.formatQty(primary.grams * 30);
          _thresholdCtrl.text = SupplyItem.formatQty(primary.grams * 5);
        }
      } else {
        _unitCtrl.text = picked.baseUnit;
        _gramsPerUnit = null;
        _consumeCtrl.text = picked.baseUnit == 'ml' ? '250' : '30';
        _capacityCtrl.text = picked.baseUnit == 'ml' ? '3000' : '1000';
        _thresholdCtrl.text = picked.baseUnit == 'ml' ? '500' : '150';
      }
    });
  }

  void _save() {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) return;
    final cap = double.tryParse(_capacityCtrl.text.trim()) ?? 0;
    final perUse = double.tryParse(_consumeCtrl.text.trim()) ?? 1;
    final uses = int.tryParse(_usesCtrl.text.trim()) ?? 1;
    final threshold = double.tryParse(_thresholdCtrl.text.trim()) ?? 0;
    final unit = _unitCtrl.text.trim().isEmpty ? '份' : _unitCtrl.text.trim();
    final e = widget.existing;
    final item = SupplyItem(
      id: e?.id ?? 'sup_${DateTime.now().millisecondsSinceEpoch}',
      name: name,
      category: _category,
      unit: unit,
      capacity: cap > 0 ? cap : 100,
      consumePerUse: perUse > 0 ? perUse : 1,
      usesPerDay: uses > 0 ? uses : 1,
      thresholdQuantity: threshold >= 0 ? threshold : 0,
      consumedQuantity: e?.consumedQuantity ?? 0,
      stocktakeAdjustment: e?.stocktakeAdjustment ?? 0,
      sortOrder: e?.sortOrder ?? widget.nextSortOrder,
      stockedAtMs: e?.stockedAtMs ?? DateTime.now().millisecondsSinceEpoch,
      lastCheckDateKey: e?.lastCheckDateKey ?? '',
      checkedCountToday: e?.checkedCountToday ?? 0,
      linkedFoodId: _linkedFoodId,
      gramsPerUnit: _gramsPerUnit,
    );
    Navigator.of(context).pop(item);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final text = Theme.of(context).textTheme;

    InputDecoration dec(String label) => InputDecoration(
          labelText: label,
          filled: true,
          fillColor: palette.surfaceMuted,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide.none,
          ),
        );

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
                Text(
                  widget.existing == null ? '新增日用 / 补剂' : '编辑日用',
                  style: text.titleMedium,
                ),
                const Spacer(),
                FilledButton.tonalIcon(
                  onPressed: _pickFromFoodLibrary,
                  icon: const Icon(Icons.menu_book_rounded, size: 16),
                  label: const Text(
                    '从食物库选',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 34),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_linkedFoodId != null && _linkedFoodId!.isNotEmpty) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: Theme.of(context)
                      .colorScheme
                      .primary
                      .withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.link_rounded,
                      size: 16,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _gramsPerUnit != null && _gramsPerUnit! > 0
                            ? '已绑定食物库 · 记餐自动按 ${SupplyItem.formatQty(_gramsPerUnit!)}g/${_unitCtrl.text.trim().isEmpty ? '份' : _unitCtrl.text.trim()} 折算扣减'
                            : '已绑定食物库 · 记餐自动扣减库存（改名也不断开）',
                        style: text.labelSmall?.copyWith(
                          color: Theme.of(context).colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    InkWell(
                      onTap: () => setState(() {
                        _linkedFoodId = null;
                        _gramsPerUnit = null;
                      }),
                      child: Icon(
                        Icons.close_rounded,
                        size: 16,
                        color: palette.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            TextField(controller: _nameCtrl, decoration: dec('名称（如 乳清蛋白粉 / 维D3）')),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              children: _cats.map((c) {
                return ChoiceChip(
                  label: Text(c),
                  selected: _category == c,
                  onSelected: (_) => setState(() => _category = c),
                );
              }).toList(),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _capacityCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: dec('总容量'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(controller: _unitCtrl, decoration: dec('单位 (g/片/瓶)')),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _consumeCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: dec('每次消耗'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _usesCtrl,
                    keyboardType: TextInputType.number,
                    decoration: dec('每日次数'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _thresholdCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: dec('预警阈值'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                onPressed: _save,
                style: FilledButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: const Text('保存', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FoodLibraryPickerSheet extends StatefulWidget {
  const _FoodLibraryPickerSheet();

  @override
  State<_FoodLibraryPickerSheet> createState() => _FoodLibraryPickerSheetState();
}

class _FoodLibraryPickerSheetState extends State<_FoodLibraryPickerSheet> {
  static const _tabs = [
    ('common', '常用'),
    ('custom', '我的自建'),
    ('supplement', '补给品'),
    ('all', '全部食物'),
  ];

  final _searchCtrl = TextEditingController();
  String _filterKey = 'common';
  List<FoodLibraryItem> _items = const [];
  List<({String? code, String name, DateTime at})>? _historyCache;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<List<({String? code, String name, DateTime at})>> _getHistory() async {
    if (_historyCache != null) return _historyCache!;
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
            ),
      ];
      return _historyCache!;
    } catch (_) {
      return const [];
    }
  }

  Future<void> _load() async {
    final q = _searchCtrl.text.trim();
    if (q.isEmpty && _filterKey == 'common') {
      final common =
          await CnFoodDataSource.instance.buildCommonLayer(await _getHistory());
      final seen = <String>{};
      final combined = <FoodLibraryItem>[];
      for (final item in [
        ...common.favorites,
        ...common.recent,
        ...common.frequent,
      ]) {
        if (seen.add(item.id)) combined.add(item);
      }
      final list = combined.isNotEmpty
          ? combined
          : await CnFoodDataSource.instance.browse(
              filterKey: 'supplement',
              limit: 60,
            );
      if (!mounted) return;
      setState(() {
        _items = list;
        _loading = false;
      });
      return;
    }

    final effectiveFilter = (q.isNotEmpty &&
            (_filterKey == 'common' || _filterKey == 'custom'))
        ? 'all'
        : _filterKey;
    var list = await CnFoodDataSource.instance.browse(
      query: q,
      filterKey: effectiveFilter,
      limit: 80,
    );
    if (q.isEmpty && _filterKey == 'custom' && list.isEmpty) {
      list = await CnFoodDataSource.instance.browse(
        filterKey: 'supplement',
        limit: 80,
      );
    }
    if (!mounted) return;
    setState(() {
      _items = list;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return DraggableScrollableSheet(
      initialChildSize: 0.78,
      minChildSize: 0.5,
      maxChildSize: 0.92,
      expand: false,
      builder: (context, scrollCtrl) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('从食物库选择物品', style: text.titleMedium),
                const SizedBox(height: 8),
                TextField(
                  controller: _searchCtrl,
                  onChanged: (_) => _load(),
                  decoration: InputDecoration(
                    hintText: '搜索自建食物、补剂或饮品...',
                    prefixIcon:
                        Icon(Icons.search_rounded, color: palette.textMuted),
                    filled: true,
                    fillColor: palette.surfaceMuted,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: _tabs.map((t) {
                    final selected = _filterKey == t.$1;
                    return ChoiceChip(
                      label: Text(t.$2),
                      selected: selected,
                      selectedColor: scheme.primary.withValues(alpha: 0.2),
                      onSelected: (_) {
                        HapticFeedback.selectionClick();
                        setState(() => _filterKey = t.$1);
                        _load();
                      },
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _items.isEmpty
                    ? Center(
                        child: Text(
                          '暂无匹配物品，可直接返回自定义填写',
                          style: text.bodyMedium
                              ?.copyWith(color: palette.textMuted),
                        ),
                      )
                    : ListView.separated(
                        controller: scrollCtrl,
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                        itemCount: _items.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, i) {
                          final item = _items[i];
                          final primary = item.primaryServing;
                          final sub = primary != null
                              ? '${item.category} · 常用 ${primary.label} (${SupplyItem.formatQty(primary.grams)}${item.baseUnit})'
                              : '${item.category} · ${item.kcal100.round()}千卡/100${item.baseUnit}';
                          return AppCard(
                            borderRadius: 16,
                            padding: EdgeInsets.zero,
                            child: ListTile(
                              title: Text(
                                item.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              subtitle: Text(
                                sub,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.labelSmall
                                    ?.copyWith(color: palette.textMuted),
                              ),
                              trailing: Icon(
                                Icons.add_circle_outline_rounded,
                                color: scheme.primary,
                              ),
                              onTap: () {
                                HapticFeedback.selectionClick();
                                Navigator.of(context).pop(item);
                              },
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
