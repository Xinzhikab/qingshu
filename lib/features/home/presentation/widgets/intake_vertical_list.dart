import 'package:auto_size_text/auto_size_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/data/repository/recipe_repository.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/tracked_day_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_profiles_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/copy_dialog.dart';
import 'package:opennutritracker/core/presentation/widgets/copy_to_profile_sheet.dart';
import 'package:opennutritracker/core/presentation/widgets/delete_all_dialog.dart';
import 'package:opennutritracker/core/presentation/widgets/delete_dialog.dart';
import 'package:opennutritracker/core/presentation/widgets/intake_card.dart';
import 'package:opennutritracker/core/presentation/widgets/share_qr_dialog.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/core/utils/vertical_list_popup_menu_selections.dart';
import 'package:opennutritracker/features/add_meal/presentation/add_meal_type.dart';
import 'package:opennutritracker/features/food_library/presentation/food_library_page.dart';
import 'package:opennutritracker/features/diary/presentation/widgets/diary_sort_type.dart';
import 'package:opennutritracker/features/home/domain/entity/shared_meal_payload.dart';
import 'package:opennutritracker/features/home/presentation/screens/import_meal_scanner_screen.dart';
import 'package:opennutritracker/features/home/presentation/widgets/shared_meal_import_dialogs.dart';
import 'package:opennutritracker/features/home/presentation/widgets/shared_meal_importer.dart';
import 'package:opennutritracker/generated/l10n.dart';

class IntakeVerticalList extends StatefulWidget {
  final DateTime day;
  final String title;
  final IconData listIcon;
  final AddMealType addMealType;
  final List<IntakeEntity> intakeList;
  final bool usesImperialUnits;
  final bool showMealMacros;
  final Function(IntakeEntity intake, TrackedDayEntity? trackedDayEntity)
  onDeleteIntakeCallback;
  final Function(BuildContext, IntakeEntity)? onItemLongPressedCallback;
  final Function(bool)? onItemDragCallback;
  final Function(BuildContext, IntakeEntity, bool)? onItemTappedCallback;
  final Function(IntakeEntity intake, TrackedDayEntity? trackedDayEntity,
      AddMealType? type)? onCopyIntakeCallback;
  final TrackedDayEntity? trackedDayEntity;
  // #150: optional recommended kcal target for this meal section. When
  // supplied and > 0, the section header shows "consumed / target kcal" so
  // someone scanning the day can see at a glance whether breakfast (or any
  // other meal) sat inside the share they had planned for it.
  final double? mealKcalTarget;

  /// Current sort applied to [intakeList]. When non-null (and
  /// [onSortTypeChanged] is also provided), a small sort menu is rendered in
  /// the section header. Callers are responsible for sorting [intakeList]
  /// before it reaches the widget — this field only drives the menu's
  /// highlighted selection.
  final DiarySortType? sortType;

  /// Called when the user picks a new sort option from the section header.
  /// When null, the sort menu is hidden.
  final ValueChanged<DiarySortType>? onSortTypeChanged;

  const IntakeVerticalList({
    super.key,
    required this.day,
    required this.title,
    required this.listIcon,
    required this.addMealType,
    required this.intakeList,
    required this.usesImperialUnits,
    this.showMealMacros = true,
    required this.onDeleteIntakeCallback,
    this.onItemLongPressedCallback,
    this.onItemDragCallback,
    this.onItemTappedCallback,
    this.onCopyIntakeCallback,
    this.trackedDayEntity,
    this.mealKcalTarget,
    this.sortType,
    this.onSortTypeChanged,
  });

  /// Whether a meal section is rendered on Home and in the Diary. A 0 % share
  /// hides an empty section the user opted out of (OMAD, two-meal), but one
  /// that already holds intakes always shows: otherwise those entries count
  /// toward the day's totals with no way to see, edit or delete them (#1305).
  static bool isShown({
    required int sharePct,
    required List<IntakeEntity> intakes,
  }) =>
      sharePct > 0 || intakes.isNotEmpty;

  @override
  State<IntakeVerticalList> createState() => _IntakeVerticalListState();
}

class _IntakeVerticalListState extends State<IntakeVerticalList> {
  bool _expanded = false;

  double get totalKcal {
    return widget.intakeList
        .fold(0, (previousValue, element) => previousValue + element.totalKcal);
  }

  double get totalCarbsGram {
    return widget.intakeList
        .fold(0, (previousValue, element) => previousValue + element.totalCarbsGram);
  }

  double get totalFatsGram {
    return widget.intakeList
        .fold(0, (previousValue, element) => previousValue + element.totalFatsGram);
  }

  double get totalProteinsGram {
    return widget.intakeList
        .fold(0, (previousValue, element) => previousValue + element.totalProteinsGram);
  }

  (IconData, Color, Color) _mealBadgeStyle(AddMealType type) {
    return switch (type) {
      AddMealType.breakfastType => (
        Icons.wb_twilight_rounded,
        const Color(0xFFF59E0B),
        const Color(0xFFFBBF24),
      ),
      AddMealType.lunchType => (
        Icons.wb_sunny_rounded,
        const Color(0xFF10B981),
        const Color(0xFF34D399),
      ),
      AddMealType.dinnerType => (
        Icons.nights_stay_rounded,
        const Color(0xFF6366F1),
        const Color(0xFF818CF8),
      ),
      AddMealType.snackType => (
        Icons.cookie_rounded,
        const Color(0xFFFB923C),
        const Color(0xFFF472B6),
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final accent = Theme.of(context).colorScheme.primary;
    final textTheme = Theme.of(context).textTheme;
    final isEmpty = widget.intakeList.isEmpty;
    final (mealIcon, badgeStart, badgeEnd) = _mealBadgeStyle(widget.addMealType);
    final targetKcalText = widget.mealKcalTarget != null && widget.mealKcalTarget! > 0
        ? '${totalKcal.round()} / ${widget.mealKcalTarget!.round()} 千卡'
        : (totalKcal > 0 ? '${totalKcal.round()} 千卡' : '暂无记录');
    final totalMacroGrams = totalProteinsGram + totalCarbsGram + totalFatsGram;

    return Padding(
      padding: const EdgeInsets.fromLTRB(Dimens.spacing16, 0, Dimens.spacing16, 10),
      child: AppCard(
        borderRadius: 20,
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              borderRadius: BorderRadius.vertical(
                top: const Radius.circular(20),
                bottom: Radius.circular(isEmpty || !_expanded ? 20 : 0),
              ),
              onTap: () {
                if (isEmpty) {
                  HapticFeedback.lightImpact();
                  _onPlaceholderCardTapped(context);
                } else {
                  HapticFeedback.selectionClick();
                  setState(() => _expanded = !_expanded);
                }
              },
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                badgeStart.withValues(alpha: isDark ? 0.28 : 0.20),
                                badgeEnd.withValues(alpha: isDark ? 0.16 : 0.12),
                              ],
                            ),
                            borderRadius: BorderRadius.circular(13),
                            border: Border.all(
                              color: badgeStart.withValues(alpha: 0.30),
                              width: 0.8,
                            ),
                          ),
                          child: Icon(mealIcon, size: 20, color: badgeStart),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: AutoSizeText(
                                      widget.title,
                                      maxLines: 1,
                                      minFontSize: 14,
                                      overflow: TextOverflow.ellipsis,
                                      style: textTheme.titleMedium?.copyWith(
                                        color: palette.textStrong,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  if (!isEmpty) ...[
                                    const SizedBox(width: 6),
                                    Text(
                                      '(${widget.intakeList.length})',
                                      style: textTheme.labelMedium
                                          ?.copyWith(color: palette.textMuted),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                targetKcalText,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.bodySmall?.copyWith(
                                  color: isEmpty ? palette.textMuted : accent,
                                  fontWeight:
                                      isEmpty ? FontWeight.w500 : FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (widget.onSortTypeChanged != null && totalKcal > 0)
                          _buildSortMenu(context),
                        if (!isEmpty)
                          Semantics(
                            identifier: 'intake-section-menu',
                            container: true,
                            child: SizedBox(
                              width: 34,
                              height: 34,
                              child: IconButton(
                                onPressed: () {
                                  HapticFeedback.lightImpact();
                                  _showMealActionsSheet(context);
                                },
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                                icon: Icon(
                                  Icons.more_vert_rounded,
                                  color: palette.textMuted,
                                  size: 20,
                                ),
                              ),
                            ),
                          ),
                        const SizedBox(width: 4),
                        IconButton.filledTonal(
                          onPressed: () {
                            HapticFeedback.lightImpact();
                            _onPlaceholderCardTapped(context);
                          },
                          icon: const Icon(Icons.add_rounded, size: 19),
                          tooltip: S.of(context).addToSectionLabel(widget.title),
                          style: IconButton.styleFrom(
                            minimumSize: const Size(36, 36),
                            fixedSize: const Size(36, 36),
                            padding: EdgeInsets.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            backgroundColor: accent.withValues(alpha: 0.14),
                            foregroundColor: accent,
                          ),
                        ),
                        if (!isEmpty) ...[
                          const SizedBox(width: 4),
                          SizedBox(
                            width: 20,
                            child: Icon(
                              _expanded
                                  ? Icons.keyboard_arrow_up_rounded
                                  : Icons.keyboard_arrow_down_rounded,
                              size: 20,
                              color: palette.textMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (widget.showMealMacros && !isEmpty && totalMacroGrams > 0) ...[
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: SizedBox(
                          height: 3.5,
                          child: Row(
                            children: [
                              if (totalProteinsGram > 0)
                                Expanded(
                                  flex: totalProteinsGram.round().clamp(1, 9999),
                                  child: Container(
                                    color: palette.proteinColor.withValues(
                                      alpha: isDark ? 0.52 : 0.45,
                                    ),
                                  ),
                                ),
                              if (totalCarbsGram > 0)
                                Expanded(
                                  flex: totalCarbsGram.round().clamp(1, 9999),
                                  child: Container(
                                    color: palette.carbsColor.withValues(
                                      alpha: isDark ? 0.52 : 0.45,
                                    ),
                                  ),
                                ),
                              if (totalFatsGram > 0)
                                Expanded(
                                  flex: totalFatsGram.round().clamp(1, 9999),
                                  child: Container(
                                    color: palette.fatColor.withValues(
                                      alpha: isDark ? 0.52 : 0.45,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _MealMacroDot(
                            color: palette.proteinColor.withValues(alpha: 0.65),
                            label: '蛋白质',
                            value: '${totalProteinsGram.round()}g',
                            palette: palette,
                          ),
                          _MealMacroDot(
                            color: palette.carbsColor.withValues(alpha: 0.65),
                            label: '碳水',
                            value: '${totalCarbsGram.round()}g',
                            palette: palette,
                          ),
                          _MealMacroDot(
                            color: palette.fatColor.withValues(alpha: 0.65),
                            label: '脂肪',
                            value: '${totalFatsGram.round()}g',
                            palette: palette,
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            AnimatedSize(
              alignment: Alignment.topCenter,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: (!isEmpty && _expanded)
                  ? Column(
                      children: [
                        Divider(
                          height: 1,
                          indent: 14,
                          endIndent: 14,
                          color: palette.border.withValues(alpha: 0.45),
                        ),
                        for (int i = 0; i < widget.intakeList.length; i++) ...[
                          _buildSwipeableIntakeRow(
                            context,
                            widget.intakeList[i],
                            palette,
                          ),
                          if (i < widget.intakeList.length - 1)
                            Divider(
                              height: 1,
                              indent: 66,
                              endIndent: 14,
                              color: palette.border.withValues(alpha: 0.35),
                            ),
                        ],
                      ],
                    )
                  : const SizedBox(width: double.infinity, height: 0),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSwipeableIntakeRow(
    BuildContext context,
    IntakeEntity intake,
    AppPalette palette,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return ClipRect(
      child: Dismissible(
        key: ValueKey('swipe_intake_${intake.id}'),
        direction: DismissDirection.horizontal,
        dismissThresholds: const {
          DismissDirection.startToEnd: 0.28,
          DismissDirection.endToStart: 0.28,
        },
        confirmDismiss: (direction) async {
          if (direction == DismissDirection.startToEnd) {
            HapticFeedback.lightImpact();
            widget.onItemTappedCallback?.call(
              context,
              intake,
              widget.usesImperialUnits,
            );
          } else {
            HapticFeedback.mediumImpact();
            final ok = await showDialog<bool>(
              context: context,
              builder: (_) => const DeleteDialog(),
            );
            if (ok == true) {
              widget.onDeleteIntakeCallback(intake, widget.trackedDayEntity);
            }
          }
          return false;
        },
        background: Container(
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.only(left: 20),
          color: scheme.primary,
          child: Row(
            children: [
              Icon(Icons.edit_outlined, color: scheme.onPrimary, size: 19),
              const SizedBox(width: 6),
              Text(
                '编辑',
                style: text.labelLarge?.copyWith(
                  color: scheme.onPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        secondaryBackground: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 20),
          color: scheme.error,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Text(
                '删除',
                style: text.labelLarge?.copyWith(
                  color: scheme.onError,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                Icons.delete_outline_rounded,
                color: scheme.onError,
                size: 19,
              ),
            ],
          ),
        ),
        child: IntakeCard(
          key: ValueKey(intake.id),
          intake: intake,
          onItemLongPressed: widget.onItemLongPressedCallback,
          onItemTapped: widget.onItemTappedCallback,
          firstListElement: false,
          usesImperialUnits: widget.usesImperialUnits,
          sortType: widget.sortType,
          compact: true,
        ),
      ),
    );
  }

  Future<void> _showMealActionsSheet(BuildContext context) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    final selection = await showModalBottomSheet<VerticalListPopupMenuSelections>(
      context: context,
      backgroundColor: palette.surface,
      useSafeArea: true,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) {
        Widget actionTile({
          required VerticalListPopupMenuSelections value,
          required IconData icon,
          required Color color,
          required String title,
          String? subtitle,
          bool destructive = false,
          String? semanticsId,
        }) {
          final tile = ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 2,
            ),
            leading: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            title: Text(
              title,
              style: text.bodyLarge?.copyWith(
                color: destructive ? scheme.error : palette.textStrong,
                fontWeight: FontWeight.w600,
              ),
            ),
            subtitle: subtitle != null
                ? Text(
                    subtitle,
                    style: text.bodySmall?.copyWith(color: palette.textMuted),
                  )
                : null,
            onTap: () {
              HapticFeedback.selectionClick();
              Navigator.of(sheetCtx).pop(value);
            },
          );
          return semanticsId != null
              ? Semantics(identifier: semanticsId, child: tile)
              : tile;
        }

        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  '${widget.title}操作',
                  style: text.titleMedium?.copyWith(
                    color: palette.textStrong,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (widget.onCopyIntakeCallback != null && totalKcal > 0)
                actionTile(
                  value: VerticalListPopupMenuSelections.onCopy,
                  icon: Icons.copy_all_rounded,
                  color: scheme.primary,
                  title: S.of(context).dialogCopyLabel,
                  subtitle: '将本餐所有食物复制到其他餐次',
                ),
              if (totalKcal > 0)
                actionTile(
                  value: VerticalListPopupMenuSelections.onShare,
                  icon: Icons.qr_code_2_rounded,
                  color: const Color(0xFF5B8DEF),
                  title: S.of(context).shareMealLabel,
                  subtitle: '生成二维码分享给好友或对象',
                ),
              actionTile(
                value: VerticalListPopupMenuSelections.onImport,
                icon: Icons.qr_code_scanner_rounded,
                color: const Color(0xFF2EA97A),
                title: S.of(context).importMealLabel,
              ),
              actionTile(
                value: VerticalListPopupMenuSelections.onImportCode,
                icon: Icons.content_paste_rounded,
                color: const Color(0xFFF59E0B),
                title: S.of(context).pasteCodeLabel,
                semanticsId: 'intake-import-meal-code',
              ),
              if (totalKcal > 0) ...[
                Divider(
                  height: 16,
                  indent: 20,
                  endIndent: 20,
                  color: palette.border.withValues(alpha: 0.45),
                ),
                actionTile(
                  value: VerticalListPopupMenuSelections.onDelete,
                  icon: Icons.delete_sweep_outlined,
                  color: scheme.error,
                  title: S.of(context).deleteAllLabel,
                  destructive: true,
                ),
              ],
            ],
          ),
        );
      },
    );

    if (selection == null || !context.mounted) return;
    final intakes = widget.intakeList;
    final onDeleteIntake = widget.onDeleteIntakeCallback;
    final trackedDay = widget.trackedDayEntity;
    switch (selection) {
      case VerticalListPopupMenuSelections.onCopy:
        final copyDialog = CopyDialog(initialValue: widget.addMealType);
        final selectedMealType = await showDialog<AddMealType>(
          context: context,
          builder: (context) => copyDialog,
        );
        if (selectedMealType != null) {
          for (IntakeEntity intake in intakes) {
            widget.onCopyIntakeCallback!(intake, null, selectedMealType);
          }
        }
      case VerticalListPopupMenuSelections.onDelete:
        final shouldDeleteIntakes = await showDialog<bool>(
          context: context,
          builder: (context) => const DeleteAllDialog(),
        );
        if (shouldDeleteIntakes != null) {
          for (IntakeEntity intake in intakes) {
            onDeleteIntake(intake, trackedDay);
          }
        }
      case VerticalListPopupMenuSelections.onShare:
        if (context.mounted) {
          await _shareIntakes(
            intakes,
            title: S.of(context).shareMealLabel,
            fileBaseName: 'meal_qr',
          );
        }
      case VerticalListPopupMenuSelections.onImport:
        if (context.mounted) {
          Navigator.of(context).pushNamed(
            NavigationOptions.importMealScannerRoute,
            arguments: ImportMealScannerArguments(
              widget.addMealType.getIntakeType(),
              widget.addMealType,
              widget.day,
            ),
          );
        }
      case VerticalListPopupMenuSelections.onImportCode:
        final payload = await showDialog<SharedMealPayload>(
          context: context,
          builder: (_) => const SharedMealCodeDialog(),
        );
        if (payload != null && context.mounted) {
          final imported = await SharedMealImporter(
            context,
            widget.addMealType.getIntakeType(),
            widget.addMealType,
            widget.day,
          ).importPayload(payload);
          if (imported && context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(S.of(context).importMealSuccessLabel)),
            );
          }
        }
    }
  }

  Future<void> _shareIntakes(
    List<IntakeEntity> intakes, {
    required String title,
    required String fileBaseName,
  }) async {
    final code = SharedMealPayload.fromIntakeList(
      intakes,
      recipeRepository: locator<RecipeRepository>(),
    ).toJsonString();
    final hasOtherProfiles =
        locator<GetProfilesUsecase>().getProfiles().length > 1;
    await showDialog(
      context: context,
      builder: (_) => ShareQrDialog(
        title: title,
        code: code,
        fileBaseName: fileBaseName,
        onCopyToProfile: hasOtherProfiles
            ? () => showCopyToProfileSheet(context, intakes)
            : null,
      ),
    );
  }

  Widget _buildSortMenu(BuildContext context) {
    final current = widget.sortType ?? DiarySortType.timeAdded;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    return Semantics(
      identifier: 'diary-section-sort-menu',
      child: PopupMenuButton<DiarySortType>(
        tooltip: S.of(context).diarySortByLabel,
        icon: Icon(Icons.sort_rounded, color: palette.textMuted),
        shape: Dimens.shapeM,
        initialValue: current,
        onSelected: (sort) => widget.onSortTypeChanged?.call(sort),
        itemBuilder: (context) => <PopupMenuEntry<DiarySortType>>[
          CheckedPopupMenuItem<DiarySortType>(
            value: DiarySortType.timeAdded,
            checked: current == DiarySortType.timeAdded,
            child: Text(S.of(context).diarySortByTime),
          ),
          CheckedPopupMenuItem<DiarySortType>(
            value: DiarySortType.kcal,
            checked: current == DiarySortType.kcal,
            child: Text(S.of(context).diarySortByKcal),
          ),
          CheckedPopupMenuItem<DiarySortType>(
            value: DiarySortType.protein,
            checked: current == DiarySortType.protein,
            child: Text(S.of(context).diarySortByProtein),
          ),
          CheckedPopupMenuItem<DiarySortType>(
            value: DiarySortType.carbs,
            checked: current == DiarySortType.carbs,
            child: Text(S.of(context).diarySortByCarbs),
          ),
          CheckedPopupMenuItem<DiarySortType>(
            value: DiarySortType.fat,
            checked: current == DiarySortType.fat,
            child: Text(S.of(context).diarySortByFat),
          ),
        ],
      ),
    );
  }

  void _onPlaceholderCardTapped(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FoodLibraryPage(
          targetDay: widget.day,
          initialMealType: widget.addMealType.getIntakeType(),
        ),
      ),
    );
  }
}

class _MealMacroDot extends StatelessWidget {
  final Color color;
  final String label;
  final String value;
  final AppPalette palette;

  const _MealMacroDot({
    required this.color,
    required this.label,
    required this.value,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: text.labelSmall?.copyWith(color: palette.textMuted),
        ),
        const SizedBox(width: 4),
        Text(
          value,
          style: text.labelSmall?.copyWith(
            color: palette.textStrong,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}
