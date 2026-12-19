import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:opennutritracker/core/data/data_source/remote_search_cache_data_source.dart';
import 'package:opennutritracker/core/domain/entity/app_theme_entity.dart';
import 'package:opennutritracker/core/domain/entity/config_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/entity/tracked_day_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/add_tracked_day_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/delete_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_kcal_goal_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_macro_goal_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_tracked_day_usecase.dart';
import 'package:opennutritracker/core/utils/calc/day_boundary_calc.dart';
import 'package:opennutritracker/core/domain/usecase/update_intake_usecase.dart';
import 'package:opennutritracker/features/add_meal/data/repository/products_repository.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_nutriments_entity.dart';
import 'package:opennutritracker/features/food_library/data/last_portion_store.dart';
import 'package:opennutritracker/features/meal_detail/presentation/bloc/meal_detail_bloc.dart';
import 'package:opennutritracker/features/meal_detail/util/intake_auto_merge_matcher.dart';
import 'package:opennutritracker/features/supplies/data/supplies_repository.dart';
import 'package:opennutritracker/features/supplies/domain/supply_item.dart';

class _FakeContext extends Fake implements BuildContext {}

class _Store {
  final intakes = <String, IntakeEntity>{};
  int deleteCalls = 0;
  double kcal = 0;
  double carbs = 0;
  double fat = 0;
  double protein = 0;
}

class _FakeAddIntake extends Fake implements AddIntakeUsecase {
  final _Store store;
  _FakeAddIntake(this.store);

  @override
  Future<void> addIntake(IntakeEntity intakeEntity) async {
    store.intakes[intakeEntity.id] = intakeEntity;
  }
}

class _FakeUpdateIntake extends Fake implements UpdateIntakeUsecase {
  final _Store store;
  _FakeUpdateIntake(this.store);

  @override
  Future<IntakeEntity?> updateIntake(
    String intakeId,
    Map<String, dynamic> intakeFields,
  ) async {
    final existing = store.intakes[intakeId];
    if (existing == null) return null;
    final updated = IntakeEntity(
      id: existing.id,
      unit: existing.unit,
      amount: (intakeFields['amount'] as double?) ?? existing.amount,
      type: existing.type,
      meal: existing.meal,
      dateTime: existing.dateTime,
    );
    store.intakes[intakeId] = updated;
    return updated;
  }
}

class _FakeDeleteIntake extends Fake implements DeleteIntakeUsecase {
  final _Store store;
  _FakeDeleteIntake(this.store);

  @override
  Future<void> deleteIntake(IntakeEntity intakeEntity) async {
    store.deleteCalls++;
    store.intakes.remove(intakeEntity.id);
  }
}

class _FakeGetIntake extends Fake implements GetIntakeUsecase {
  final _Store store;
  _FakeGetIntake(this.store);

  List<IntakeEntity> _query(
    IntakeTypeEntity type,
    DateTime day,
    int offsetHours,
    int offsetMinutes,
  ) {
    final totalMinutes = DayBoundaryCalc.totalMinutesOf(
      offsetHours,
      offsetMinutes,
    );
    return store.intakes.values
        .where(
          (item) =>
              item.type == type &&
              DayBoundaryCalc.isMomentInLogicalDayMinutes(
                day,
                item.dateTime,
                totalMinutes,
              ),
        )
        .toList();
  }

  @override
  Future<List<IntakeEntity>> getBreakfastIntakeByDay(
    DateTime day, {
    int dayStartOffsetHours = 0,
    int dayStartOffsetMinutes = 0,
  }) async => _query(
    IntakeTypeEntity.breakfast,
    day,
    dayStartOffsetHours,
    dayStartOffsetMinutes,
  );

  @override
  Future<List<IntakeEntity>> getLunchIntakeByDay(
    DateTime day, {
    int dayStartOffsetHours = 0,
    int dayStartOffsetMinutes = 0,
  }) async => _query(
    IntakeTypeEntity.lunch,
    day,
    dayStartOffsetHours,
    dayStartOffsetMinutes,
  );

  @override
  Future<List<IntakeEntity>> getDinnerIntakeByDay(
    DateTime day, {
    int dayStartOffsetHours = 0,
    int dayStartOffsetMinutes = 0,
  }) async => _query(
    IntakeTypeEntity.dinner,
    day,
    dayStartOffsetHours,
    dayStartOffsetMinutes,
  );

  @override
  Future<List<IntakeEntity>> getSnackIntakeByDay(
    DateTime day, {
    int dayStartOffsetHours = 0,
    int dayStartOffsetMinutes = 0,
  }) async => _query(
    IntakeTypeEntity.snack,
    day,
    dayStartOffsetHours,
    dayStartOffsetMinutes,
  );
}

class _FakeGetConfig extends Fake implements GetConfigUsecase {
  int offsetHours = 0;
  int offsetMinutes = 0;

  @override
  Future<ConfigEntity> getConfig() async => ConfigEntity(
    false,
    false,
    false,
    AppThemeEntity.system,
    dayStartOffsetHours: offsetHours,
    dayStartOffsetMinutes: offsetMinutes,
  );
}

class _FakeTrackedDay extends Fake implements AddTrackedDayUsecase {
  final _Store store;
  bool failMacros = false;
  _FakeTrackedDay(this.store);

  @override
  Future<bool> hasTrackedDay(DateTime day) async => true;

  @override
  Future<void> addDayCaloriesTracked(DateTime day, double calories) async {
    store.kcal += calories;
  }

  @override
  Future<void> addDayMacrosTracked(
    DateTime day, {
    double? carbsTracked,
    double? fatTracked,
    double? proteinTracked,
  }) async {
    store.carbs += carbsTracked ?? 0;
    store.fat += fatTracked ?? 0;
    store.protein += proteinTracked ?? 0;
    if (failMacros) throw StateError('macros write failed');
  }

  @override
  Future<void> reconcileDayTracked(
    DateTime day,
    double calories,
    double carbs,
    double fat,
    double protein,
  ) async {
    store
      ..kcal = calories
      ..carbs = carbs
      ..fat = fat
      ..protein = protein;
  }
}

class _FakeGetTrackedDay extends Fake implements GetTrackedDayUsecase {
  final _Store store;
  _FakeGetTrackedDay(this.store);

  @override
  Future<TrackedDayEntity?> getTrackedDay(DateTime day) async =>
      TrackedDayEntity(
        day: day,
        calorieGoal: 2000,
        caloriesTracked: store.kcal,
        carbsGoal: 200,
        carbsTracked: store.carbs,
        fatGoal: 60,
        fatTracked: store.fat,
        proteinGoal: 120,
        proteinTracked: store.protein,
      );
}

class _UnusedKcalGoal extends Fake implements GetKcalGoalUsecase {}

class _UnusedMacroGoal extends Fake implements GetMacroGoalUsecase {}

class _UnusedProducts extends Fake implements ProductsRepository {}

class _UnusedCache extends Fake implements RemoteSearchCacheDataSource {
  @override
  Future<void> touch(String code) async {}
}

MealEntity _meal({
  String? code,
  String? name = '水煮鸡胸肉',
  String? brands,
  MealSourceEntity source = MealSourceEntity.custom,
  double? kcal = 146.0,
  double? protein = 31.0,
  double? carbs = 0.0,
  double? fat = 2.0,
  double? sodium = 74.0,
}) => MealEntity(
  code: code,
  name: name,
  brands: brands,
  url: null,
  mealQuantity: '100',
  mealUnit: 'g',
  servingQuantity: null,
  servingUnit: 'g',
  servingSize: null,
  source: source,
  nutriments: MealNutrimentsEntity(
    energyKcal100: kcal,
    carbohydrates100: carbs,
    fat100: fat,
    proteins100: protein,
    sugars100: null,
    saturatedFat100: null,
    fiber100: null,
    sodium100: sodium,
  ),
);

IntakeEntity _intake({
  String id = 'id-1',
  String unit = 'g',
  double amount = 35,
  IntakeTypeEntity type = IntakeTypeEntity.lunch,
  DateTime? dateTime,
  MealEntity? meal,
}) => IntakeEntity(
  id: id,
  unit: unit,
  amount: amount,
  type: type,
  dateTime: dateTime ?? DateTime(2026, 12, 13, 12, 0),
  meal: meal ?? _meal(),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() async {
    tempDir = Directory.systemTemp.createTempSync('intake_auto_merge_');
    Hive.init(tempDir.path);
    await Hive.openBox<String>('LastPortionBox');
  });

  tearDownAll(() async {
    await Hive.close();
    tempDir.deleteSync(recursive: true);
  });

  group('IntakeAutoMergeMatcher.canMerge', () {
    test('matches identical meal in same slot with normalised unit', () {
      final a = _intake(unit: ' g ', amount: 35);
      final b = _intake(id: 'id-2', unit: 'G', amount: 70);
      expect(IntakeAutoMergeMatcher.canMerge(a, b), isTrue);
    });

    test('rejects different meal slot or unit', () {
      final lunch = _intake(type: IntakeTypeEntity.lunch, unit: 'g');
      final breakfast = _intake(type: IntakeTypeEntity.breakfast, unit: 'g');
      final ml = _intake(type: IntakeTypeEntity.lunch, unit: 'ml');
      expect(IntakeAutoMergeMatcher.canMerge(lunch, breakfast), isFalse);
      expect(IntakeAutoMergeMatcher.canMerge(lunch, ml), isFalse);
    });

    test('distinguishes flavour variants sharing the same code', () {
      final beef = _intake(
        meal: _meal(code: 'noodle-001', name: '荞麦面 · 红烧牛肉'),
      );
      final pepper = _intake(
        meal: _meal(code: 'noodle-001', name: '荞麦面 · 藤椒味'),
      );
      final beefAgain = _intake(
        meal: _meal(code: 'noodle-001', name: ' 荞麦面 · 红烧牛肉 '),
      );

      expect(IntakeAutoMergeMatcher.canMerge(beef, pepper), isFalse);
      expect(IntakeAutoMergeMatcher.canMerge(beef, beefAgain), isTrue);
    });

    test('checks source and brands when code is missing', () {
      final a = _intake(
        meal: _meal(
          code: null,
          name: '无糖酸奶',
          brands: 'BrandA',
          source: MealSourceEntity.custom,
        ),
      );
      final diffSource = _intake(
        meal: _meal(
          code: null,
          name: '无糖酸奶',
          brands: 'BrandA',
          source: MealSourceEntity.off,
        ),
      );
      final diffBrand = _intake(
        meal: _meal(
          code: null,
          name: '无糖酸奶',
          brands: 'BrandB',
          source: MealSourceEntity.custom,
        ),
      );
      final noBrand = _intake(
        meal: _meal(
          code: null,
          name: '无糖酸奶',
          brands: null,
          source: MealSourceEntity.custom,
        ),
      );

      expect(IntakeAutoMergeMatcher.canMerge(a, diffSource), isFalse);
      expect(IntakeAutoMergeMatcher.canMerge(a, diffBrand), isFalse);
      expect(IntakeAutoMergeMatcher.canMerge(a, noBrand), isTrue);
    });

    test('checks kcal, macro and sodium tolerances strictly', () {
      final base = _intake(meal: _meal(kcal: 146, protein: 31, sodium: 74));

      expect(
        IntakeAutoMergeMatcher.canMerge(
          base,
          _intake(meal: _meal(kcal: 146.5, protein: 31.2, sodium: 75.0)),
        ),
        isTrue,
      );
      expect(
        IntakeAutoMergeMatcher.canMerge(
          base,
          _intake(meal: _meal(kcal: 146.6, protein: 31.0, sodium: 74.0)),
        ),
        isFalse,
      );
      expect(
        IntakeAutoMergeMatcher.canMerge(
          base,
          _intake(meal: _meal(kcal: 146.0, protein: 31.3, sodium: 74.0)),
        ),
        isFalse,
      );
      expect(
        IntakeAutoMergeMatcher.canMerge(
          base,
          _intake(meal: _meal(kcal: 146.0, protein: 31.0, sodium: 75.1)),
        ),
        isFalse,
      );
      expect(
        IntakeAutoMergeMatcher.canMerge(
          base,
          _intake(meal: _meal(kcal: 146.0, protein: 31.0, sodium: null)),
        ),
        isFalse,
      );
      expect(
        IntakeAutoMergeMatcher.canMerge(
          _intake(meal: _meal(sodium: null)),
          _intake(meal: _meal(sodium: null)),
        ),
        isTrue,
      );
    });
  });

  test(
    'merged portions share one reversible intake across the day boundary',
    () async {
      final store = _Store();
      final config = _FakeGetConfig()..offsetHours = 4;
      final bloc = MealDetailBloc(
        _FakeAddIntake(store),
        _FakeTrackedDay(store),
        _UnusedKcalGoal(),
        _UnusedMacroGoal(),
        _FakeGetTrackedDay(store),
        _UnusedProducts(),
        _UnusedCache(),
        getIntake: _FakeGetIntake(store),
        updateIntake: _FakeUpdateIntake(store),
        getConfig: config,
      );
      addTearDown(bloc.close);
      final repo = SuppliesRepository();
      await repo.upsert(
        const SupplyItem(
          id: 'pack',
          name: 'Chicken',
          category: 'food',
          unit: 'g',
          capacity: 500,
          consumePerUse: 35,
          stockedAtMs: 1,
          linkedFoodId: 'chicken',
        ),
      );
      Future<SupplyItem> stock() async =>
          (await repo.loadAll()).singleWhere((item) => item.id == 'pack');
      DayBoundaryCalc.clock = () => DateTime(2026, 12, 13, 2);
      addTearDown(() => DayBoundaryCalc.clock = DateTime.now);
      for (final amount in ['35', '70']) {
        await bloc.addIntake(
          _FakeContext(),
          'serving#1',
          amount,
          IntakeTypeEntity.lunch,
          _meal(code: 'chicken'),
          amount == '35' ? DateTime.utc(2026, 12, 12) : DayBoundaryCalc.clock(),
        );
        expect(bloc.lastSupplyDeductions.single.delta, double.parse(amount));
      }
      final intake = store.intakes.values.single;
      expect((await stock()).remainingQuantity, 395);
      expect((await stock()).checkedTodayFor('2026-12-12'), 3);
      await repo.resizeIntake(intake.id, 70);
      expect((await stock()).remainingQuantity, 430);
      expect((await stock()).checkedCountToday, 2);
      await repo.reverseRecord(sourceType: 'meal', sourceRecordId: intake.id);
      expect((await stock()).remainingQuantity, 500);
      expect((await stock()).checkedCountToday, 0);
    },
  );

  group('MealDetailBloc.addIntake auto-merge', () {
    late _Store store;
    late _FakeTrackedDay trackedDay;
    late _FakeGetConfig getConfig;
    late List<double> supplyDeductedAmounts;
    late MealDetailBloc bloc;

    setUp(() {
      store = _Store();
      trackedDay = _FakeTrackedDay(store);
      getConfig = _FakeGetConfig();
      supplyDeductedAmounts = [];
      bloc = MealDetailBloc(
        _FakeAddIntake(store),
        trackedDay,
        _UnusedKcalGoal(),
        _UnusedMacroGoal(),
        _FakeGetTrackedDay(store),
        _UnusedProducts(),
        _UnusedCache(),
        deleteIntake: _FakeDeleteIntake(store),
        getIntake: _FakeGetIntake(store),
        updateIntake: _FakeUpdateIntake(store),
        getConfig: getConfig,
        supplyCheckIn: (meal, quantity, unit) async {
          supplyDeductedAmounts.add(quantity);
          return const [];
        },
      );
    });

    tearDown(() => bloc.close());

    test(
      'merges same-meal duplicate (35g + 70g -> 105g), adds only delta to '
      'TrackedDay and supplies, keeps single portion in LastPortionStore',
      () async {
        final chicken = _meal(name: '水煮鸡胸肉', kcal: 146, protein: 31, fat: 2);
        final today = DateTime.now();

        await bloc.addIntake(
          _FakeContext(),
          'g',
          '35',
          IntakeTypeEntity.lunch,
          chicken,
          today,
        );
        expect(store.intakes, hasLength(1));
        expect(bloc.lastMergedIntake, isNull);

        await bloc.addIntake(
          _FakeContext(),
          'g',
          '70',
          IntakeTypeEntity.lunch,
          chicken,
          today,
        );

        expect(store.intakes, hasLength(1));
        final merged = store.intakes.values.single;
        expect(merged.amount, 105.0);
        expect(merged.totalKcal, closeTo(153.3, 0.01));

        // TrackedDay received 35g then +70g delta (total 105g, never 140g).
        expect(store.kcal, closeTo(105 * 1.46, 0.01));
        expect(store.protein, closeTo(105 * 0.31, 0.01));

        // Supply check-in received only incremental quantities: 35, then 70.
        expect(supplyDeductedAmounts, [35.0, 70.0]);

        // Exposed merge summary reflects merged total.
        expect(bloc.lastMergedIntake, (
          foodName: '水煮鸡胸肉',
          totalAmount: 105.0,
          unit: 'g',
        ));

        // LastPortionStore remembers single-log portion (70g), not 105g.
        await Future<void>.delayed(Duration.zero);
        final savedPortion = await LastPortionStore.load(
          LastPortionStore.keyForMeal(chicken),
        );
        expect(savedPortion?.amount, 70.0);
        expect(savedPortion?.unit, 'g');
      },
    );

    test('does not merge across different meal types or logical days, and '
        'respects dayStartOffsetHours boundary', () async {
      getConfig.offsetHours = 4;
      final chicken = _meal(name: '水煮鸡胸肉');

      // 2026-12-12 22:30 -> logical day 2026-12-12 (dinner).
      await bloc.addIntake(
        _FakeContext(),
        'g',
        '35',
        IntakeTypeEntity.dinner,
        chicken,
        DateTime(2026, 12, 12, 22, 30),
      );
      // 2026-12-13 02:15 -> still logical day 2026-12-12 with 04:00 boundary!
      await bloc.addIntake(
        _FakeContext(),
        'g',
        '70',
        IntakeTypeEntity.dinner,
        chicken,
        DateTime(2026, 12, 13, 2, 15),
      );
      expect(store.intakes, hasLength(1));
      expect(store.intakes.values.single.amount, 105.0);

      // Same logical day, different meal slot (breakfast) -> separate row.
      await bloc.addIntake(
        _FakeContext(),
        'g',
        '50',
        IntakeTypeEntity.breakfast,
        chicken,
        DateTime(2026, 12, 13, 2, 20),
      );
      expect(store.intakes, hasLength(2));
      expect(bloc.lastMergedIntake, isNull);

      // Next logical day (2026-12-13 12:00, after 04:00) -> separate row.
      await bloc.addIntake(
        _FakeContext(),
        'g',
        '40',
        IntakeTypeEntity.dinner,
        chicken,
        DateTime(2026, 12, 13, 12, 0),
      );
      expect(store.intakes, hasLength(3));
      expect(bloc.lastMergedIntake, isNull);
    });

    test('keeps same-code different flavour names separate while merging '
        'matching flavour name', () async {
      final day = DateTime(2026, 12, 13, 12, 0);
      final beef = _meal(code: 'noodle-001', name: '荞麦面 · 红烧牛肉');
      final pepper = _meal(code: 'noodle-001', name: '荞麦面 · 藤椒味');

      await bloc.addIntake(
        _FakeContext(),
        'g',
        '60',
        IntakeTypeEntity.lunch,
        beef,
        day,
      );
      await bloc.addIntake(
        _FakeContext(),
        'g',
        '60',
        IntakeTypeEntity.lunch,
        pepper,
        day,
      );
      expect(store.intakes, hasLength(2));
      expect(bloc.lastMergedIntake, isNull);

      await bloc.addIntake(
        _FakeContext(),
        'g',
        '40',
        IntakeTypeEntity.lunch,
        beef,
        day,
      );
      expect(store.intakes, hasLength(2));
      final beefRow = store.intakes.values.firstWhere(
        (i) => i.meal.name == '荞麦面 · 红烧牛肉',
      );
      final pepperRow = store.intakes.values.firstWhere(
        (i) => i.meal.name == '荞麦面 · 藤椒味',
      );
      expect(beefRow.amount, 100.0);
      expect(pepperRow.amount, 60.0);
      expect(bloc.lastMergedIntake?.totalAmount, 100.0);
    });

    test(
      'does not merge when unit or nutrient/sodium density differs',
      () async {
        final day = DateTime(2026, 12, 13, 12, 0);
        final base = _meal(name: '纯牛奶', kcal: 64, sodium: 44);
        final highSodium = _meal(name: '纯牛奶', kcal: 64, sodium: 90);

        await bloc.addIntake(
          _FakeContext(),
          'ml',
          '200',
          IntakeTypeEntity.breakfast,
          base,
          day,
        );
        await bloc.addIntake(
          _FakeContext(),
          'g',
          '200',
          IntakeTypeEntity.breakfast,
          base,
          day,
        );
        await bloc.addIntake(
          _FakeContext(),
          'ml',
          '150',
          IntakeTypeEntity.breakfast,
          highSodium,
          day,
        );
        expect(store.intakes, hasLength(3));
        expect(bloc.lastMergedIntake, isNull);
      },
    );

    test('restores original amount without deleting row when TrackedDay throws '
        'during merge', () async {
      final day = DateTime(2026, 12, 13, 12, 0);
      final chicken = _meal(name: '水煮鸡胸肉', kcal: 146, protein: 31, fat: 2);

      await bloc.addIntake(
        _FakeContext(),
        'g',
        '35',
        IntakeTypeEntity.lunch,
        chicken,
        day,
      );
      final originalId = store.intakes.values.single.id;
      final kcalBefore = store.kcal;
      final proteinBefore = store.protein;

      trackedDay.failMacros = true;
      await expectLater(
        bloc.addIntake(
          _FakeContext(),
          'g',
          '70',
          IntakeTypeEntity.lunch,
          chicken,
          day,
        ),
        throwsStateError,
      );

      // Original row stays intact at 35g; deleteIntake was never called.
      expect(store.deleteCalls, 0);
      expect(store.intakes, hasLength(1));
      expect(store.intakes[originalId]?.amount, 35.0);
      expect(store.kcal, closeTo(kcalBefore, 0.001));
      expect(store.protein, closeTo(proteinBefore, 0.001));
      expect(bloc.lastMergedIntake, isNull);

      // Retrying after recovery merges cleanly to 105g.
      trackedDay.failMacros = false;
      await bloc.addIntake(
        _FakeContext(),
        'g',
        '70',
        IntakeTypeEntity.lunch,
        chicken,
        day,
      );
      expect(store.intakes, hasLength(1));
      expect(store.intakes[originalId]?.amount, 105.0);
      expect(store.kcal, closeTo(105 * 1.46, 0.01));
      expect(bloc.lastMergedIntake?.totalAmount, 105.0);
    });
  });
}
