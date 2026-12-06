import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:image_picker/image_picker.dart';
import 'package:logging/logging.dart';
import 'package:opennutritracker/core/domain/entity/calories_profile_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_gender_entity.dart';
import 'package:opennutritracker/core/presentation/widgets/low_kcal_warning_card.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/calc/calorie_goal_calc.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/entity/tracked_day_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_activity_entity.dart';
import 'package:opennutritracker/core/presentation/widgets/activity_vertial_list.dart';
import 'package:opennutritracker/core/presentation/widgets/edit_activity_dialog.dart';
import 'package:opennutritracker/core/presentation/widgets/edit_dialog.dart';
import 'package:opennutritracker/core/presentation/widgets/delete_dialog.dart';
import 'package:opennutritracker/core/presentation/widgets/disclaimer_dialog.dart';
import 'package:opennutritracker/core/domain/usecase/import_workouts_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/health_full_sync_service.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/meal_type_suggester.dart';
import 'package:opennutritracker/features/add_meal/presentation/add_meal_type.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/features/food_library/presentation/food_library_page.dart';
import 'package:opennutritracker/features/home/data/daily_diet_analysis_service.dart';
import 'package:opennutritracker/features/home/data/pending_meal_photo_store.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/home/presentation/widgets/daily_diet_analysis_sheet.dart';
import 'package:opennutritracker/features/home/presentation/widgets/dashboard_widget.dart';
import 'package:opennutritracker/features/home/presentation/widgets/intake_vertical_list.dart';
import 'package:opennutritracker/features/home/presentation/widgets/pending_meal_photos_banner.dart';
import 'package:opennutritracker/features/home/presentation/widgets/quick_water_sheet.dart';
import 'package:opennutritracker/features/settings/data/app_update_service.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/app_update_dialog.dart';
import 'package:opennutritracker/core/domain/entity/body_weight_unit_entity.dart';
import 'package:opennutritracker/generated/l10n.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  final log = Logger('HomePage');

  late HomeBloc _homeBloc;
  bool _isIntakeDragging = false;
  bool _isActivityDragging = false;
  bool _isScrolling = false;
  bool _snapLaterEnabled = true;
  bool get _isDragging => _isIntakeDragging || _isActivityDragging;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _homeBloc = locator<HomeBloc>();
    PendingMealPhotoStore.revision.addListener(_loadSnapLaterFlag);
    _loadSnapLaterFlag();
    // Workouts that landed in the health store while the app was closed. Run
    // from here rather than from bootstrap so a launch import reaches the
    // same diary refresh a resume import does.
    unawaited(_importHealthWorkouts());
    unawaited(_checkAppUpdateSilently());
  }

  Future<void> _checkAppUpdateSilently() async {
    try {
      if (!await AppUpdateService.shouldAutoCheckToday()) return;
      await AppUpdateService.markAutoCheckedToday();
      final result = await AppUpdateService.checkForUpdate();
      if (!mounted || !result.hasUpdate || result.latest == null) return;
      final skipped = await AppUpdateService.getSkippedTag();
      if (skipped == result.latest!.tagName || !mounted) return;
      await showAppUpdateDialog(context, result);
    } catch (_) {
      // 启动静默检查失败不打扰用户
    }
  }

  @override
  void dispose() {
    PendingMealPhotoStore.revision.removeListener(_loadSnapLaterFlag);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _loadSnapLaterFlag() async {
    final enabled = await PendingMealPhotoStore.isEnabled();
    if (!mounted) return;
    setState(() => _snapLaterEnabled = enabled);
  }

  Future<void> _captureSnapLaterPhoto() async {
    HapticFeedback.lightImpact();
    final picked = await ImagePicker().pickImage(
      source: ImageSource.camera,
      imageQuality: 85,
      maxWidth: 1600,
    );
    if (picked == null) return;
    final now = DateTime.now();
    await PendingMealPhotoStore.addPhoto(
      sourceFile: File(picked.path),
      mealType: MealTypeSuggester.suggestFromTime(now),
    );
  }

  bool _onHomeScroll(ScrollNotification notification) {
    // 仅手指拖拽滚动时变淡；手指一松开立刻恢复，无拖尾延迟
    if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null) {
      if (!_isScrolling) {
        setState(() => _isScrolling = true);
      }
    } else if (notification is ScrollEndNotification) {
      if (_isScrolling) {
        setState(() => _isScrolling = false);
      }
    }
    return false;
  }

  void _onPointerReleased() {
    if (_isScrolling) {
      setState(() => _isScrolling = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<HomeBloc, HomeState>(
      bloc: _homeBloc,
      builder: (context, state) {
        if (state is HomeInitial) {
          _homeBloc.add(const LoadItemsEvent());
          return _getLoadingContent();
        } else if (state is HomeLoadingState) {
          return _getLoadingContent();
        } else if (state is HomeLoadedState) {
          return _getLoadedContent(
            context,
            state.showDisclaimerDialog,
            state.totalKcalDaily,
            state.userGender,
            state.userCaloriesProfile,
            state.totalKcalLeft,
            state.totalKcalSupplied,
            state.totalKcalBurned,
            state.totalCarbsIntake,
            state.totalFatsIntake,
            state.totalProteinsIntake,
            state.totalCarbsGoal,
            state.totalFatsGoal,
            state.totalProteinsGoal,
            state.breakfastIntakeList,
            state.lunchIntakeList,
            state.dinnerIntakeList,
            state.snackIntakeList,
            state.userActivityList,
            state.usesImperialUnits,
            state.bodyWeightUnit,
            state.showActivityTracking,
            state.showMealMacros,
            state.userWeightKg,
            state.breakfastKcalTarget,
            state.lunchKcalTarget,
            state.dinnerKcalTarget,
            state.snackKcalTarget,
            state.breakfastSharePct,
            state.lunchSharePct,
            state.dinnerSharePct,
            state.snackSharePct,
            state.waterMlToday,
            state.waterGoalMl,
            state.selectedDay,
            state.recentDayFillRatios,
          );
        } else {
          return _getLoadingContent();
        }
      },
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      log.info('App resumed');
      _refreshPageOnDayChange();
      unawaited(_importHealthWorkouts());
    }
    super.didChangeAppLifecycleState(state);
  }

  Widget _getLoadingContent() {
    return const Center(child: CircularProgressIndicator());
  }

  Widget _getLoadedContent(
    BuildContext context,
    bool showDisclaimerDialog,
    double totalKcalDaily,
    UserGenderEntity userGender,
    CaloriesProfileEntity? userCaloriesProfile,
    double totalKcalLeft,
    double totalKcalSupplied,
    double totalKcalBurned,
    double totalCarbsIntake,
    double totalFatsIntake,
    double totalProteinsIntake,
    double totalCarbsGoal,
    double totalFatsGoal,
    double totalProteinsGoal,
    List<IntakeEntity> breakfastIntakeList,
    List<IntakeEntity> lunchIntakeList,
    List<IntakeEntity> dinnerIntakeList,
    List<IntakeEntity> snackIntakeList,
    List<UserActivityEntity> userActivities,
    bool usesImperialUnits,
    BodyWeightUnit bodyWeightUnit,
    bool showActivityTracking,
    bool showMealMacros,
    double userWeightKg,
    double breakfastKcalTarget,
    double lunchKcalTarget,
    double dinnerKcalTarget,
    double snackKcalTarget,
    int breakfastSharePct,
    int lunchSharePct,
    int dinnerSharePct,
    int snackSharePct,
    int waterMlToday,
    int waterGoalMl,
    DateTime selectedDay,
    Map<String, double> recentDayFillRatios,
  ) {
    if (showDisclaimerDialog) {
      _showDisclaimerDialog(context);
    }
    final today = DateTime(
      _homeBloc.currentDay.year,
      _homeBloc.currentDay.month,
      _homeBloc.currentDay.day,
    );
    final isViewingToday = DateUtils.isSameDay(selectedDay, today);
    final mealSectionTitle = isViewingToday
        ? '今日餐食'
        : '${selectedDay.month}月${selectedDay.day}日餐食';
    return Stack(
      children: [
        Listener(
          onPointerUp: (_) => _onPointerReleased(),
          onPointerCancel: (_) => _onPointerReleased(),
          child: NotificationListener<ScrollNotification>(
            onNotification: _onHomeScroll,
            child: ListView(
          children: [
            _HomeWeekStrip(
              today: today,
              selectedDay: selectedDay,
              fillRatios: recentDayFillRatios,
              onSelectDay: (day) {
                HapticFeedback.selectionClick();
                _homeBloc.add(SelectHomeDayEvent(day));
              },
            ),
            DashboardWidget(
              totalKcalDaily: totalKcalDaily,
              totalKcalLeft: totalKcalLeft,
              totalKcalSupplied: totalKcalSupplied,
              totalKcalBurned: totalKcalBurned,
              totalCarbsIntake: totalCarbsIntake,
              totalFatsIntake: totalFatsIntake,
              totalProteinsIntake: totalProteinsIntake,
              totalCarbsGoal: totalCarbsGoal,
              totalFatsGoal: totalFatsGoal,
              totalProteinsGoal: totalProteinsGoal,
              waterMlToday: waterMlToday,
              waterGoalMl: waterGoalMl,
              onWaterTap: () => showQuickWaterSheet(context),
              onWaterLongPress: () => showQuickWaterSheet(context),
            ),
            if (CalorieGoalCalc.isBelowRecommendedDailyKcalFloor(
              goalKcal: totalKcalDaily,
              gender: userGender,
              caloriesProfile: userCaloriesProfile,
            ))
              LowKcalWarningCard(
                thresholdKcal: CalorieGoalCalc.recommendedDailyKcalFloor(
                  gender: userGender,
                  caloriesProfile: userCaloriesProfile,
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Dimens.spacing16, 6, Dimens.spacing16, 10),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: Theme.of(context).brightness == Brightness.dark
                          ? const Color(0xCC141B19)
                          : const Color(0xE8FFFFFF),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      mealSectionTitle,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                    ),
                  ),
                  if (!isViewingToday) ...[
                    const SizedBox(width: 8),
                    InkWell(
                      borderRadius: BorderRadius.circular(99),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        _homeBloc.add(SelectHomeDayEvent(today));
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: Theme.of(context).brightness == Brightness.dark
                              ? const Color(0xD8152321)
                              : const Color(0xEBFFFFFF),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: Theme.of(context)
                                .colorScheme
                                .primary
                                .withValues(alpha: 0.35),
                            width: 0.9,
                          ),
                        ),
                        child: Text(
                          '回今天',
                          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                color: Theme.of(context).colorScheme.primary,
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                      ),
                    ),
                  ],
                  const Spacer(),
                  _AnalyzeTodayDietPill(
                    onTap: () {
                      HapticFeedback.lightImpact();
                      showDailyDietAnalysisSheet(
                        context,
                        snapshot: DailyDietSnapshot(
                          totalKcalDaily: totalKcalDaily,
                          totalKcalLeft: totalKcalLeft,
                          totalKcalSupplied: totalKcalSupplied,
                          totalKcalBurned: totalKcalBurned,
                          carbsIntake: totalCarbsIntake,
                          carbsGoal: totalCarbsGoal,
                          fatIntake: totalFatsIntake,
                          fatGoal: totalFatsGoal,
                          proteinIntake: totalProteinsIntake,
                          proteinGoal: totalProteinsGoal,
                          waterMlToday: waterMlToday,
                          waterGoalMl: waterGoalMl,
                          breakfast: breakfastIntakeList,
                          lunch: lunchIntakeList,
                          dinner: dinnerIntakeList,
                          snack: snackIntakeList,
                          activities: userActivities,
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            PendingMealPhotosBanner(usesImperialUnits: usesImperialUnits),
            if (IntakeVerticalList.isShown(
              sharePct: breakfastSharePct,
              intakes: breakfastIntakeList,
            ))
              IntakeVerticalList(
                day: selectedDay,
                title: S.of(context).breakfastLabel,
                listIcon: IntakeTypeEntity.breakfast.getIconData(),
                addMealType: AddMealType.breakfastType,
                intakeList: breakfastIntakeList,
                onDeleteIntakeCallback: onDeleteIntake,
                onItemDragCallback: onIntakeItemDrag,
                onItemTappedCallback: onIntakeItemTapped,
                usesImperialUnits: usesImperialUnits,
                showMealMacros: showMealMacros,
                mealKcalTarget: breakfastKcalTarget,
              ),
            if (IntakeVerticalList.isShown(
              sharePct: lunchSharePct,
              intakes: lunchIntakeList,
            ))
              IntakeVerticalList(
                day: selectedDay,
                title: S.of(context).lunchLabel,
                listIcon: IntakeTypeEntity.lunch.getIconData(),
                addMealType: AddMealType.lunchType,
                intakeList: lunchIntakeList,
                onDeleteIntakeCallback: onDeleteIntake,
                onItemDragCallback: onIntakeItemDrag,
                onItemTappedCallback: onIntakeItemTapped,
                usesImperialUnits: usesImperialUnits,
                showMealMacros: showMealMacros,
                mealKcalTarget: lunchKcalTarget,
              ),
            if (IntakeVerticalList.isShown(
              sharePct: dinnerSharePct,
              intakes: dinnerIntakeList,
            ))
              IntakeVerticalList(
                day: selectedDay,
                title: S.of(context).dinnerLabel,
                addMealType: AddMealType.dinnerType,
                listIcon: IntakeTypeEntity.dinner.getIconData(),
                intakeList: dinnerIntakeList,
                onDeleteIntakeCallback: onDeleteIntake,
                onItemDragCallback: onIntakeItemDrag,
                onItemTappedCallback: onIntakeItemTapped,
                usesImperialUnits: usesImperialUnits,
                showMealMacros: showMealMacros,
                mealKcalTarget: dinnerKcalTarget,
              ),
            if (IntakeVerticalList.isShown(
              sharePct: snackSharePct,
              intakes: snackIntakeList,
            ))
              IntakeVerticalList(
                day: selectedDay,
                title: S.of(context).snackLabel,
                listIcon: IntakeTypeEntity.snack.getIconData(),
                addMealType: AddMealType.snackType,
                intakeList: snackIntakeList,
                onDeleteIntakeCallback: onDeleteIntake,
                onItemDragCallback: onIntakeItemDrag,
                onItemTappedCallback: onIntakeItemTapped,
                usesImperialUnits: usesImperialUnits,
                showMealMacros: showMealMacros,
                mealKcalTarget: snackKcalTarget,
              ),
            if (showActivityTracking)
              ActivityVerticalList(
                day: selectedDay,
                title: '运动',
                userActivityList: userActivities,
                onItemLongPressedCallback: onActivityItemLongPressed,
                onItemTappedCallback: onActivityItemTapped,
                onItemDragCallback: onActivityItemDrag,
              ),
            const SizedBox(height: 116.0),
          ],
        ),
        ),
        ),
        // 右下角 2 枚紧凑快捷圆按钮：喝水 / 食物，手指滑动时变淡、松手瞬间恢复
        Positioned(
          right: 16,
          bottom: MediaQuery.of(context).padding.bottom + 12,
          child: AnimatedOpacity(
            opacity: _isScrolling ? 0.22 : 1.0,
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOut,
            child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _FloatingQuickCircle(
                icon: Icons.water_drop_outlined,
                color: const Color(0xFF36BFE8),
                tooltip: '快速记录喝水',
                onTap: () {
                  HapticFeedback.lightImpact();
                  showQuickWaterSheet(context);
                },
              ),
              const SizedBox(height: 10),
              _FloatingQuickCircle(
                icon: Icons.eco_outlined,
                color: const Color(0xFF45B889),
                tooltip: '食物库',
                onTap: () {
                  HapticFeedback.lightImpact();
                  final now = DateTime.now();
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => FoodLibraryPage(
                        targetDay: selectedDay,
                        initialMealType: MealTypeSuggester.suggestFromTime(now),
                      ),
                    ),
                  );
                },
              ),
              if (_snapLaterEnabled) ...[
                const SizedBox(height: 10),
                _FloatingQuickCircle(
                  icon: Icons.photo_camera_outlined,
                  color: const Color(0xFF5B8DEF),
                  tooltip: '先拍后记',
                  onTap: _captureSnapLaterPhoto,
                ),
              ],
            ],
          ),
          ),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: Visibility(
            visible: _isDragging,
            child: Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.paddingOf(context).bottom + 92,
              ),
              child: SizedBox(
                height: 62,
                child: Stack(
                  children: [
                    DragTarget<IntakeEntity>(
                      onAcceptWithDetails: (data) {
                        _confirmDelete(context, data.data);
                      },
                      onLeave: (data) {
                        setState(() {
                          _isIntakeDragging = false;
                        });
                      },
                      builder: (context, candidateData, rejectedData) {
                        final hovering = candidateData.isNotEmpty;
                        return AnimatedContainer(
                          duration: const Duration(milliseconds: 140),
                          margin: const EdgeInsets.symmetric(
                            horizontal: Dimens.spacing16,
                          ),
                          decoration: BoxDecoration(
                            color: hovering
                                ? Theme.of(context).colorScheme.error
                                : Theme.of(context)
                                    .colorScheme
                                    .error
                                    .withValues(alpha: 0.92),
                            borderRadius: BorderRadius.circular(18),
                            boxShadow: [
                              BoxShadow(
                                color: Theme.of(context)
                                    .colorScheme
                                    .error
                                    .withValues(alpha: 0.32),
                                blurRadius: 16,
                                offset: const Offset(0, 6),
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.delete_outline_rounded,
                                size: 24,
                                color: Theme.of(context).colorScheme.onError,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                hovering ? '松手即可删除' : '拖到此处删除',
                                style: Theme.of(context)
                                    .textTheme
                                    .titleSmall
                                    ?.copyWith(
                                      color:
                                          Theme.of(context).colorScheme.onError,
                                      fontWeight: FontWeight.w700,
                                    ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                    DragTarget<UserActivityEntity>(
                      onAcceptWithDetails: (data) {
                        _confirmDeleteActivity(context, data.data);
                      },
                      onLeave: (data) {
                        setState(() {
                          _isActivityDragging = false;
                        });
                      },
                      builder: (context, candidateData, rejectedData) {
                        return const SizedBox.expand();
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  void onActivityItemLongPressed(
    BuildContext context,
    UserActivityEntity activityEntity,
  ) async {
    final deleteIntake = await showDialog<bool>(
      context: context,
      builder: (context) => const DeleteDialog(),
    );

    if (deleteIntake != null) {
      await _homeBloc.deleteUserActivityItem(activityEntity);
      _homeBloc.add(const LoadItemsEvent());
    }
  }

  void onIntakeItemLongPressed(
    BuildContext context,
    IntakeEntity intakeEntity,
  ) async {
    final deleteIntake = await showDialog<bool>(
      context: context,
      builder: (context) => const DeleteDialog(),
    );

    if (deleteIntake != null) {
      // The write can wait for the tracked-day lock (#1317), and Home
      // reloads only once it is stored, so it does not show the old totals.
      await _homeBloc.deleteIntakeItem(intakeEntity);
      _homeBloc.add(const LoadItemsEvent());
    }
  }

  void onIntakeItemDrag(bool isDragging) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      setState(() {
        _isIntakeDragging = isDragging;
      });
    });
  }

  void onActivityItemDrag(bool isDragging) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      setState(() {
        _isActivityDragging = isDragging;
      });
    });
  }

  void onActivityItemTapped(
    BuildContext context,
    UserActivityEntity activityEntity,
  ) async {
    final newDuration = await showDialog<double>(
      context: context,
      builder: (context) => EditActivityDialog(activityEntity: activityEntity),
    );
    if (newDuration != null) {
      await _homeBloc.updateUserActivityItem(activityEntity, newDuration);
      _homeBloc.add(const LoadItemsEvent());
    }
  }

  void onIntakeItemTapped(
    BuildContext context,
    IntakeEntity intakeEntity,
    bool usesImperialUnits,
  ) async {
    final changeIntakeAmount = await showDialog<double>(
      context: context,
      builder: (context) => EditDialog(
        intakeEntity: intakeEntity,
        usesImperialUnits: usesImperialUnits,
      ),
    );
    if (changeIntakeAmount != null) {
      await _homeBloc.updateIntakeItem(intakeEntity.id, {
        'amount': changeIntakeAmount,
      });
      _homeBloc.add(const LoadItemsEvent());
    }
  }

  Future<void> onDeleteIntake(
    IntakeEntity intake,
    TrackedDayEntity? trackedDayEntity,
  ) async {
    await _homeBloc.deleteIntakeItem(intake);
    _homeBloc.add(const LoadItemsEvent());
  }

  void _confirmDelete(BuildContext context, IntakeEntity intake) async {
    bool? delete = await showDialog<bool>(
      context: context,
      builder: (context) => const DeleteDialog(),
    );

    if (delete == true) {
      onDeleteIntake(intake, null);
    }
    setState(() {
      _isIntakeDragging = false;
    });
  }

  void _confirmDeleteActivity(
    BuildContext context,
    UserActivityEntity activity,
  ) async {
    final delete = await showDialog<bool>(
      context: context,
      builder: (context) => const DeleteDialog(),
    );
    if (delete == true) {
      await _homeBloc.deleteUserActivityItem(activity);
      _homeBloc.add(const LoadItemsEvent());
    }
    setState(() {
      _isActivityDragging = false;
    });
  }

  /// Show disclaimer dialog after build method
  void _showDisclaimerDialog(BuildContext context) async {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final dialogConfirmed = await showDialog<bool>(
        context: context,
        builder: (context) {
          return const DisclaimerDialog();
        },
      );
      if (dialogConfirmed != null) {
        _homeBloc.saveConfigData(dialogConfirmed);
        _homeBloc.add(const LoadItemsEvent());
      }
    });
  }

  /// Refresh page when day changes
  ///
  /// #139: HomeBloc.currentDay is the logical "today" (midnight of the
  /// configured day boundary). Comparing against a fresh logical "today"
  /// from the same wall clock requires knowing the offset, which we'd
  /// have to fetch from config asynchronously. Letting LoadItemsEvent
  /// re-resolve the offset and reload unconditionally on resume is the
  /// honest cheap path: it costs one config read plus a few Hive scans,
  /// and it is correct under any boundary setting.
  void _refreshPageOnDayChange() {
    _homeBloc.add(const LoadItemsEvent());
  }

  /// Picks up workouts that landed in the platform health store while the app
  /// was away — at launch and on every resume. Debounced, serialized and
  /// opt-in inside the use case, so this costs nothing on an ordinary resume;
  /// the diary only reloads when something actually came in. Failures are
  /// swallowed by [ImportWorkoutsUsecase.importIfDue]: there is no user
  /// waiting on this and nowhere to show an error.
  Future<void> _importHealthWorkouts() async {
    final result = await locator<HealthFullSyncService>().syncIfDue();
    if (!result.hasLocalChanges || !mounted) return;
    _homeBloc.add(const LoadItemsEvent());
    locator<DiaryBloc>().add(const LoadDiaryYearEvent());
    locator<CalendarDayBloc>().add(RefreshCalendarDayEvent());
  }
}

/// 首页顶部可左右滑动「水杯水位式」日期条（近 30 天）：
/// - 每个日期格像一个小水杯：底部填充已摄入热量比例，上方留空即剩余预算（超标用暖珊瑚红）
/// - 点击任意过去日期直接切换首页数据，最右侧小日历图标可进入完整打卡月历
class _HomeWeekStrip extends StatelessWidget {
  final DateTime today;
  final DateTime selectedDay;
  final Map<String, double> fillRatios;
  final ValueChanged<DateTime> onSelectDay;

  const _HomeWeekStrip({
    required this.today,
    required this.selectedDay,
    required this.fillRatios,
    required this.onSelectDay,
  });

  static const _labels = ['一', '二', '三', '四', '五', '六', '日'];
  static const int _dayCount = 31;

  String _dayKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(Dimens.spacing16, 4, Dimens.spacing16, 8),
      child: SizedBox(
        height: 66,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          reverse: true, // index 0 = 今天（靠右），向左滑可丝滑浏览过去 30 天
          itemCount: _dayCount,
          separatorBuilder: (_, _) => const SizedBox(width: 7),
          itemBuilder: (context, index) {
            final day = today.subtract(Duration(days: index));
            final isToday = index == 0;
            final isSelected = DateUtils.isSameDay(day, selectedDay);
            final rawRatio = fillRatios[_dayKey(day)] ?? 0.0;
            final isOver = rawRatio > 1.02;
            final fillFrac = rawRatio.clamp(0.0, 1.0);
            final fillColor = isOver ? scheme.error : scheme.primary;
            final topLabel = isToday
                ? '今天'
                : (day.day == 1
                    ? '${day.month}月'
                    : _labels[day.weekday - 1]);

            return GestureDetector(
              onTap: () => onSelectDay(day),
              child: SizedBox(
                width: 44,
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? scheme.primary
                            : (isDark
                                ? const Color(0xC8141B19)
                                : const Color(0xE8FFFFFF)),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        topLabel,
                        maxLines: 1,
                        style: textTheme.labelSmall?.copyWith(
                          color: isSelected
                              ? scheme.onPrimary
                              : (isToday ? scheme.primary : palette.textStrong),
                          fontWeight: isSelected || isToday
                              ? FontWeight.w800
                              : FontWeight.w600,
                          fontSize: 10.5,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    // 水杯式日期格：底部填充已吃比例，上方空余即剩余额度
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: palette.surface,
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(
                          color: isSelected
                              ? scheme.primary
                              : palette.border.withValues(alpha: 0.9),
                          width: isSelected ? 1.8 : 0.9,
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(11.8),
                        child: Stack(
                          alignment: Alignment.bottomCenter,
                          children: [
                            if (fillFrac > 0)
                              FractionallySizedBox(
                                widthFactor: 1.0,
                                heightFactor: fillFrac,
                                alignment: Alignment.bottomCenter,
                                child: Container(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        fillColor.withValues(
                                          alpha: isSelected
                                              ? (isDark ? 0.62 : 0.45)
                                              : (isDark ? 0.40 : 0.28),
                                        ),
                                        fillColor.withValues(
                                          alpha: isSelected
                                              ? (isDark ? 0.82 : 0.68)
                                              : (isDark ? 0.56 : 0.42),
                                        ),
                                      ],
                                    ),
                                    border: Border(
                                      top: BorderSide(
                                        color: fillColor.withValues(
                                          alpha: 0.78,
                                        ),
                                        width: 1.4,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            Center(
                              child: Text(
                                '${day.day}',
                                style: textTheme.titleSmall?.copyWith(
                                  color: isSelected
                                      ? (fillFrac > 0.65
                                          ? scheme.onPrimary
                                          : scheme.primary)
                                      : palette.textStrong,
                                  fontWeight: isSelected || isToday
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _FloatingQuickCircle extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String tooltip;
  final VoidCallback onTap;

  const _FloatingQuickCircle({
    required this.icon,
    required this.color,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Container(
        width: 46,
        height: 46,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color,
          border: Border.all(color: Colors.white.withValues(alpha: 0.35), width: 0.9),
          boxShadow: [
            BoxShadow(
              color: color.withValues(alpha: 0.35),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: Icon(icon, color: Colors.white, size: 22),
          ),
        ),
      ),
    );
  }
}

class _AnalyzeTodayDietPill extends StatelessWidget {
  final VoidCallback onTap;

  const _AnalyzeTodayDietPill({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final text = Theme.of(context).textTheme;
    return Material(
      color: isDark ? const Color(0xD8152321) : const Color(0xF0FFFFFF),
      shape: StadiumBorder(
        side: BorderSide(
          color: scheme.primary.withValues(alpha: 0.42),
          width: 1.0,
        ),
      ),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.auto_awesome_rounded,
                size: 15,
                color: scheme.primary,
              ),
              const SizedBox(width: 5),
              Text(
                '分析今日饮食',
                style: text.labelMedium?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
