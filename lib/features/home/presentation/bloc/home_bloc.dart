import 'package:collection/collection.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:opennutritracker/core/data/repository/tracked_day_repository.dart';
import 'package:opennutritracker/core/domain/entity/body_weight_unit_entity.dart';
import 'package:opennutritracker/core/domain/entity/calories_profile_entity.dart';
import 'package:opennutritracker/core/domain/entity/config_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_gender_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_activity_entity.dart';
import 'package:opennutritracker/core/domain/entity/water_intake_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/add_tracked_day_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/add_water_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/delete_water_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_water_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/delete_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/delete_user_activity_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_kcal_goal_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_macro_goal_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_activity_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/update_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/update_user_activity_usecase.dart';
import 'package:opennutritracker/core/utils/calc/calorie_goal_calc.dart';
import 'package:opennutritracker/core/utils/calc/day_boundary_calc.dart';
import 'package:opennutritracker/core/utils/widget/calorie_widget_labels.dart';
import 'package:opennutritracker/core/utils/widget/calorie_widget_snapshot.dart';
import 'package:opennutritracker/core/utils/widget/calorie_widget_writer.dart';
import 'package:opennutritracker/core/utils/calc/macro_calc.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/tracked_day_lock.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/home/domain/undo_water_and_supply.dart';
import 'package:opennutritracker/features/supplies/data/supplies_repository.dart';
import 'package:opennutritracker/features/supplies/data/water_supply_link_store.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';

part 'home_event.dart';

part 'home_state.dart';

class HomeBloc extends Bloc<HomeEvent, HomeState> {
  final GetConfigUsecase _getConfigUsecase;
  final AddConfigUsecase _addConfigUsecase;
  final GetIntakeUsecase _getIntakeUsecase;
  final DeleteIntakeUsecase _deleteIntakeUsecase;
  final UpdateIntakeUsecase _updateIntakeUsecase;
  final GetUserActivityUsecase _getUserActivityUsecase;
  final DeleteUserActivityUsecase _deleteUserActivityUsecase;
  final AddTrackedDayUsecase _addTrackedDayUseCase;
  final GetKcalGoalUsecase _getKcalGoalUsecase;
  final GetMacroGoalUsecase _getMacroGoalUsecase;
  final UpdateUserActivityUsecase _updateUserActivityUsecase;
  final GetUserUsecase _getUserUsecase;
  final GetWaterIntakeUsecase _getWaterIntakeUsecase;
  final AddWaterIntakeUsecase _addWaterIntakeUsecase;
  final DeleteWaterIntakeUsecase _deleteWaterIntakeUsecase;
  final CalorieWidgetStore _calorieWidgetStore;

  DateTime currentDay = DateTime.now();
  DateTime? selectedDay;
  int _generation = 0;

  @override
  Future<void> close() {
    ++_generation;
    return super.close();
  }

  HomeBloc(
    this._getConfigUsecase,
    this._addConfigUsecase,
    this._getIntakeUsecase,
    this._deleteIntakeUsecase,
    this._updateIntakeUsecase,
    this._getUserActivityUsecase,
    this._deleteUserActivityUsecase,
    this._addTrackedDayUseCase,
    this._getKcalGoalUsecase,
    this._getMacroGoalUsecase,
    this._updateUserActivityUsecase,
    this._getUserUsecase,
    this._getWaterIntakeUsecase,
    this._addWaterIntakeUsecase,
    this._deleteWaterIntakeUsecase, {
    CalorieWidgetStore? calorieWidgetStore,
  }) : _calorieWidgetStore = calorieWidgetStore ?? HomeWidgetCalorieStore(),
       super(HomeInitial()) {
    on<SelectHomeDayEvent>((event, emit) {
      ++_generation;
      final picked = DateTime(event.day.year, event.day.month, event.day.day);
      final today = DateTime(currentDay.year, currentDay.month, currentDay.day);
      selectedDay = picked == today ? null : picked;
      add(const LoadItemsEvent());
    });

    on<LoadItemsEvent>((event, emit) async {
      final request = ++_generation;
      // 已有加载态数据时原地刷新，避免切换日期或批量删除时整页闪烁/数字从 0 抽动
      if (state is! HomeLoadedState) {
        emit(HomeLoadingState());
      }
      // A profile switch or delete-all may clear the widget while this
      // load is still reading; the store then drops what it read.
      final widgetGeneration = _calorieWidgetStore.generation;

      final configData = await _getConfigUsecase.getConfig();
      if (request != _generation) return;
      final dayStartOffsetHours = configData.dayStartOffsetHours;
      final dayStartOffsetMinutes = configData.dayStartOffsetMinutes;
      final loadDay = DayBoundaryCalc.currentLogicalDayMinutes(
        configData.dayStartOffsetTotalMinutes,
      );
      currentDay = loadDay;
      final targetDay = selectedDay ?? loadDay;
      final usesImperialUnits = configData.usesImperialFoodUnits;
      final bodyWeightUnit = configData.bodyWeightUnit;
      final showDisclaimerDialog = !configData.hasAcceptedDisclaimer;
      final showMealMacros = configData.showMealMacros;
      final showActivityTracking = configData.showActivityTracking;

      // 并行读取当日四餐、运动、喝水与用户资料，避免 7 次串行 await 拖慢首页刷新
      final (
        breakfastIntakeList,
        lunchIntakeList,
        dinnerIntakeList,
        snackIntakeList,
        userActivities,
        waterIntakes,
        user,
      ) = await (
        _getIntakeUsecase.getBreakfastIntakeByDay(
          targetDay,
          dayStartOffsetHours: dayStartOffsetHours,
          dayStartOffsetMinutes: dayStartOffsetMinutes,
        ),
        _getIntakeUsecase.getLunchIntakeByDay(
          targetDay,
          dayStartOffsetHours: dayStartOffsetHours,
          dayStartOffsetMinutes: dayStartOffsetMinutes,
        ),
        _getIntakeUsecase.getDinnerIntakeByDay(
          targetDay,
          dayStartOffsetHours: dayStartOffsetHours,
          dayStartOffsetMinutes: dayStartOffsetMinutes,
        ),
        _getIntakeUsecase.getSnackIntakeByDay(
          targetDay,
          dayStartOffsetHours: dayStartOffsetHours,
          dayStartOffsetMinutes: dayStartOffsetMinutes,
        ),
        _getUserActivityUsecase.getUserActivityByDay(
          targetDay,
          dayStartOffsetHours: dayStartOffsetHours,
          dayStartOffsetMinutes: dayStartOffsetMinutes,
        ),
        _getWaterIntakeUsecase.getEntriesForDay(
          targetDay,
          dayStartOffsetTotalMinutes: configData.dayStartOffsetTotalMinutes,
        ),
        _getUserUsecase.getUserData(),
      ).wait;

      final totalBreakfastKcal = getTotalKcal(breakfastIntakeList);
      final totalBreakfastCarbs = getTotalCarbs(breakfastIntakeList);
      final totalBreakfastFats = getTotalFats(breakfastIntakeList);
      final totalBreakfastProteins = getTotalProteins(breakfastIntakeList);

      final totalLunchKcal = getTotalKcal(lunchIntakeList);
      final totalLunchCarbs = getTotalCarbs(lunchIntakeList);
      final totalLunchFats = getTotalFats(lunchIntakeList);
      final totalLunchProteins = getTotalProteins(lunchIntakeList);

      final totalDinnerKcal = getTotalKcal(dinnerIntakeList);
      final totalDinnerCarbs = getTotalCarbs(dinnerIntakeList);
      final totalDinnerFats = getTotalFats(dinnerIntakeList);
      final totalDinnerProteins = getTotalProteins(dinnerIntakeList);

      final totalSnackKcal = getTotalKcal(snackIntakeList);
      final totalSnackCarbs = getTotalCarbs(snackIntakeList);
      final totalSnackFats = getTotalFats(snackIntakeList);
      final totalSnackProteins = getTotalProteins(snackIntakeList);

      final totalKcalIntake =
          totalBreakfastKcal +
          totalLunchKcal +
          totalDinnerKcal +
          totalSnackKcal;
      final totalCarbsIntake =
          totalBreakfastCarbs +
          totalLunchCarbs +
          totalDinnerCarbs +
          totalSnackCarbs;
      final totalFatsIntake =
          totalBreakfastFats +
          totalLunchFats +
          totalDinnerFats +
          totalSnackFats;
      final totalProteinsIntake =
          totalBreakfastProteins +
          totalLunchProteins +
          totalDinnerProteins +
          totalSnackProteins;

      final workoutMultiplier = configData.healthWorkoutKcalMultiplier ?? 0.5;
      final totalKcalActivities = userActivities
          .map(
            (activity) =>
                (activity.sourceReportedKcal ?? activity.burnedKcal) *
                workoutMultiplier,
          )
          .toList()
          .sum;

      final totalWaterMl = waterIntakes
          .map((entry) => entry.amountMl)
          .fold<int>(0, (sum, ml) => sum + ml);

      // 每日基础热量预算（不含运动补偿），用于统一换算三大营养素目标
      final baseKcalBudget = await _getKcalGoalUsecase.getKcalGoal(
        userEntity: user,
        totalKcalActivitiesParam: 0,
      );
      final totalKcalGoal = baseKcalBudget + totalKcalActivities;
      final (totalCarbsGoal, totalFatsGoal, totalProteinsGoal) = await (
        _getMacroGoalUsecase.getCarbsGoal(baseKcalBudget),
        _getMacroGoalUsecase.getFatsGoal(baseKcalBudget),
        _getMacroGoalUsecase.getProteinsGoal(baseKcalBudget),
      ).wait;

      // 读取近 35 天每日已吃占比，驱动首页顶部日期条「水杯水位式」热量进度
      final fillRatios = <String, double>{};
      String dayKey(DateTime d) =>
          '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      try {
        final trackedList = await locator<TrackedDayRepository>()
            .getTrackedDayByRange(
              loadDay.subtract(const Duration(days: 35)),
              loadDay,
            );
        for (final td in trackedList) {
          final goal = td.calorieGoal > 0 ? td.calorieGoal : baseKcalBudget;
          if (goal > 0 && td.caloriesTracked > 0) {
            fillRatios[dayKey(td.day)] = td.caloriesTracked / goal;
          }
        }
      } catch (_) {}
      if (totalKcalGoal > 0 && totalKcalIntake > 0) {
        fillRatios[dayKey(targetDay)] = totalKcalIntake / totalKcalGoal;
      } else {
        fillRatios.remove(dayKey(targetDay));
      }

      final totalKcalLeft = CalorieGoalCalc.getDailyKcalLeft(
        totalKcalGoal,
        totalKcalIntake,
      );

      // #150: derive recommended per-meal kcal targets from the saved share.
      final breakfastKcalTarget = configData.targetKcalForMeal(
        ConfigEntity.mealKeyBreakfast,
        totalKcalGoal,
      );
      final lunchKcalTarget = configData.targetKcalForMeal(
        ConfigEntity.mealKeyLunch,
        totalKcalGoal,
      );
      final dinnerKcalTarget = configData.targetKcalForMeal(
        ConfigEntity.mealKeyDinner,
        totalKcalGoal,
      );
      final snackKcalTarget = configData.targetKcalForMeal(
        ConfigEntity.mealKeySnack,
        totalKcalGoal,
      );

      if (request != _generation) return;
      emit(
        HomeLoadedState(
          showDisclaimerDialog: showDisclaimerDialog,
          totalKcalDaily: totalKcalGoal,
          totalKcalLeft: totalKcalLeft,
          totalKcalSupplied: totalKcalIntake,
          totalKcalBurned: totalKcalActivities,
          totalCarbsIntake: totalCarbsIntake,
          totalFatsIntake: totalFatsIntake,
          totalCarbsGoal: totalCarbsGoal,
          totalFatsGoal: totalFatsGoal,
          totalProteinsGoal: totalProteinsGoal,
          totalProteinsIntake: totalProteinsIntake,
          breakfastIntakeList: breakfastIntakeList,
          lunchIntakeList: lunchIntakeList,
          dinnerIntakeList: dinnerIntakeList,
          snackIntakeList: snackIntakeList,
          userActivityList: userActivities,
          usesImperialUnits: usesImperialUnits,
          bodyWeightUnit: bodyWeightUnit,
          showActivityTracking: showActivityTracking,
          showMealMacros: showMealMacros,
          userWeightKg: user.weightKG,
          breakfastKcalTarget: breakfastKcalTarget,
          lunchKcalTarget: lunchKcalTarget,
          dinnerKcalTarget: dinnerKcalTarget,
          snackKcalTarget: snackKcalTarget,
          breakfastSharePct:
              configData.mealKcalSharesPct[ConfigEntity.mealKeyBreakfast] ?? 0,
          lunchSharePct:
              configData.mealKcalSharesPct[ConfigEntity.mealKeyLunch] ?? 0,
          dinnerSharePct:
              configData.mealKcalSharesPct[ConfigEntity.mealKeyDinner] ?? 0,
          snackSharePct:
              configData.mealKcalSharesPct[ConfigEntity.mealKeySnack] ?? 0,
          userGender: user.gender,
          userCaloriesProfile: user.caloriesProfile,
          waterMlToday: totalWaterMl,
          waterGoalMl: configData.effectiveDailyWaterGoalMl(
            user.gender,
            caloriesProfile: user.caloriesProfile,
          ),
          waterIntakes: waterIntakes,
          currentDay: loadDay,
          dayStartOffsetTotalMinutes: configData.dayStartOffsetTotalMinutes,
          selectedDay: targetDay,
          recentDayFillRatios: fillRatios,
        ),
      );
      if (targetDay != loadDay ||
          loadDay != DayBoundaryCalc.currentLogicalDayMinutes(
            configData.dayStartOffsetTotalMinutes,
          )) {
        return;
      }
      await _publishCalorieWidget(
        consumedKcal: totalKcalIntake,
        goalKcal: totalKcalGoal,
        // The day this load read, not the one it finishes in: a load that
        // crosses the day boundary publishes the old day's figures under
        // the old day, which the widget expires at once instead of
        // showing them as the new day's.
        offsetMinutes: configData.dayStartOffsetTotalMinutes,
        logicalDay: loadDay,
        generation: widgetGeneration,
        macros: CalorieWidgetMacros(
          proteinIntakeG: totalProteinsIntake.round(),
          proteinGoalG: totalProteinsGoal.round(),
          carbsIntakeG: totalCarbsIntake.round(),
          carbsGoalG: totalCarbsGoal.round(),
          fatsIntakeG: totalFatsIntake.round(),
          fatsGoalG: totalFatsGoal.round(),
        ),
      );
    });
  }

  Future<void> _publishCalorieWidget({
    required double consumedKcal,
    required double goalKcal,
    required int offsetMinutes,
    required DateTime logicalDay,
    required int generation,
    CalorieWidgetMacros? macros,
  }) async {
    final snapshot = CalorieWidgetSnapshot.fromHome(
      consumedKcal: consumedKcal,
      goalKcal: goalKcal,
      offsetMinutes: offsetMinutes,
      logicalDay: logicalDay,
      macros: macros,
    );
    try {
      await _calorieWidgetStore.write(
        snapshot,
        CalorieWidgetLabels.forAppLocale(snapshot),
        generation: generation,
      );
    } catch (_) {
      // A widget write must not block the home screen.
    }
  }

  double getTotalKcal(List<IntakeEntity> intakeList) =>
      intakeList.map((intake) => intake.totalKcal).toList().sum;

  double getTotalCarbs(List<IntakeEntity> intakeList) =>
      intakeList.map((intake) => intake.totalCarbsGram).toList().sum;

  double getTotalFats(List<IntakeEntity> intakeList) =>
      intakeList.map((intake) => intake.totalFatsGram).toList().sum;

  double getTotalProteins(List<IntakeEntity> intakeList) =>
      intakeList.map((intake) => intake.totalProteinsGram).toList().sum;

  void saveConfigData(bool acceptedDisclaimer) async {
    _addConfigUsecase.setConfigDisclaimer(acceptedDisclaimer);
  }

  Future<void> updateIntakeItem(
    String intakeId,
    Map<String, dynamic> fields,
  ) async {
    // The day, the entry and its row under one lock, so no boundary move
    // or reconciliation lands between them (#1317).
    final dateTime = await withTrackedDayLockOnProfile(() async {
      // Get old intake values
      final oldIntakeObject = await _getIntakeUsecase.getIntakeById(intakeId);
      if (oldIntakeObject == null) return null;
      final dateTime = await _entryDay(oldIntakeObject.dateTime);
      final newIntakeObject = await _updateIntakeUsecase.updateIntake(
        intakeId,
        fields,
      );
      if (newIntakeObject == null) return null;
      await _updateIntakeTotals(dateTime, oldIntakeObject, newIntakeObject);
      await SuppliesRepository.onIntakeChanged(
        intakeId,
        amount: newIntakeObject.amount,
      );
      return dateTime;
    });
    if (dateTime == null) return;
    _updateDiaryPage(dateTime);
  }

  Future<void> _updateIntakeTotals(
    DateTime dateTime,
    IntakeEntity oldIntakeObject,
    IntakeEntity newIntakeObject,
  ) async {
    if (oldIntakeObject.amount > newIntakeObject.amount) {
      // Amounts shrunk
      await _addTrackedDayUseCase.removeDayCaloriesTracked(
        dateTime,
        oldIntakeObject.totalKcal - newIntakeObject.totalKcal,
      );
      await _addTrackedDayUseCase.removeDayMacrosTracked(
        dateTime,
        carbsTracked:
            oldIntakeObject.totalCarbsGram - newIntakeObject.totalCarbsGram,
        fatTracked:
            oldIntakeObject.totalFatsGram - newIntakeObject.totalFatsGram,
        proteinTracked:
            oldIntakeObject.totalProteinsGram -
            newIntakeObject.totalProteinsGram,
      );
    } else if (newIntakeObject.amount > oldIntakeObject.amount) {
      // Amounts gained
      await _addTrackedDayUseCase.addDayCaloriesTracked(
        dateTime,
        newIntakeObject.totalKcal - oldIntakeObject.totalKcal,
      );
      await _addTrackedDayUseCase.addDayMacrosTracked(
        dateTime,
        carbsTracked:
            newIntakeObject.totalCarbsGram - oldIntakeObject.totalCarbsGram,
        fatTracked:
            newIntakeObject.totalFatsGram - oldIntakeObject.totalFatsGram,
        proteinTracked:
            newIntakeObject.totalProteinsGram -
            oldIntakeObject.totalProteinsGram,
      );
    }
  }

  Future<void> deleteIntakeItem(IntakeEntity intakeEntity) async {
    // Held across the day, the entry and its row (#1317).
    final dateTime = await withTrackedDayLockOnProfile(() async {
      final dateTime = await _entryDay(intakeEntity.dateTime);
      await _deleteIntakeUsecase.deleteIntake(intakeEntity);
      await _addTrackedDayUseCase.removeDayCaloriesTracked(
        dateTime,
        intakeEntity.totalKcal,
      );
      await _addTrackedDayUseCase.removeDayMacrosTracked(
        dateTime,
        carbsTracked: intakeEntity.totalCarbsGram,
        fatTracked: intakeEntity.totalFatsGram,
        proteinTracked: intakeEntity.totalProteinsGram,
      );
      return dateTime;
    });

    if (dateTime == null) return;
    _updateDiaryPage(dateTime);
  }

  Future<void> deleteUserActivityItem(UserActivityEntity activityEntity) async {
    // Held across the day, the entry and its goal (#1317).
    final dateTime = await withTrackedDayLockOnProfile(() async {
      final dateTime = await _entryDay(
        activityEntity.date,
        clockReading: activityEntity.externalId != null,
      );
      await _deleteUserActivityUsecase.deleteUserActivity(activityEntity);
      await _addTrackedDayUseCase.reduceDayCalorieGoal(
        dateTime,
        activityEntity.burnedKcal,
      );

      final carbsAmount = MacroCalc.getTotalCarbsGoal(
        activityEntity.burnedKcal,
      );
      final fatAmount = MacroCalc.getTotalFatsGoal(activityEntity.burnedKcal);
      final proteinAmount = MacroCalc.getTotalProteinsGoal(
        activityEntity.burnedKcal,
      );

      await _addTrackedDayUseCase.reduceDayMacroGoals(
        dateTime,
        carbsAmount: carbsAmount,
        fatAmount: fatAmount,
        proteinAmount: proteinAmount,
      );
      return dateTime;
    });
    if (dateTime == null) return;
    _updateDiaryPage(dateTime);
    add(
      const LoadItemsEvent(),
    ); // #208: Reload home page to remove activity indicator
  }

  Future<void> updateUserActivityItem(
    UserActivityEntity activityEntity,
    double newDuration,
  ) async {
    // Held across the day, the entry and its goal (#1317).
    final dateTime = await withTrackedDayLockOnProfile(() async {
      final dateTime = await _entryDay(
        activityEntity.date,
        clockReading: activityEntity.externalId != null,
      );
      final newActivity = await _updateUserActivityUsecase.updateUserActivity(
        activityEntity,
        newDuration,
      );
      assert(newActivity != null);
      final kcalDiff = newActivity!.burnedKcal - activityEntity.burnedKcal;
      if (kcalDiff > 0) {
        await _addTrackedDayUseCase.increaseDayCalorieGoal(dateTime, kcalDiff);
        await _addTrackedDayUseCase.increaseDayMacroGoals(
          dateTime,
          carbsAmount: MacroCalc.getTotalCarbsGoal(kcalDiff),
          fatAmount: MacroCalc.getTotalFatsGoal(kcalDiff),
          proteinAmount: MacroCalc.getTotalProteinsGoal(kcalDiff),
        );
      } else if (kcalDiff < 0) {
        await _addTrackedDayUseCase.reduceDayCalorieGoal(
          dateTime,
          kcalDiff.abs(),
        );
        await _addTrackedDayUseCase.reduceDayMacroGoals(
          dateTime,
          carbsAmount: MacroCalc.getTotalCarbsGoal(kcalDiff.abs()),
          fatAmount: MacroCalc.getTotalFatsGoal(kcalDiff.abs()),
          proteinAmount: MacroCalc.getTotalProteinsGoal(kcalDiff.abs()),
        );
      }
      return dateTime;
    });
    if (dateTime == null) return;
    _updateDiaryPage(dateTime);
  }

  Future<void> _updateDiaryPage(DateTime day) async {
    locator<DiaryBloc>().add(const LoadDiaryYearEvent());
    locator<CalendarDayBloc>().add(RefreshCalendarDayEvent());
  }

  /// Logs a single water intake entry and reloads the home view so the
  /// chip updates immediately. Respects [selectedDay] (or explicit [forDay])
  /// when the user is viewing/backfilling a past day instead of today.
  Future<void> addWaterIntake(int amountMl, {DateTime? forDay}) async {
    if (amountMl <= 0) return;
    final targetDay = forDay ?? selectedDay;
    await withTrackedDayLockOnProfile(() async {
      final config = await _getConfigUsecase.getConfig();
      final now = DateTime.now();
      final offset = config.dayStartOffsetTotalMinutes;
      final today = DayBoundaryCalc.logicalDayOfMinutes(now, offset);
      final entryTime =
          targetDay == null ||
              DateTime(targetDay.year, targetDay.month, targetDay.day) == today
          ? now
          : DateTime(targetDay.year, targetDay.month, targetDay.day)
                .add(Duration(minutes: offset))
                .add(now.difference(today.add(Duration(minutes: offset))));
      final entry = WaterIntakeEntity(
        id: 'water-${now.microsecondsSinceEpoch}',
        dateTime: entryTime,
        amountMl: amountMl,
      );
      await _addWaterIntakeUsecase.addEntry(entry);
      try {
        await WaterSupplyLinkStore.deductForWaterMl(
          amountMl,
          sourceRecordId: entry.id,
          businessDate: DayBoundaryCalc.logicalDayOfMinutes(entryTime, offset),
        );
      } catch (_) {
        // The linked box failed. Leave the original water log safe to retry.
        await _deleteWaterIntakeUsecase.deleteEntry(entry.id);
        rethrow;
      }
    });
    add(const LoadItemsEvent());
  }

  /// Rolls back the most recent water entry for the currently viewed day
  /// ([forDay] ?? [selectedDay] ?? logical today).
  Future<bool> undoLastWaterIntake({DateTime? forDay}) async {
    final selected = forDay ?? selectedDay;
    final removed = await withTrackedDayLockOnProfile(() async {
      final config = await _getConfigUsecase.getConfig();
      final offset = config.dayStartOffsetTotalMinutes;
      final target =
          selected ?? DayBoundaryCalc.currentLogicalDayMinutes(offset);
      final entries = await _getWaterIntakeUsecase.getEntriesForDay(
        DateTime(target.year, target.month, target.day),
        dayStartOffsetTotalMinutes: offset,
      );
      if (entries.isEmpty) return false;
      entries.sort((a, b) => a.dateTime.compareTo(b.dateTime));
      final entry = entries.last;
      return undoWaterAndSupply(
        () async {
          await _deleteWaterIntakeUsecase.deleteEntry(entry.id);
          return true;
        },
        () async {
          try {
            await WaterSupplyLinkStore.undoLastDeduction(
              sourceRecordId: entry.id,
            );
          } catch (_) {
            await _addWaterIntakeUsecase.addEntry(entry);
            rethrow;
          }
        },
      );
    });
    if (removed == true) add(const LoadItemsEvent());
    return removed == true;
  }

  // Manual midnight labels are dates. Imported activities use clock time.
  Future<DateTime> _entryDay(DateTime moment, {bool clockReading = false}) async {
    final config = await _getConfigUsecase.getConfig();
    return DayBoundaryCalc.dayLabelOf(
      moment,
      config.dayStartOffsetTotalMinutes,
      clockReading: clockReading,
    );
  }
}
