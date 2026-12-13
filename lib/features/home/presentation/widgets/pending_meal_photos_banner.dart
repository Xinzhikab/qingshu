import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/features/add_meal/presentation/screens/bulk_add_screen.dart';
import 'package:opennutritracker/features/food_library/presentation/food_library_page.dart';
import 'package:opennutritracker/features/home/data/pending_meal_photo_store.dart';

/// 首页「待补记」横幅：仅当设置开启「先拍后记」且有暂存照片时展示。
class PendingMealPhotosBanner extends StatefulWidget {
  final bool usesImperialUnits;

  const PendingMealPhotosBanner({
    super.key,
    required this.usesImperialUnits,
  });

  @override
  State<PendingMealPhotosBanner> createState() =>
      _PendingMealPhotosBannerState();
}

class _PendingMealPhotosBannerState extends State<PendingMealPhotosBanner> {
  bool _enabled = false;
  List<PendingMealPhoto> _items = const [];

  @override
  void initState() {
    super.initState();
    PendingMealPhotoStore.revision.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    PendingMealPhotoStore.revision.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final enabled = await PendingMealPhotoStore.isEnabled();
    final items = enabled
        ? await PendingMealPhotoStore.loadAll()
        : const <PendingMealPhoto>[];
    if (!mounted) return;
    setState(() {
      _enabled = enabled;
      _items = items;
    });
  }

  void _openQueueSheet() {
    HapticFeedback.lightImpact();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _PendingMealQueueSheet(
        usesImperialUnits: widget.usesImperialUnits,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_enabled || _items.isEmpty) return const SizedBox.shrink();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Dimens.spacing16,
        2,
        Dimens.spacing16,
        8,
      ),
      child: AppCard(
        borderRadius: 18,
        padding: EdgeInsets.zero,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: _openQueueSheet,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Row(
              children: [
                // 最多展示 2 张缩略图叠放
                SizedBox(
                  width: _items.length > 1 ? 52 : 40,
                  height: 40,
                  child: Stack(
                    children: [
                      for (var i = 0; i < _items.length.clamp(0, 2); i++)
                        Positioned(
                          left: i * 12.0,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: palette.surfaceMuted,
                                border: Border.all(
                                  color: palette.surface,
                                  width: 1.5,
                                ),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: File(_items[i].imagePath).existsSync()
                                  ? Image.file(
                                      File(_items[i].imagePath),
                                      fit: BoxFit.cover,
                                    )
                                  : Icon(
                                      Icons.photo_camera_outlined,
                                      size: 18,
                                      color: palette.textMuted,
                                    ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '待补记照片（${_items.length}）',
                        style: text.titleSmall?.copyWith(
                          color: palette.textStrong,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        '点此查看照片并补录到对应餐次',
                        style: text.bodySmall?.copyWith(
                          color: palette.textMuted,
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    '去补记',
                    style: text.labelSmall?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w700,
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
}

class _PendingMealQueueSheet extends StatefulWidget {
  final bool usesImperialUnits;

  const _PendingMealQueueSheet({required this.usesImperialUnits});

  @override
  State<_PendingMealQueueSheet> createState() => _PendingMealQueueSheetState();
}

class _PendingMealQueueSheetState extends State<_PendingMealQueueSheet> {
  List<PendingMealPhoto> _items = const [];

  @override
  void initState() {
    super.initState();
    PendingMealPhotoStore.revision.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    PendingMealPhotoStore.revision.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final items = await PendingMealPhotoStore.loadAll();
    if (!mounted) return;
    setState(() => _items = items);
    if (items.isEmpty && mounted) {
      Navigator.of(context).pop();
    }
  }

  String _formatTime(DateTime dt) {
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '${dt.month}/${dt.day} $hh:$mm';
  }

  void _previewPhoto(PendingMealPhoto item) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(16),
        child: Stack(
          children: [
            InteractiveViewer(
              child: Image.file(File(item.imagePath), fit: BoxFit.contain),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: IconButton.filled(
                onPressed: () => Navigator.of(ctx).pop(),
                icon: const Icon(Icons.close_rounded),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.72,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  '待补记照片（${_items.length}）',
                  style: text.titleMedium?.copyWith(
                    color: palette.textStrong,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                Text(
                  '点击缩略图可放大',
                  style: text.labelSmall?.copyWith(color: palette.textMuted),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: _items.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, index) {
                  final item = _items[index];
                  final fileExists = File(item.imagePath).existsSync();
                  return AppCard(
                    borderRadius: 18,
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            GestureDetector(
                              onTap: fileExists ? () => _previewPhoto(item) : null,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: SizedBox(
                                  width: 64,
                                  height: 64,
                                  child: fileExists
                                      ? Image.file(
                                          File(item.imagePath),
                                          fit: BoxFit.cover,
                                        )
                                      : Container(
                                          color: palette.surfaceMuted,
                                          child: Icon(
                                            Icons.broken_image_outlined,
                                            color: palette.textMuted,
                                          ),
                                        ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: scheme.primary
                                              .withValues(alpha: 0.14),
                                          borderRadius:
                                              BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          item.mealTypeLabel,
                                          style: text.labelSmall?.copyWith(
                                            color: scheme.primary,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        _formatTime(item.capturedAt),
                                        style: text.labelSmall?.copyWith(
                                          color: palette.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (item.note.isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      item.note,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: text.bodySmall?.copyWith(
                                        color: palette.textStrong,
                                      ),
                                    ),
                                  ] else ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      '拍完暂存，补记后可点右侧勾选清除',
                                      style: text.bodySmall?.copyWith(
                                        color: palette.textMuted,
                                        fontSize: 11.5,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: '已记好 / 移除',
                              onPressed: () async {
                                HapticFeedback.lightImpact();
                                await PendingMealPhotoStore.remove(item.id);
                              },
                              icon: Icon(
                                Icons.check_circle_outline_rounded,
                                color: scheme.primary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton.tonalIcon(
                                onPressed: () {
                                  HapticFeedback.lightImpact();
                                  Navigator.of(context).pop();
                                  Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => FoodLibraryPage(
                                        targetDay: item.capturedAt,
                                        initialMealType: item.mealType,
                                      ),
                                    ),
                                  );
                                },
                                icon: const Icon(Icons.eco_rounded, size: 15),
                                label: const Text('食物库'),
                                style: FilledButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                  minimumSize: const Size(0, 38),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: FilledButton.tonalIcon(
                                onPressed: () {
                                  HapticFeedback.lightImpact();
                                  Navigator.of(context).pop();
                                  Navigator.of(context).pushNamed(
                                    NavigationOptions.bulkAddRoute,
                                    arguments: BulkAddScreenArguments(
                                      item.mealType,
                                      item.capturedAt,
                                      widget.usesImperialUnits,
                                    ),
                                  );
                                },
                                icon: const Icon(
                                  Icons.edit_note_rounded,
                                  size: 16,
                                ),
                                label: const Text('文字记'),
                                style: FilledButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                  minimumSize: const Size(0, 38),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                              ),
                            ),
                            if (fileExists) ...[
                              const SizedBox(width: 6),
                              Expanded(
                                child: FilledButton.icon(
                                  onPressed: () {
                                    HapticFeedback.lightImpact();
                                    Navigator.of(context).pop();
                                    Navigator.of(context).pushNamed(
                                      NavigationOptions.bulkAddRoute,
                                      arguments: BulkAddScreenArguments(
                                        item.mealType,
                                        item.capturedAt,
                                        widget.usesImperialUnits,
                                        initialPhotoPath: item.imagePath,
                                        pendingPhotoId: item.id,
                                      ),
                                    );
                                  },
                                  icon: const Icon(
                                    Icons.auto_awesome_rounded,
                                    size: 15,
                                  ),
                                  label: const Text('AI 识图'),
                                  style: FilledButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 8),
                                    minimumSize: const Size(0, 38),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
