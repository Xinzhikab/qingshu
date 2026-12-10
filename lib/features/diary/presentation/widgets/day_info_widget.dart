import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/entity/tracked_day_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_activity_entity.dart';
import 'package:opennutritracker/core/presentation/widgets/activity_vertial_list.dart';
import 'package:opennutritracker/core/presentation/widgets/copy_or_delete_dialog.dart';
import 'package:opennutritracker/core/presentation/widgets/copy_dialog.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/delete_dialog.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/calc/unit_calc.dart';
import 'package:opennutritracker/core/utils/custom_icons.dart';
import 'package:opennutritracker/core/utils/energy_unit_provider.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/add_meal/presentation/add_meal_type.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/widgets/daily_nutrient_panel.dart';
import 'package:opennutritracker/features/diary/presentation/widgets/diary_sort_type.dart';
import 'package:opennutritracker/features/home/presentation/widgets/intake_vertical_list.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:provider/provider.dart';

class DayInfoWidget extends StatefulWidget {
  final DateTime selectedDay;

  /// The Diary's "today": the logical day under the "Day starts at"
  /// boundary, which is yesterday's date while the boundary is still
  /// ahead (#1360). Copying an entry goes to this day, so it is offered
  /// only on the other days; on this one a copy would land on the same
  /// day as a duplicate.
  final DateTime currentDay;
  final TrackedDayEntity? trackedDayEntity;
  final List<UserActivityEntity> userActivities;
  final List<IntakeEntity> breakfastIntake;
  final List<IntakeEntity> lunchIntake;
  final List<IntakeEntity> dinnerIntake;
  final List<IntakeEntity> snackIntake;
  // #150: per-meal recommended kcal targets for the selected calendar day.
  // 0 means no target should be shown for that section (e.g. days with no
  // tracked daily goal).
  final double breakfastKcalTarget;
  final double lunchKcalTarget;
  final double dinnerKcalTarget;
  final double snackKcalTarget;
  // #150 follow-up: per-meal share percentages. A 0% share hides the section
  // while it is empty — useful for OMAD / two-meal users who don't want an
  // empty meal slot they've explicitly opted out of staring back at them.
  final int breakfastSharePct;
  final int lunchSharePct;
  final int dinnerSharePct;
  final int snackSharePct;

  final bool usesImperialUnits;
  final bool showMealMacros;
  // When the user disables Show Activity Tracking in Settings, the diary's
  // per-day Activity section is hidden alongside the home one.
  final bool showActivityTracking;
  // Persisted per-meal sort preference loaded by [CalendarDayBloc]. Keys are
  // meal-type strings (breakfast / lunch / dinner / snack) and values are
  // [DiarySortType] enum indices. Null when the user has never picked a
  // sort, in which case every section starts on [DiarySortType.timeAdded].
  final Map<String, int>? diarySortPreferences;
  // The delete callbacks get the day the entry was listed under when the
  // user long-pressed it. [selectedDay] can move while the dialogs are
  // open (the Diary follows "today" across a day boundary, #1360), and the
  // row to debit is the entry's day, not the one shown afterwards.
  final Function(IntakeEntity intake, DateTime day) onDeleteIntake;
  final Function(UserActivityEntity userActivityEntity, DateTime day)
      onDeleteActivity;
  final Function(
    IntakeEntity intake,
    TrackedDayEntity? trackedDayEntity,
    AddMealType? type,
  ) onCopyIntake;
  final Function(
    UserActivityEntity userActivityEntity,
    TrackedDayEntity? trackedDayEntity,
  ) onCopyActivity;
  final Function(BuildContext context, IntakeEntity intake, bool usesImperialUnits)?
      onEditIntake;
  final Function(BuildContext context, UserActivityEntity activity)?
      onEditActivity;

  const DayInfoWidget({
    super.key,
    required this.selectedDay,
    required this.currentDay,
    required this.trackedDayEntity,
    required this.userActivities,
    required this.breakfastIntake,
    required this.lunchIntake,
    required this.dinnerIntake,
    required this.snackIntake,
    required this.usesImperialUnits,
    this.showMealMacros = true,
    this.showActivityTracking = true,
    this.diarySortPreferences,
    required this.onDeleteIntake,
    required this.onDeleteActivity,
    required this.onCopyIntake,
    required this.onCopyActivity,
    this.onEditIntake,
    this.onEditActivity,
    this.breakfastKcalTarget = 0,
    this.lunchKcalTarget = 0,
    this.dinnerKcalTarget = 0,
    this.snackKcalTarget = 0,
    this.breakfastSharePct = 30,
    this.lunchSharePct = 40,
    this.dinnerSharePct = 20,
    this.snackSharePct = 10,
  });

  @override
  State<DayInfoWidget> createState() => _DayInfoWidgetState();
}

class _DayInfoWidgetState extends State<DayInfoWidget> {
  // Per-meal sort selection. Seeded from the persisted preferences on
  // [ConfigDBO] (via [CalendarDayBloc]) so the choice survives navigation
  // and app restart, and falls back to [DiarySortType.timeAdded] for any
  // meal type the user has not yet customised. We keep a local widget-state
  // copy so the picker updates optimistically without waiting for the next
  // calendar-day reload.
  late Map<IntakeTypeEntity, DiarySortType> _sortByMeal;

  @override
  void initState() {
    super.initState();
    _sortByMeal = _seedFromPreferences(widget.diarySortPreferences);
  }

  @override
  void didUpdateWidget(covariant DayInfoWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    // If the bloc emits an updated preference map (for example because the
    // user switched days and the freshly loaded config has a different
    // breakfast sort), reseed so the picker reflects what's persisted.
    if (oldWidget.diarySortPreferences != widget.diarySortPreferences) {
      _sortByMeal = _seedFromPreferences(widget.diarySortPreferences);
    }
  }

  Map<IntakeTypeEntity, DiarySortType> _seedFromPreferences(
    Map<String, int>? persisted,
  ) {
    Map<IntakeTypeEntity, DiarySortType> defaults() => {
          IntakeTypeEntity.breakfast: DiarySortType.timeAdded,
          IntakeTypeEntity.lunch: DiarySortType.timeAdded,
          IntakeTypeEntity.dinner: DiarySortType.timeAdded,
          IntakeTypeEntity.snack: DiarySortType.timeAdded,
        };

    if (persisted == null) return defaults();

    final seeded = defaults();
    for (final mealType in IntakeTypeEntity.values) {
      final storedIndex = persisted[mealType.name];
      if (storedIndex == null) continue;
      // Defensive bound check — if a future build ever removes a sort
      // option, an older index might land here. Falling back to the default
      // keeps the diary from crashing on stale data.
      if (storedIndex < 0 || storedIndex >= DiarySortType.values.length) {
        continue;
      }
      seeded[mealType] = DiarySortType.values[storedIndex];
    }
    return seeded;
  }

  void _setSortFor(IntakeTypeEntity mealType, DiarySortType sortType) {
    setState(() {
      _sortByMeal[mealType] = sortType;
    });
    // Persist asynchronously — we don't block the UI on the write. The
    // optimistic widget-state update above means the picker reflects the
    // user's choice immediately even if the disk write is still in flight.
    locator<CalendarDayBloc>()
        .setDiarySortPreference(mealType.name, sortType.index);
  }

  @override
  Widget build(BuildContext context) {
    final trackedDay = widget.trackedDayEntity;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final weekdayNames = const ['一', '二', '三', '四', '五', '六', '日'];
    final dateTitle = isZh
        ? '${widget.selectedDay.month}月${widget.selectedDay.day}日 · 周${weekdayNames[widget.selectedDay.weekday - 1]}'
        : DateFormat.yMMMMEEEEd().format(widget.selectedDay);

    final allIntakes = _allIntakes;
    final totalProteins =
        allIntakes.fold(0.0, (sum, i) => sum + i.totalProteinsGram);
    final totalCarbs =
        allIntakes.fold(0.0, (sum, i) => sum + i.totalCarbsGram);
    final totalFats =
        allIntakes.fold(0.0, (sum, i) => sum + i.totalFatsGram);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Dimens.spacing16),
          child: trackedDay == null
              ? AppCard(
                  borderRadius: 22,
                  padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: palette.surfaceMuted,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(
                          Icons.event_note_outlined,
                          color: palette.textMuted,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              dateTitle,
                              style: textTheme.titleMedium?.copyWith(
                                color: palette.textStrong,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              S.of(context).nothingAddedLabel,
                              style: textTheme.bodySmall?.copyWith(
                                color: palette.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                )
              : _buildDaySummaryCard(
                  context,
                  trackedDay: trackedDay,
                  dateTitle: dateTitle,
                  palette: palette,
                  scheme: scheme,
                  totalProteins: totalProteins,
                  totalCarbs: totalCarbs,
                  totalFats: totalFats,
                ),
        ),
        const SizedBox(height: Dimens.spacing8),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // #160 + #173 + #404: Daily micronutrient panel — aggregates
            // ten nutrients (fibre, sodium, saturated fat, sugar, calcium,
            // iron, potassium, vitamin D, vitamin B12, magnesium) across
            // the day's intake list, with a Day/Week toggle that pulls the
            // previous six days' intakes itself via the locator. The
            // tracked-day entity is forwarded so the panel can prefer the
            // user's per-nutrient targets from Settings → Nutrient goals
            // when they've configured any (#173). No-op when there's
            // nothing logged for the current day yet.
            if (allIntakes.isNotEmpty)
              DailyNutrientPanel(
                intakes: allIntakes,
                selectedDay: widget.selectedDay,
                trackedDay: widget.trackedDayEntity,
              ),
            if (widget.showActivityTracking) ...[
              const SizedBox(height: Dimens.spacing8),
              ActivityVerticalList(
                day: widget.selectedDay,
                title: S.of(context).activityLabel,
                userActivityList: widget.userActivities,
                onItemLongPressedCallback: onActivityItemLongPressed,
                onItemTappedCallback: widget.onEditActivity,
                onCopyActivityCallback:
                    _showsCurrentDay
                        ? null
                        : (activity) =>
                            widget.onCopyActivity(activity, widget.trackedDayEntity),
              ),
            ],
            // #150 follow-up: a 0% share hides an empty section so OMAD users
            // (and anyone else who's set a meal slot to 0%) don't see a meal
            // type they explicitly opted out of. A section that holds intakes
            // always shows, so they stay editable and deletable (#1305).
            if (IntakeVerticalList.isShown(
              sharePct: widget.breakfastSharePct,
              intakes: widget.breakfastIntake,
            ))
              IntakeVerticalList(
                day: widget.selectedDay,
                title: S.of(context).breakfastLabel,
                listIcon: Icons.bakery_dining_outlined,
                addMealType: AddMealType.breakfastType,
                intakeList: _sortByMeal[IntakeTypeEntity.breakfast]!
                    .apply(widget.breakfastIntake),
                onDeleteIntakeCallback: _deleteIntakeOnShownDay,
                onItemLongPressedCallback: onIntakeItemLongPressed,
                onItemTappedCallback: widget.onEditIntake,
                onCopyIntakeCallback:
                    _showsCurrentDay
                        ? null
                        : widget.onCopyIntake,
                usesImperialUnits: widget.usesImperialUnits,
                showMealMacros: widget.showMealMacros,
                trackedDayEntity: trackedDay,
                mealKcalTarget: widget.breakfastKcalTarget,
                sortType: _sortByMeal[IntakeTypeEntity.breakfast],
                onSortTypeChanged: (sort) =>
                    _setSortFor(IntakeTypeEntity.breakfast, sort),
              ),
            if (IntakeVerticalList.isShown(
              sharePct: widget.lunchSharePct,
              intakes: widget.lunchIntake,
            ))
              IntakeVerticalList(
                day: widget.selectedDay,
                title: S.of(context).lunchLabel,
                listIcon: Icons.lunch_dining_outlined,
                addMealType: AddMealType.lunchType,
                intakeList: _sortByMeal[IntakeTypeEntity.lunch]!
                    .apply(widget.lunchIntake),
                onDeleteIntakeCallback: _deleteIntakeOnShownDay,
                onItemLongPressedCallback: onIntakeItemLongPressed,
                onItemTappedCallback: widget.onEditIntake,
                usesImperialUnits: widget.usesImperialUnits,
                showMealMacros: widget.showMealMacros,
                onCopyIntakeCallback:
                    _showsCurrentDay
                        ? null
                        : widget.onCopyIntake,
                trackedDayEntity: trackedDay,
                mealKcalTarget: widget.lunchKcalTarget,
                sortType: _sortByMeal[IntakeTypeEntity.lunch],
                onSortTypeChanged: (sort) =>
                    _setSortFor(IntakeTypeEntity.lunch, sort),
              ),
            if (IntakeVerticalList.isShown(
              sharePct: widget.dinnerSharePct,
              intakes: widget.dinnerIntake,
            ))
              IntakeVerticalList(
                day: widget.selectedDay,
                title: S.of(context).dinnerLabel,
                listIcon: Icons.dinner_dining_outlined,
                addMealType: AddMealType.dinnerType,
                intakeList: _sortByMeal[IntakeTypeEntity.dinner]!
                    .apply(widget.dinnerIntake),
                onDeleteIntakeCallback: _deleteIntakeOnShownDay,
                onItemLongPressedCallback: onIntakeItemLongPressed,
                onItemTappedCallback: widget.onEditIntake,
                onCopyIntakeCallback:
                    _showsCurrentDay
                        ? null
                        : widget.onCopyIntake,
                usesImperialUnits: widget.usesImperialUnits,
                showMealMacros: widget.showMealMacros,
                mealKcalTarget: widget.dinnerKcalTarget,
                sortType: _sortByMeal[IntakeTypeEntity.dinner],
                onSortTypeChanged: (sort) =>
                    _setSortFor(IntakeTypeEntity.dinner, sort),
              ),
            if (IntakeVerticalList.isShown(
              sharePct: widget.snackSharePct,
              intakes: widget.snackIntake,
            ))
              IntakeVerticalList(
                day: widget.selectedDay,
                title: S.of(context).snackLabel,
                listIcon: CustomIcons.food_apple_outline,
                addMealType: AddMealType.snackType,
                intakeList: _sortByMeal[IntakeTypeEntity.snack]!
                    .apply(widget.snackIntake),
                onDeleteIntakeCallback: _deleteIntakeOnShownDay,
                onItemLongPressedCallback: onIntakeItemLongPressed,
                onItemTappedCallback: widget.onEditIntake,
                usesImperialUnits: widget.usesImperialUnits,
                showMealMacros: widget.showMealMacros,
                onCopyIntakeCallback:
                    _showsCurrentDay
                        ? null
                        : widget.onCopyIntake,
                trackedDayEntity: trackedDay,
                mealKcalTarget: widget.snackKcalTarget,
                sortType: _sortByMeal[IntakeTypeEntity.snack],
                onSortTypeChanged: (sort) =>
                    _setSortFor(IntakeTypeEntity.snack, sort),
              ),
            const SizedBox(height: Dimens.spacing16),
          ],
        ),
      ],
    );
  }

  // #182: Compute from actual intakes instead of stale cached values
  List<IntakeEntity> get _allIntakes => [
        ...widget.breakfastIntake,
        ...widget.lunchIntake,
        ...widget.dinnerIntake,
        ...widget.snackIntake,
      ];

  bool get _showsCurrentDay =>
      DateUtils.isSameDay(widget.selectedDay, widget.currentDay);

  /// A section's "delete all" deletes on the day it was listed under, so
  /// the callback is bound to that day per build.
  Function(IntakeEntity, TrackedDayEntity?) get _deleteIntakeOnShownDay {
    final day = widget.selectedDay;
    return (intake, _) => widget.onDeleteIntake(intake, day);
  }

  void showCopyOrDeleteIntakeDialog(
    BuildContext context,
    IntakeEntity intakeEntity,
    DateTime day,
  ) async {
    final copyOrDelete = await showDialog<bool>(
      context: context,
      builder: (context) => const CopyOrDeleteDialog(),
    );
    if (context.mounted) {
      if (copyOrDelete != null && !copyOrDelete) {
        showDeleteIntakeDialog(context, intakeEntity, day);
      } else if (copyOrDelete != null && copyOrDelete) {
        showCopyDialog(context, intakeEntity);
      }
    }
  }

  void showCopyDialog(BuildContext context, IntakeEntity intakeEntity) async {
    final defaultMealType = switch (intakeEntity.type) {
      IntakeTypeEntity.breakfast => AddMealType.breakfastType,
      IntakeTypeEntity.lunch => AddMealType.lunchType,
      IntakeTypeEntity.dinner => AddMealType.dinnerType,
      IntakeTypeEntity.snack => AddMealType.snackType,
    };

    final copyDialog = CopyDialog(
      initialValue: defaultMealType,
    );
    final selectedMealType = await showDialog<AddMealType>(
      context: context,
      builder: (context) => copyDialog,
    );
    if (selectedMealType != null) {
      widget.onCopyIntake(intakeEntity, null, selectedMealType);
    }
  }

  void showDeleteIntakeDialog(
    BuildContext context,
    IntakeEntity intakeEntity,
    DateTime day,
  ) async {
    final shouldDeleteIntake = await showDialog<bool>(
      context: context,
      builder: (context) => const DeleteDialog(),
    );
    if (shouldDeleteIntake != null) {
      widget.onDeleteIntake(intakeEntity, day);
    }
  }

  void onIntakeItemLongPressed(
    BuildContext context,
    IntakeEntity intakeEntity,
  ) async {
    final day = widget.selectedDay;
    if (DateUtils.isSameDay(day, widget.currentDay)) {
      showDeleteIntakeDialog(context, intakeEntity, day);
    } else {
      showCopyOrDeleteIntakeDialog(context, intakeEntity, day);
    }
  }

  void onActivityItemLongPressed(
    BuildContext context,
    UserActivityEntity activityEntity,
  ) async {
    final day = widget.selectedDay;
    if (DateUtils.isSameDay(day, widget.currentDay)) {
      final shouldDelete = await showDialog<bool>(
        context: context,
        builder: (context) => const DeleteDialog(),
      );
      if (shouldDelete != null) {
        widget.onDeleteActivity(activityEntity, day);
      }
    } else {
      final copyOrDelete = await showDialog<bool>(
        context: context,
        builder: (context) => const CopyOrDeleteDialog(),
      );
      if (context.mounted) {
        if (copyOrDelete == false) {
          widget.onDeleteActivity(activityEntity, day);
        } else if (copyOrDelete == true) {
          widget.onCopyActivity(activityEntity, widget.trackedDayEntity);
        }
      }
    }
  }

  Widget _buildDaySummaryCard(
    BuildContext context, {
    required TrackedDayEntity trackedDay,
    required String dateTitle,
    required AppPalette palette,
    required ColorScheme scheme,
    required double totalProteins,
    required double totalCarbs,
    required double totalFats,
  }) {
    final text = Theme.of(context).textTheme;
    final usesKj = context.watch<EnergyUnitProvider>().usesKilojoules;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final unit = usesKj
        ? S.of(context).kjLabel
        : (isZh ? '千卡' : S.of(context).kcalLabel);
    final tracked = usesKj
        ? UnitCalc.kcalToKj(trackedDay.caloriesTracked)
        : trackedDay.caloriesTracked;
    final goal = usesKj
        ? UnitCalc.kcalToKj(trackedDay.calorieGoal)
        : trackedDay.calorieGoal;
    final isOver = tracked > goal * 1.05 && goal > 0;
    final progress = goal > 0 ? (tracked / goal).clamp(0.0, 1.0) : 0.0;
    final statusColor = isOver ? scheme.error : const Color(0xFF2FA97A);
    final diff = (goal - tracked).round();
    final statusLabel = isOver
        ? '超出 ${diff.abs()} $unit'
        : (goal > 0 ? '余 $diff $unit' : '已记录');

    return AppCard(
      borderRadius: 22,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  dateTitle,
                  style: text.titleMedium?.copyWith(
                    color: palette.textStrong,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  statusLabel,
                  style: text.labelSmall?.copyWith(
                    color: statusColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '${tracked.round()}',
                style: text.headlineMedium?.copyWith(
                  color: isOver ? scheme.error : palette.textStrong,
                  fontWeight: FontWeight.w800,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '/ ${goal.round()} $unit',
                style: text.bodyMedium?.copyWith(
                  color: palette.textMuted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 7,
              backgroundColor: palette.surfaceMuted,
              valueColor: AlwaysStoppedAnimation<Color>(statusColor),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _DiaryMacroColumn(
                  label: S.of(context).proteinLabel,
                  intake: totalProteins,
                  goal: trackedDay.proteinGoal ?? 0.0,
                  color: palette.proteinColor,
                  palette: palette,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _DiaryMacroColumn(
                  label: S.of(context).carbsLabel,
                  intake: totalCarbs,
                  goal: trackedDay.carbsGoal ?? 0.0,
                  color: palette.carbsColor,
                  palette: palette,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _DiaryMacroColumn(
                  label: S.of(context).fatLabel,
                  intake: totalFats,
                  goal: trackedDay.fatGoal ?? 0.0,
                  color: palette.fatColor,
                  palette: palette,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DiaryMacroColumn extends StatelessWidget {
  final String label;
  final double intake;
  final double goal;
  final Color color;
  final AppPalette palette;

  const _DiaryMacroColumn({
    required this.label,
    required this.intake,
    required this.goal,
    required this.color,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final ratio = goal > 0 ? (intake / goal).clamp(0.0, 1.0) : 0.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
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
          ],
        ),
        const SizedBox(height: 3),
        Text(
          goal > 0
              ? '${intake.round()}/${goal.round()}g'
              : '${intake.round()}g',
          style: text.labelMedium?.copyWith(
            color: palette.textStrong,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(
            value: ratio,
            minHeight: 4.5,
            backgroundColor: palette.surfaceMuted,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }
}
