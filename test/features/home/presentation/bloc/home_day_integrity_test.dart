import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_ce/hive.dart';
import 'package:opennutritracker/core/data/data_source/config_data_source.dart';
import 'package:opennutritracker/core/data/data_source/intake_data_source.dart';
import 'package:opennutritracker/core/data/data_source/recipe_data_source.dart';
import 'package:opennutritracker/core/data/data_source/tracked_day_data_source.dart';
import 'package:opennutritracker/core/data/dbo/config_dbo.dart';
import 'package:opennutritracker/core/data/dbo/intake_dbo.dart';
import 'package:opennutritracker/core/data/dbo/tracked_day_dbo.dart';
import 'package:opennutritracker/core/data/repository/config_repository.dart';
import 'package:opennutritracker/core/data/repository/intake_repository.dart';
import 'package:opennutritracker/core/data/repository/recipe_repository.dart';
import 'package:opennutritracker/core/data/repository/tracked_day_repository.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/entity/physical_activity_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_tracked_day_usecase.dart';
import 'package:opennutritracker/core/domain/entity/user_activity_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_entity.dart';
import 'package:opennutritracker/core/data/data_source/water_intake_data_source.dart';
import 'package:opennutritracker/core/data/dbo/water_intake_dbo.dart';
import 'package:opennutritracker/core/data/repository/water_intake_repository.dart';
import 'package:opennutritracker/features/supplies/data/supplies_repository.dart';
import 'package:opennutritracker/features/supplies/data/water_supply_link_store.dart';
import 'package:opennutritracker/features/supplies/domain/supply_item.dart';
import 'package:opennutritracker/core/domain/usecase/add_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/add_tracked_day_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/add_water_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/delete_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/delete_user_activity_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/delete_water_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_kcal_goal_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_macro_goal_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_activity_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_water_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/update_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/update_user_activity_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/home_appbar.dart';
import 'package:opennutritracker/core/utils/calc/day_boundary_calc.dart';
import 'package:opennutritracker/core/utils/widget/calorie_widget_labels.dart';
import 'package:opennutritracker/core/utils/widget/calorie_widget_snapshot.dart';
import 'package:opennutritracker/core/utils/widget/calorie_widget_writer.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_nutriments_entity.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/widgets/daily_nutrient_panel.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/generated/l10n.dart';

import '../../../../fixture/user_entity_fixtures.dart';
import '../../../../helpers/fake_hive_db_provider.dart';
import '../../../../helpers/hive_test_setup.dart';

class _FakeDeleteUserActivity extends Fake
    implements DeleteUserActivityUsecase {
  @override
  Future<void> deleteUserActivity(UserActivityEntity activity) async {}
}

class _Exercise extends Fake implements PhysicalActivityEntity {}

class _FakeUpdateUserActivity extends Fake
    implements UpdateUserActivityUsecase {
  @override
  Future<UserActivityEntity> updateUserActivity(
    UserActivityEntity activity,
    double newValue,
  ) async => UserActivityEntity(
    activity.id,
    0,
    newValue,
    activity.date,
    activity.physicalActivityEntity,
    externalId: activity.externalId,
  );
}

class _Context extends Fake implements BuildContext {}

/// 100 g of a 200 kcal-per-100 g toast, logged at noon on the 5th.
final _toast = IntakeEntity(
  id: 'toast',
  unit: 'g',
  amount: 100,
  type: IntakeTypeEntity.breakfast,
  meal: MealEntity(
    code: null,
    name: 'Toast',
    url: null,
    mealQuantity: '100',
    mealUnit: 'g',
    servingQuantity: 100,
    servingUnit: 'g',
    servingSize: null,
    nutriments: MealNutrimentsEntity(
      energyKcal100: 200,
      carbohydrates100: 40,
      fat100: 2,
      proteins100: 6,
      sugars100: null,
      saturatedFat100: null,
      fiber100: null,
    ),
    source: MealSourceEntity.custom,
  ),
  dateTime: DateTime(2026, 10, 5, 12),
);

class _NoActivities extends Fake implements GetUserActivityUsecase {
  @override
  Future<List<UserActivityEntity>> getUserActivityByDay(DateTime day, {
    int dayStartOffsetHours = 0,
    int dayStartOffsetMinutes = 0,
  }) async => [];
}

class _User extends Fake implements GetUserUsecase {
  @override
  Future<UserEntity> getUserData() async =>
      UserEntityFixtures.youngSedentaryMaleWantingToMaintainWeight;
}

class _KcalGoal extends Fake implements GetKcalGoalUsecase {
  @override
  Future<double> getKcalGoal({
    UserEntity? userEntity,
    double? totalKcalActivitiesParam,
    double? kcalUserAdjustment,
  }) async => 2000;
}

class _MacroGoal extends Fake implements GetMacroGoalUsecase {
  @override
  Future<double> getCarbsGoal(double totalCalorieGoal) async => 0;

  @override
  Future<double> getFatsGoal(double totalCalorieGoal) async => 0;

  @override
  Future<double> getProteinsGoal(double totalCalorieGoal) async => 0;
}

/// Drops a write from before a clear, as [HomeWidgetCalorieStore] does.
class _RecordingStore implements CalorieWidgetStore {
  final written = <CalorieWidgetSnapshot>[];

  @override
  int generation = 0;

  @override
  Future<void> write(
    CalorieWidgetSnapshot snapshot,
    CalorieWidgetLabels labels, {
    int? generation,
  }) async {
    if (generation != null && generation != this.generation) return;
    written.add(snapshot);
  }

  @override
  Future<void> clear() async => generation++;

  @override
  Future<void> relabel(S s) async {}
}

class _Meals extends GetIntakeUsecase {
  _Meals(super.intakes, super.recipes);

  Future<void> Function(DateTime)? beforeRead;

  @override
  Future<List<IntakeEntity>> getBreakfastIntakeByDay(
    DateTime day, {
    int dayStartOffsetHours = 0,
    int dayStartOffsetMinutes = 0,
  }) async {
    await beforeRead?.call(day);
    return super.getBreakfastIntakeByDay(
      day,
      dayStartOffsetHours: dayStartOffsetHours,
      dayStartOffsetMinutes: dayStartOffsetMinutes,
    );
  }
}

void main() {
  late Directory temp;
  late _Meals meals;
  late _RecordingStore store;

  late Box<TrackedDayDBO> trackedDayBox;
  late Box<IntakeDBO> intakeBox;
  late HomeBloc bloc;
  late DiaryBloc diary;
  late CalendarDayBloc calendar;

  setUpAll(registerHiveAdaptersOnce);

  setUp(() async {
    DayBoundaryCalc.clock = () => DateTime(2026, 10, 6, 12);
    temp = Directory.systemTemp.createTempSync('home_day_');
    Hive.init(temp.path);
    Future<Box<T>> open<T>(String name) =>
        Hive.openBox<T>(name);
    trackedDayBox = await open<TrackedDayDBO>('day');
    intakeBox = await open<IntakeDBO>('intake');
    final db = FakeHiveDBProvider(
      configBox: await open<ConfigDBO>('config'),
      intakeBox: intakeBox,
      waterIntakeBox: await open<WaterIntakeDBO>('water'),
      trackedDayBox: trackedDayBox,
    );
    final configDataSource = ConfigDataSource(db);
    await configDataSource.initializeConfig();
    await configDataSource.setConfigDayStartOffset(4, 30);
    final configRepository = ConfigRepository(configDataSource);
    final intakeRepository = IntakeRepository(IntakeDataSource(db));

    await intakeRepository.addIntake(_toast);
    await trackedDayBox.put(
      '2026-10-05',
      TrackedDayDBO(
        day: DateTime(2026, 10, 5),
        calorieGoal: 2000,
        caloriesTracked: 200,
        carbsGoal: 250,
        carbsTracked: 40,
        fatGoal: 70,
        fatTracked: 2,
        proteinGoal: 100,
        proteinTracked: 6,
      ),
    );

    meals = _Meals(intakeRepository, RecipeRepository(RecipeDataSource(db)));
    store = _RecordingStore();
    GetIt.instance
      ..registerSingleton<GetIntakeUsecase>(meals)
      ..registerSingleton<GetConfigUsecase>(GetConfigUsecase(configRepository));
    final tracked = TrackedDayRepository(TrackedDayDataSource(db));
    diary = DiaryBloc(
      GetTrackedDayUsecase(tracked),
      GetConfigUsecase(configRepository),
      meals,
    );
    calendar = CalendarDayBloc(
      _NoActivities(),
      meals,
      DeleteIntakeUsecase(intakeRepository),
      _FakeDeleteUserActivity(),
      GetTrackedDayUsecase(tracked),
      AddTrackedDayUsecase(tracked),
      UpdateIntakeUsecase(intakeRepository),
      _FakeUpdateUserActivity(),
      GetConfigUsecase(configRepository),
      AddConfigUsecase(configRepository),
    );
    GetIt.instance
      ..registerSingleton<DiaryBloc>(diary)
      ..registerSingleton<CalendarDayBloc>(calendar)
      ..registerSingleton<GetTrackedDayUsecase>(GetTrackedDayUsecase(tracked));
    final water = WaterIntakeRepository(WaterIntakeDataSource(db));
    bloc = HomeBloc(
      GetConfigUsecase(configRepository),
      AddConfigUsecase(configRepository),
      meals,
      DeleteIntakeUsecase(intakeRepository),
      UpdateIntakeUsecase(intakeRepository),
      _NoActivities(),
      _FakeDeleteUserActivity(),
      AddTrackedDayUsecase(TrackedDayRepository(TrackedDayDataSource(db))),
      _KcalGoal(),
      _MacroGoal(),
      _FakeUpdateUserActivity(),
      _User(),
      GetWaterIntakeUsecase(water),
      AddWaterIntakeUsecase(water),
      DeleteWaterIntakeUsecase(water),
      calorieWidgetStore: store,
    );
    GetIt.instance.registerSingleton<HomeBloc>(bloc);
  });

  tearDown(() async {
    DayBoundaryCalc.clock = DateTime.now;
    await bloc.close();
    await diary.close();
    await calendar.close();
    await GetIt.instance.reset();
    await Hive.close();
    temp.deleteSync(recursive: true);
  });

  Future<void> select(DateTime day) async {
    final loaded = bloc.stream.firstWhere(
      (state) => state is HomeLoadedState && state.selectedDay == day,
    );
    bloc.add(SelectHomeDayEvent(day));
    await loaded;
    await pumpEventQueue();
  }

  const item = SupplyItem(
    id: 'test',
    name: 'Toast',
    category: 'food',
    unit: 'g',
    capacity: 500,
    consumePerUse: 50,
    stockedAtMs: 1,
  );
  final supplies = SuppliesRepository();
  Future<SupplyItem> stock() async =>
      (await supplies.loadAll()).singleWhere((s) => s.id == item.id);

  test(
    'home and diary edits adjust only the linked intake, then delete once',
    () async {
      await supplies.upsert(item);
      final day = DateTime(2026, 10, 5);
      await SuppliesRepository.autoCheckInForMeal(
        mealName: 'Toast',
        amount: 100,
        unit: 'g',
        sourceRecordId: 'toast',
        businessDate: day,
      );
      await supplies.checkIn(item.id, businessDate: DateTime(2026, 10, 6));
      await bloc.updateIntakeItem('toast', {'amount': 150.0});
      expect((await stock()).remainingQuantity, 300);
      await calendar.updateIntakeItem('toast', {'amount': 50.0}, day);
      expect((await stock()).remainingQuantity, 400);
      await calendar.deleteIntakeItem(
        _Context(),
        IntakeEntity.fromIntakeDBO(intakeBox.values.single),
        day,
      );
      expect((await stock()).remainingQuantity, 450);
      expect((await stock()).checkedCountToday, 1);
      await pumpEventQueue();
    },
  );

  test(
    'water undo follows the removed entry across days and unlinked tiers',
    () async {
      await supplies.upsert(item);
      await WaterSupplyLinkStore.save(
        const WaterSupplyLinkConfig(
          enabled: true,
          tierToSupplyId: {550: 'test'},
        ),
      );
      final a = DateTime(2026, 10, 5);
      final b = DateTime(2026, 10, 6);
      await bloc.addWaterIntake(550, forDay: a);
      await bloc.addWaterIntake(550, forDay: b);
      await bloc.addWaterIntake(150, forDay: b);
      expect((await stock()).remainingQuantity, 400);
      expect((await stock()).checkedTodayFor('2026-10-06'), 1);
      await WaterSupplyLinkStore.save(const WaterSupplyLinkConfig());
      expect(await bloc.undoLastWaterIntake(forDay: b), isTrue);
      expect((await stock()).remainingQuantity, 400);
      expect(await bloc.undoLastWaterIntake(forDay: a), isTrue);
      expect((await stock()).remainingQuantity, 450);
      expect((await stock()).checkedTodayFor('2026-10-06'), 1);
      expect(await bloc.undoLastWaterIntake(forDay: a), isFalse);
      expect(await bloc.undoLastWaterIntake(forDay: b), isTrue);
      expect((await stock()).remainingQuantity, 500);
      expect((await stock()).checkedCountToday, 0);
      await pumpEventQueue();
    },
  );

  test(
    'failed water stock writes leave the original log safe to retry',
    () async {
      await WaterSupplyLinkStore.save(
        const WaterSupplyLinkConfig(
          enabled: true,
          tierToSupplyId: {550: 'test'},
        ),
      );
      final day = DateTime(2026, 10, 6);
      final water = Hive.box<WaterIntakeDBO>('water');
      final box = await Hive.openBox<String>('SuppliesBox');
      await box.put('test', 'invalid');
      await expectLater(
        bloc.addWaterIntake(550, forDay: day),
        throwsFormatException,
      );
      expect(water.isEmpty, isTrue);

      await supplies.upsert(item);
      await bloc.addWaterIntake(550, forDay: day);
      final id = water.values.single.id;
      final saved = box.get('test')!;
      await box.put('test', 'invalid');
      await expectLater(
        bloc.undoLastWaterIntake(forDay: day),
        throwsFormatException,
      );
      expect(water.values.single.id, id);
      await box.put('test', saved);
      expect(await bloc.undoLastWaterIntake(forDay: day), isTrue);
      expect((await stock()).remainingQuantity, 500);
      await pumpEventQueue();
    },
  );

  test('historical meal edits and deletion leave today and widget alone', () async {
    await select(DateTime(2026, 10, 5));
    await bloc.updateIntakeItem('toast', {'amount': 150.0});
    expect(trackedDayBox.get('2026-10-05')!.caloriesTracked, 300);
    await bloc.deleteIntakeItem(IntakeEntity.fromIntakeDBO(intakeBox.values.single));
    expect(trackedDayBox.get('2026-10-05')!.caloriesTracked, 0);
    expect(trackedDayBox.containsKey('2026-10-06'), isFalse);
    bloc.add(const LoadItemsEvent());
    await pumpEventQueue();
    expect(store.written, isEmpty);
    await select(DateTime(2026, 10, 6));
    expect(store.written.single.dayId, '2026-10-06');
  });

  test('imported midnight activity updates only the preceding day', () async {
    await select(DateTime(2026, 10, 5));
    UserActivityEntity activity(double kcal) => UserActivityEntity(
      'exercise', 0, kcal, DateTime(2026, 10, 6), _Exercise(),
      externalId: 'watch',
    );
    await bloc.updateUserActivityItem(activity(100), 150);
    expect(trackedDayBox.get('2026-10-05')!.calorieGoal, 2050);
    await bloc.deleteUserActivityItem(activity(150));
    await pumpEventQueue();
    expect(trackedDayBox.get('2026-10-05')!.calorieGoal, 1900);
    expect(trackedDayBox.containsKey('2026-10-06'), isFalse);
    expect(store.written, isEmpty);
  });

  test('calendar A-B-A drops the first A even when its date matches', () async {
    final release = Completer<void>();
    final started = Completer<void>();
    final first = DateTime(2026, 10, 5);
    meals.beforeRead = (day) async {
      if (!started.isCompleted) {
        started.complete();
        await release.future;
      }
    };
    calendar.add(LoadCalendarDayEvent(first));
    await started.future;
    calendar.add(LoadCalendarDayEvent(DateTime(2026, 10, 4)));
    await pumpEventQueue();
    calendar.add(LoadCalendarDayEvent(first));
    await pumpEventQueue();
    expect((calendar.state as CalendarDayLoaded).breakfastIntakeList, isNotEmpty);
    await intakeBox.clear();
    release.complete();
    await pumpEventQueue();
    expect((calendar.state as CalendarDayLoaded).breakfastIntakeList, isNotEmpty);
  });

  test('late home results cannot replace a newer date', () async {
    final started = Completer<void>();
    final release = Completer<void>();
    meals.beforeRead = (day) async {
      if (day.day == 6) {
        started.complete();
        await release.future;
      }
    };
    bloc.add(const LoadItemsEvent());
    await started.future;
    await select(DateTime(2026, 10, 5));
    release.complete();
    await pumpEventQueue();
    expect((bloc.state as HomeLoadedState).selectedDay.day, 5);
    expect(store.written, isEmpty);
  });

  testWidgets('header and home follow 04:30 across midnight', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(appBar: HomeAppbar())));
    for (final time in [DateTime(2026, 10, 6), DateTime(2026, 10, 6, 4, 29), DateTime(2026, 10, 6, 4, 30)]) {
      DayBoundaryCalc.clock = () => time;
      final expected = time.minute == 30 ? 6 : 5;
      await tester.runAsync(() async {
        bloc.add(const LoadItemsEvent());
        for (var i = 0; i < 40 && bloc.currentDay.day != expected; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await tester.pump();
      await tester.runAsync(() async {
        for (var i = 0; i < 40 && diary.currentDay.day != expected; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pump();
      expect(bloc.currentDay.day, expected);
      expect(diary.currentDay.day, expected);
      expect(find.text('10月$expected日'), findsOneWidget);
    }
    await tester.runAsync(() async {
      await bloc.close();
      await diary.close();
    });
  });

  testWidgets('a failed week offers retry without a single-day average', (tester) async {
    meals.beforeRead = (_) async => throw StateError('week failed');
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: S.localizationsDelegates,
      home: Scaffold(body: SingleChildScrollView(child: DailyNutrientPanel(
        intakes: [_toast],
        selectedDay: DateTime(2026, 10, 5),
      ))),
    ));
    await tester.tap(find.byType(ExpansionTile));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Week'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(find.text('Retry'), findsOneWidget);
    expect(find.textContaining('Toast'), findsNothing);
    meals.beforeRead = null;
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('rapid day switches drop a stale 7-day average response', (tester) async {
    final citrus = IntakeEntity(
      id: 'citrus',
      unit: 'g',
      amount: 100,
      type: IntakeTypeEntity.breakfast,
      meal: MealEntity(
        code: null,
        name: 'Citrus',
        url: null,
        mealQuantity: '100',
        mealUnit: 'g',
        servingQuantity: 100,
        servingUnit: 'g',
        servingSize: null,
        nutriments: MealNutrimentsEntity(
          energyKcal100: 50,
          carbohydrates100: 12,
          fat100: 0,
          proteins100: 1,
          sugars100: null,
          saturatedFat100: null,
          fiber100: null,
          vitaminC100: 700,
        ),
        source: MealSourceEntity.custom,
      ),
      dateTime: DateTime(2026, 10, 5, 12),
    );
    final milk = IntakeEntity(
      id: 'milk',
      unit: 'g',
      amount: 100,
      type: IntakeTypeEntity.breakfast,
      meal: MealEntity(
        code: null,
        name: 'Milk',
        url: null,
        mealQuantity: '100',
        mealUnit: 'g',
        servingQuantity: 100,
        servingUnit: 'g',
        servingSize: null,
        nutriments: MealNutrimentsEntity(
          energyKcal100: 60,
          carbohydrates100: 5,
          fat100: 3,
          proteins100: 3,
          sugars100: null,
          saturatedFat100: null,
          fiber100: null,
          calcium100: 700,
        ),
        source: MealSourceEntity.custom,
      ),
      dateTime: DateTime(2026, 9, 20, 12),
    );
    await tester.runAsync(() async {
      await intakeBox.add(IntakeDBO.fromIntakeEntity(citrus));
      await intakeBox.add(IntakeDBO.fromIntakeEntity(milk));
    });

    final oldStarted = Completer<void>();
    final releaseOld = Completer<void>();
    meals.beforeRead = (day) async {
      if (day.month == 10 && day.day == 5 && !oldStarted.isCompleted) {
        oldStarted.complete();
        await releaseOld.future;
      }
    };

    Widget panelFor(DateTime day, List<IntakeEntity> intakes) => MaterialApp(
      localizationsDelegates: S.localizationsDelegates,
      home: Scaffold(
        body: SingleChildScrollView(
          child: DailyNutrientPanel(intakes: intakes, selectedDay: day),
        ),
      ),
    );

    await tester.pumpWidget(panelFor(DateTime(2026, 10, 5), [citrus]));
    await tester.tap(find.byType(ExpansionTile));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('Week'));
    await tester.pump();
    await tester.runAsync(() => oldStarted.future);

    // Rapidly switch to another date before the first 7-day request completes.
    await tester.pumpWidget(panelFor(DateTime(2026, 9, 20), [milk]));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(find.textContaining('Milk'), findsOneWidget);
    expect(find.textContaining('Citrus'), findsNothing);

    // Late response from the previous date must be discarded.
    releaseOld.complete();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(find.textContaining('Milk'), findsOneWidget);
    expect(find.textContaining('Citrus'), findsNothing);
  });
}
