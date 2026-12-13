import 'package:opennutritracker/core/domain/entity/weight_log_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_weight_log_usecase.dart';
import 'package:opennutritracker/core/utils/extensions.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/reload_diary_and_trends.dart';
import 'package:opennutritracker/core/utils/tracked_day_lock.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/profile/presentation/bloc/profile_bloc.dart';
import 'package:opennutritracker/features/settings/presentation/bloc/settings_bloc.dart';

Future<void> saveProfileWeight(
  AddWeightLogUsecase addWeight,
  WeightLogEntity entry,
) async {
  await withTrackedDayLockOnProfile(() async {
    // The use case alone writes current weight, using the calendar date.
    await addWeight.addEntry(entry);
    if (entry.date.toParsedDay() == DateTime.now().toParsedDay()) {
      // Budgets follow the diary boundary, which can differ from midnight.
      final settings = locator<SettingsBloc>();
      await settings.updateTrackedDay(await settings.getCurrentLogicalDay());
      locator<HomeBloc>().add(const LoadItemsEvent());
      locator<ProfileBloc>().add(LoadProfileEvent());
    }
    reloadDiaryAndTrends();
  });
}