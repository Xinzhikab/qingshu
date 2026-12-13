import 'package:opennutritracker/features/meal_detail/meal_detail_screen.dart';
import 'package:opennutritracker/features/meal_detail/presentation/widgets/meal_detail_bottom_sheet.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/data/data_source/remote_search_cache_data_source.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/entity/tracked_day_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/add_tracked_day_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_kcal_goal_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_macro_goal_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_tracked_day_usecase.dart';
import 'package:opennutritracker/features/add_meal/data/repository/products_repository.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_nutriments_entity.dart';
import 'package:opennutritracker/features/meal_detail/presentation/bloc/meal_detail_bloc.dart';

import 'package:opennutritracker/features/meal_detail/util/meal_quantity_converter.dart';
import 'package:hive_ce/hive.dart';
import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/food_library/data/last_portion_store.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_portion_entity.dart';
import 'package:opennutritracker/features/recipes/presentation/widgets/log_recipe_sheet.dart';
import 'package:opennutritracker/features/recipes/presentation/widgets/ingredient_quantity_dialog.dart';
import 'package:opennutritracker/generated/l10n.dart';

class _Context extends Fake implements BuildContext {}

class _Deps extends Fake
    implements
        AddIntakeUsecase,
        AddTrackedDayUsecase,
        GetTrackedDayUsecase,
        GetKcalGoalUsecase,
        GetMacroGoalUsecase,
        ProductsRepository,
        RemoteSearchCacheDataSource {
  late IntakeEntity saved;
  @override
  Future<void> addIntake(IntakeEntity intakeEntity) async {
    saved = intakeEntity;
  }

  @override
  Future<bool> hasTrackedDay(DateTime day) async => true;
  @override
  Future<TrackedDayEntity?> getTrackedDay(DateTime day) async => null;
  @override
  Future<void> addDayCaloriesTracked(DateTime day, double calories) async {}
  @override
  Future<void> addDayMacrosTracked(
    DateTime day, {
    double? carbsTracked,
    double? fatTracked,
    double? proteinTracked,
  }) async {}
}

class _FailingBloc extends Fake implements MealDetailBloc {
  final attempts = <double>[];
  @override
  Future<void> addIntake(
    BuildContext context,
    String unit,
    String amountText,
    IntakeTypeEntity type,
    MealEntity meal,
    DateTime day,
  ) async {
    attempts.add(double.parse(amountText));
    throw StateError('write failed');
  }
}

MealEntity food(
  String name,
  double? grams, {
  List<MealPortionEntity> portions = const [],
}) => MealEntity(
  code: null,
  name: name,
  url: null,
  mealQuantity: null,
  mealUnit: grams == null ? 'ml' : 'g',
  servingQuantity: grams,
  servingUnit: 'g',
  servingSize: null,
  portions: portions,
  source: MealSourceEntity.off,
  nutriments: MealNutrimentsEntity(
    energyKcal100: 120,
    carbohydrates100: null,
    fat100: null,
    proteins100: null,
    sugars100: null,
    saturatedFat100: null,
    fiber100: null,
  ),
);

Future<void> open(
  WidgetTester tester,
  void Function(BuildContext) action,
) async {
  await tester.binding.setSurfaceSize(const Size(480, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: const [S.delegate],
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => action(context),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  setUpAll(() async {
    temp = Directory.systemTemp.createTempSync('meal_portion_');
    Hive.init(temp.path);
    await Hive.openBox<String>('LastPortionBox');
  });
  tearDownAll(() async {
    await Hive.close();
    temp.deleteSync(recursive: true);
  });
  for (final (name, scale, unit, raw, base) in [
    ('egg', 50.0, 'serving', 2.0, 100.0),
    ('bread', 30.0, 'serving', 1.5, 45.0),
    ('milk', null, 'ml', 250.0, 250.0),
  ]) {
    test('stores raw quantity for $name', () async {
      final d = _Deps();
      final bloc = MealDetailBloc(d, d, d, d, d, d, d);
      addTearDown(bloc.close);
      final meal = food(name, scale);
      bloc.add(
        UpdateKcalEvent(
          meal: meal,
          selectedUnit: unit,
          totalQuantity: raw.toString(),
        ),
      );
      final state = await bloc.stream.first;
      expect(double.parse(state.totalQuantityConverted), base);
      await bloc.addIntake(
        _Context(),
        unit,
        state.totalQuantityConverted,
        IntakeTypeEntity.breakfast,
        meal,
        DateTime(2020),
      );
      expect(d.saved.amount, base);
      await Future<void>.delayed(Duration.zero);
      final rec = await LastPortionStore.load(
        LastPortionStore.keyForMeal(meal),
      );
      expect(rec!.amount, raw);
      expect(rec.unit, unit);
      expect(rec.isBaseAmount, isFalse);
      expect(restoredQuantity(rec, meal), raw);
    });
  }
  test('legacy base amount waits for serving details and restores once', () {
    final legacy = LastPortionRecord.fromMap({
      'amount': 100,
      'unit': 'serving',
    });
    expect(restoredQuantity(legacy, food('egg', null)), isNull);
    expect(restoredQuantity(legacy, food('egg', 50)), 2);
    final current = LastPortionRecord.fromMap(
      const LastPortionRecord(
        amount: 2,
        unit: 'serving',
        updatedAtMs: 1,
      ).toMap(),
    );
    expect(restoredQuantity(current, food('egg', 50)), 2);
  });
  test('indexed rice bowl keeps energy and weight', () {
    final rice = food(
      'rice',
      50,
      portions: const [
        MealPortionEntity(label: 'piece', gramWeight: 50, localized: true),
        MealPortionEntity(label: 'bowl', gramWeight: 150, localized: true),
      ],
    );
    final bowls = quantityInUnit(100, 'serving#1', rice);
    final record = LastPortionRecord(
      amount: bowls,
      unit: 'serving#1',
      updatedAtMs: 1,
    );
    expect(restoredQuantity(record, rice), bowls);
    expect(restoredQuantity(record, food('rice', 50)), isNull);
    expect(bowls, closeTo(0.67, 0.005));
    expect(
      kcalForQuantity(bowls, 'serving#1', rice),
      kcalForQuantity(100, 'g', rice),
    );
  });
  testWidgets(
    'meal detail bottom sheet converts 100 g to 0.67 bowl and 1 serving to 50 g',
    (tester) async {
      final rice = food(
        'rice',
        50,
        portions: const [
          MealPortionEntity(label: 'piece', gramWeight: 50, localized: true),
          MealPortionEntity(label: 'bowl', gramWeight: 150, localized: true),
        ],
      );
      final d = _Deps();
      final bloc = MealDetailBloc(d, d, d, d, d, d, d);
      addTearDown(bloc.close);
      final controller = TextEditingController(text: '100');
      addTearDown(controller.dispose);
      var selectedUnit = 'g';
      await tester.binding.setSurfaceSize(const Size(480, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [S.delegate],
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: SingleChildScrollView(
                child: MealDetailBottomSheet(
                  product: rice,
                  day: DateTime(2020),
                  intakeTypeEntity: IntakeTypeEntity.lunch,
                  quantityTextController: controller,
                  mealDetailBloc: bloc,
                  selectedUnit: selectedUnit,
                  onQuantityOrUnitChanged: (qty, unit) {
                    if (unit != null) setState(() => selectedUnit = unit);
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 100 g -> bowl (150 g) should become 0.67 bowl, not 100 bowl.
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('bowl (150 g)').last);
      await tester.pumpAndSettle();
      expect(selectedUnit, 'serving#1');
      expect(controller.text, '0.67');

      // 1 piece (50 g) -> g should become 50 g, not 1 g.
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('piece (50 g)').last);
      await tester.pumpAndSettle();
      controller.text = '1';
      await tester.pump();
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('g').last);
      await tester.pumpAndSettle();
      expect(selectedUnit, 'g');
      expect(controller.text, '50');
    },
  );
  testWidgets(
    'ingredient unit round trip preserves 100 g across a 150 g bowl',
    (tester) async {
      IngredientQuantitySelection? result;
      await open(tester, (context) async {
        result = await showIngredientQuantityDialog(
          context,
          meal: food('rice', 150),
          initialAmount: 100,
          initialUnit: 'g',
        );
      });
      final segment = find.byType(SegmentedButton<String>);
      await tester.tap(find.descendant(of: segment, matching: find.text('份')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '0.67',
      );
      await tester.tap(find.descendant(of: segment, matching: find.text('g')));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(result!.amount, 100);
      expect(result!.unit, 'g');
    },
  );
  testWidgets('ingredient rejects empty and zero', (tester) async {
    await open(
      tester,
      (context) => showIngredientQuantityDialog(context, meal: food('egg', 50)),
    );
    for (final value in ['', '0', '.']) {
      await tester.enterText(find.byType(TextField), value);
      await tester.pump();
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
    }
  });
  testWidgets('one quarter, invalid input and retry after failed write', (
    tester,
  ) async {
    final bloc = _FailingBloc();
    locator.registerSingleton<MealDetailBloc>(bloc);
    addTearDown(() => locator.unregister<MealDetailBloc>());
    final recipe = RecipeEntity(
      id: 'id',
      name: 'rice',
      description: null,
      ingredients: const [],
      totalWeightG: 810,
      aggregatedNutrimentsPer100: food('rice', 150).nutriments,
      createdAt: DateTime(2020),
      updatedAt: DateTime(2020),
      servingsCount: 4,
    );
    await open(
      tester,
      (context) => showLogRecipeSheet(context, recipe: recipe),
    );
    final button = find.byType(FilledButton);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(bloc.attempts, [202.5]);
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '1',
    );
    for (final value in ['', '0', 'NaN', 'Infinity', 'bad']) {
      await tester.enterText(find.byType(TextField), value);
      await tester.pump();
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
    }
    await tester.enterText(find.byType(TextField), '1.5');
    await tester.pump();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(bloc.attempts, [202.5, 303.75]);
  });
}
