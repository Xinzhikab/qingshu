part of 'home_bloc.dart';

abstract class HomeEvent extends Equatable {
  const HomeEvent();

  @override
  List<Object?> get props => [];
}

class LoadItemsEvent extends HomeEvent {
  const LoadItemsEvent();
}

class SelectHomeDayEvent extends HomeEvent {
  final DateTime day;

  const SelectHomeDayEvent(this.day);

  @override
  List<Object?> get props => [day];
}
