part of 'diary_bloc.dart';

abstract class DiaryState extends Equatable {
  const DiaryState();
}

class DiaryInitial extends DiaryState {
  @override
  List<Object> get props => [];
}

class DiaryLoadingState extends DiaryState {
  @override
  List<Object?> get props => [];
}

class DiaryLoadedState extends DiaryState {
  final Map<String, TrackedDayEntity> trackedDayMap;
  final bool usesImperialUnits;
  final bool showMealMacros;
  final bool showActivityTracking;

  /// The keys of the days with at least one entry logged, which are the
  /// days the calendar marks.
  final Set<String> daysWithEntries;

  /// Logical "today" for this load so day-boundary or midnight shifts always
  /// emit a new state even when [trackedDayMap] and [daysWithEntries] match.
  final DateTime? currentDay;
  final int dayStartOffsetTotalMinutes;

  const DiaryLoadedState(
    this.trackedDayMap,
    this.usesImperialUnits, {
    this.showMealMacros = true,
    this.showActivityTracking = true,
    this.daysWithEntries = const {},
    this.currentDay,
    this.dayStartOffsetTotalMinutes = 0,
  });

  @override
  List<Object?> get props => [
        trackedDayMap,
        usesImperialUnits,
        showMealMacros,
        showActivityTracking,
        daysWithEntries,
        currentDay,
        dayStartOffsetTotalMinutes,
      ];
}
