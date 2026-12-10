import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:opennutritracker/core/domain/entity/app_theme_entity.dart';
import 'package:opennutritracker/core/domain/entity/config_entity.dart';
import 'package:opennutritracker/core/domain/entity/tracked_day_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_tracked_day_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/home_appbar.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/app_theme.dart';
import 'package:opennutritracker/core/utils/calc/day_boundary_calc.dart';
import 'package:opennutritracker/core/utils/wallpaper_provider.dart';
import 'package:opennutritracker/features/activity_detail/presentation/bloc/activity_detail_bloc.dart';
import 'package:opennutritracker/features/diary/diary_page.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/widgets/diary_table_calendar.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/meal_detail/presentation/bloc/meal_detail_bloc.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:provider/provider.dart';

class _FakeConfigUsecase extends Fake implements GetConfigUsecase {
  int dayStartOffsetHours = 0;

  @override
  Future<ConfigEntity> getConfig() async => ConfigEntity(
        true,
        true,
        false,
        AppThemeEntity.system,
        dayStartOffsetHours: dayStartOffsetHours,
      );
}

class _FakeTrackedDayUsecase extends Fake implements GetTrackedDayUsecase {
  @override
  Future<List<TrackedDayEntity>> getTrackedDaysByRange(
    DateTime start,
    DateTime end,
  ) async =>
      [
        TrackedDayEntity(
          day: DateTime(2026, 8, 24),
          calorieGoal: 2000,
          caloriesTracked: 1600,
          carbsTracked: 180,
          fatTracked: 50,
          proteinTracked: 90,
        ),
      ];
}

class _FakeIntakeUsecase extends Fake implements GetIntakeUsecase {
  @override
  Future<Set<String>> getDayKeysWithIntakes(int offsetTotalMinutes) async =>
      {'2026-08-24'};
}

class _FakeHomeBloc extends Fake implements HomeBloc {
  @override
  Stream<HomeState> get stream => const Stream.empty();
}

class _FakeCalendarDayBloc extends Fake implements CalendarDayBloc {
  final List<DateTime> loadedDays = [];
  CalendarDayState _state = CalendarDayInitial();

  @override
  CalendarDayState get state => _state;

  @override
  Stream<CalendarDayState> get stream => const Stream.empty();

  @override
  void add(CalendarDayEvent event) {
    if (event is LoadCalendarDayEvent) {
      loadedDays.add(event.day);
      _state = CalendarDayLoading();
    }
  }
}

class _FakeMealDetailBloc extends Fake implements MealDetailBloc {}

class _FakeActivityDetailBloc extends Fake implements ActivityDetailBloc {}

class _TestWallpaperProvider extends WallpaperProvider {
  final WallpaperConfig _testConfig;

  _TestWallpaperProvider(this._testConfig);

  @override
  WallpaperConfig get config => _testConfig;

  @override
  bool get hasWallpaper => _testConfig.hasWallpaper;
}

void main() {
  final locator = GetIt.instance;

  setUp(() {
    DayBoundaryCalc.clock = () => DateTime(2026, 8, 24, 12, 0);
  });

  tearDown(() async {
    DayBoundaryCalc.clock = DateTime.now;
    await locator.reset();
  });

  test('DiaryBloc refreshes silently once already loaded', () async {
    final config = _FakeConfigUsecase();
    final diaryBloc = DiaryBloc(
      _FakeTrackedDayUsecase(),
      config,
      _FakeIntakeUsecase(),
    );
    addTearDown(diaryBloc.close);

    final emitted = <DiaryState>[];
    final sub = diaryBloc.stream.listen(emitted.add);
    addTearDown(sub.cancel);

    diaryBloc.add(const LoadDiaryYearEvent());
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(emitted.length, 2);
    expect(emitted[0], isA<DiaryLoadingState>());
    expect(emitted[1], isA<DiaryLoadedState>());

    emitted.clear();
    DayBoundaryCalc.clock = () => DateTime(2026, 8, 25, 12, 0);
    diaryBloc.add(const LoadDiaryYearEvent());
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(emitted.length, 1);
    expect(emitted.single, isA<DiaryLoadedState>());
    expect((emitted.single as DiaryLoadedState).currentDay, DateTime(2026, 8, 25));
  });

  testWidgets('HomeAppbar prewarms DiaryBloc and CalendarDayBloc on init', (
    tester,
  ) async {
    final diaryBloc = DiaryBloc(
      _FakeTrackedDayUsecase(),
      _FakeConfigUsecase(),
      _FakeIntakeUsecase(),
    );
    final calendarDayBloc = _FakeCalendarDayBloc();
    addTearDown(diaryBloc.close);

    locator
      ..registerSingleton<GetTrackedDayUsecase>(_FakeTrackedDayUsecase())
      ..registerSingleton<HomeBloc>(_FakeHomeBloc())
      ..registerSingleton<DiaryBloc>(diaryBloc)
      ..registerSingleton<CalendarDayBloc>(calendarDayBloc);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(appBar: HomeAppbar(), body: SizedBox.shrink()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));

    expect(diaryBloc.state, isA<DiaryLoadedState>());
    expect(calendarDayBloc.loadedDays, [DateTime(2026, 8, 24)]);
  });

  testWidgets('DiaryPage shows calendar immediately on first frame when prewarmed', (
    tester,
  ) async {
    final diaryBloc = DiaryBloc(
      _FakeTrackedDayUsecase(),
      _FakeConfigUsecase(),
      _FakeIntakeUsecase(),
    );
    final calendarDayBloc = _FakeCalendarDayBloc();
    addTearDown(diaryBloc.close);

    diaryBloc.add(const LoadDiaryYearEvent());
    await tester.pump(const Duration(milliseconds: 50));
    expect(diaryBloc.state, isA<DiaryLoadedState>());

    locator
      ..registerSingleton<DiaryBloc>(diaryBloc)
      ..registerSingleton<CalendarDayBloc>(calendarDayBloc)
      ..registerSingleton<MealDetailBloc>(_FakeMealDetailBloc())
      ..registerSingleton<ActivityDetailBloc>(_FakeActivityDetailBloc());

    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: [
          S.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: S.supportedLocales,
        home: Scaffold(body: DiaryPage()),
      ),
    );

    expect(find.byType(DiaryTableCalendar), findsOneWidget);
    expect(find.byType(AppCard), findsOneWidget);
  });

  testWidgets('DiaryTableCalendar has no BoxShadow and uses AppCard under wallpaper', (
    tester,
  ) async {
    final wp = _TestWallpaperProvider(
      const WallpaperConfig(presetId: 'aurora_teal'),
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<WallpaperProvider?>.value(
        value: wp,
        child: MaterialApp(
          theme: buildAppTheme(AppPalette.light, hasWallpaper: true),
          localizationsDelegates: const [
            S.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: S.supportedLocales,
          home: Scaffold(
            body: DiaryTableCalendar(
              onDateSelected: (_, _) {},
              calendarDurationDays: const Duration(days: 365),
              focusedDate: DateTime(2026, 8, 24),
              currentDate: DateTime(2026, 8, 24),
              selectedDate: DateTime(2026, 8, 24),
              trackedDaysMap: {
                '2026-08-24': TrackedDayEntity(
                  day: DateTime(2026, 8, 24),
                  calorieGoal: 2000,
                  caloriesTracked: 1500,
                ),
              },
              daysWithEntries: const {'2026-08-24'},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(AppCard), findsOneWidget);
    expect(find.byType(AnimatedContainer), findsNothing);
    final shadowedContainers = tester
        .widgetList<Container>(find.byType(Container))
        .where((c) {
          final dec = c.decoration;
          return dec is BoxDecoration &&
              dec.boxShadow != null &&
              dec.boxShadow!.isNotEmpty;
        });
    expect(shadowedContainers, isEmpty);
  });
}
