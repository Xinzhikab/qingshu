import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/data/repository/user_repository.dart';
import 'package:opennutritracker/core/data/repository/weight_log_repository.dart';
import 'package:opennutritracker/core/domain/entity/user_entity.dart';
import 'package:opennutritracker/core/domain/entity/weight_log_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_weight_log_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/delete_all_user_data_usecase.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/profile/presentation/bloc/profile_bloc.dart';
import 'package:opennutritracker/features/profile/presentation/utils/save_profile_weight.dart';
import 'package:opennutritracker/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/reset_profile_dialog.dart';

import '../fixture/user_entity_fixtures.dart';
import '../helpers/fake_reload_blocs.dart';

class _Users extends Fake implements UserRepository {
  final user = UserEntityFixtures.youngSedentaryMaleWantingToMaintainWeight;
  int writes = 0;

  @override
  Future<UserEntity> getUserData() async => user;

  @override
  Future<void> updateUserData(UserEntity userEntity) async {
    writes++;
    user.weightKG = userEntity.weightKG;
  }
}

class _Weights extends Fake implements WeightLogRepository {
  final entries = <WeightLogEntity>[];

  @override
  Future<void> addEntry(WeightLogEntity entry) async => entries.add(entry);
}

class _Home extends Fake implements HomeBloc {
  final events = <HomeEvent>[];

  @override
  void add(HomeEvent event) => events.add(event);
}

class _Profile extends Fake implements ProfileBloc {
  final events = <ProfileEvent>[];

  @override
  void add(ProfileEvent event) => events.add(event);
}

class _Settings extends Fake implements SettingsBloc {
  final logicalDay = DateTime(2026, 12, 12);
  final updates = <DateTime>[];

  @override
  Future<DateTime> getCurrentLogicalDay() async => logicalDay;

  @override
  Future<void> updateTrackedDay(DateTime day) async => updates.add(day);
}

class _Reset extends Fake implements DeleteAllUserDataUsecase {
  int calls = 0;

  @override
  Future<void> deleteAll() async {
    calls++;
  }
}

void main() {
  tearDown(() async => locator.reset());

  for (final today in [false, true]) {
    test(today ? '今日体重刷新档案、预算及所有关联页' : '历史 80kg 不覆盖当前 70kg 或预算', () async {
      final users = _Users();
      final original = users.user.weightKG;
      addTearDown(() => users.user.weightKG = original);
      users.user.weightKG = 70;
      final weights = _Weights();
      final reload = ReloadRecorder()..register();
      final home = _Home();
      final profile = _Profile();
      final settings = _Settings();
      locator.registerSingleton<HomeBloc>(home);
      locator.registerSingleton<ProfileBloc>(profile);
      locator.registerSingleton<SettingsBloc>(settings);
      final now = DateTime.now();
      final entry = WeightLogEntity(
        date: today ? now : DateTime(now.year, now.month, now.day - 1),
        weightKg: 80,
      );

      await saveProfileWeight(AddWeightLogUsecase(weights, users), entry);

      expect(weights.entries, [entry]);
      expect(users.user.weightKG, today ? 80 : 70);
      expect(users.writes, today ? 1 : 0);
      expect(settings.updates, [if (today) settings.logicalDay]);
      expect(home.events, [if (today) isA<LoadItemsEvent>()]);
      expect(profile.events, [if (today) isA<LoadProfileEvent>()]);
      expect(reload.diaryReloaded, isTrue);
      expect(reload.calendarDayReloaded, isTrue);
      expect(reload.trendsReloaded, isTrue);
    });
  }

  testWidgets('取消不删除，确认重置后仅保留引导页', (tester) async {
    final reset = _Reset();
    locator.registerSingleton<DeleteAllUserDataUsecase>(reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showResetProfileDialog(context),
              child: const Text('打开'),
            ),
          ),
        ),
        routes: {
          NavigationOptions.onboardingRoute: (_) => const Text('引导页'),
        },
      ),
    );
    for (final action in ['取消', '确认重置']) {
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(find.textContaining('共享食谱'), findsOneWidget);
      expect(reset.calls, 0);
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }
    expect(reset.calls, 1);
    expect(find.text('引导页'), findsOneWidget);
    expect(Navigator.canPop(tester.element(find.text('引导页'))), isFalse);
  });
}
