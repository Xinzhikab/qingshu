import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/domain/usecase/get_tracked_day_usecase.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/diary/diary_page.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';

/// 对标「吃有数」顶栏：左侧日期下拉（点开历史日记），右侧暖金已打卡天数胶囊（点击进打卡日历）。
class HomeAppbar extends StatefulWidget implements PreferredSizeWidget {
  const HomeAppbar({super.key});

  @override
  State<HomeAppbar> createState() => _HomeAppbarState();

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);
}

class _HomeAppbarState extends State<HomeAppbar> {
  int? _checkedInDays;
  StreamSubscription<HomeState>? _homeSub;
  StreamSubscription<DiaryState>? _diarySub;

  @override
  void initState() {
    super.initState();
    _loadCheckedInDays();
    _prewarmDiary();
    _homeSub = locator<HomeBloc>().stream.listen((state) {
      if (state is HomeLoadedState) {
        _loadCheckedInDays();
      }
    });
  }

  void _prewarmDiary() {
    if (!locator.isRegistered<DiaryBloc>()) return;
    final diaryBloc = locator<DiaryBloc>();
    if (diaryBloc.state is DiaryInitial) {
      diaryBloc.add(const LoadDiaryYearEvent());
    } else if (diaryBloc.state is DiaryLoadedState) {
      _prewarmCalendarDay(diaryBloc.currentDay);
      return;
    }
    _diarySub = diaryBloc.stream.listen((state) {
      if (state is DiaryLoadedState) {
        _prewarmCalendarDay(diaryBloc.currentDay);
        _diarySub?.cancel();
        _diarySub = null;
      }
    });
  }

  void _prewarmCalendarDay(DateTime day) {
    if (!locator.isRegistered<CalendarDayBloc>()) return;
    final calendarDayBloc = locator<CalendarDayBloc>();
    if (calendarDayBloc.state is CalendarDayInitial) {
      calendarDayBloc.add(LoadCalendarDayEvent(day));
    }
  }

  @override
  void dispose() {
    _homeSub?.cancel();
    _diarySub?.cancel();
    super.dispose();
  }

  Future<void> _loadCheckedInDays() async {
    try {
      final now = DateTime.now();
      final endOfToday = DateTime(now.year, now.month, now.day, 23, 59, 59);
      final days = await locator<GetTrackedDayUsecase>().getTrackedDaysByRange(
        DateTime(2020, 1, 1),
        endOfToday,
      );
      final uniqueDays = <DateTime>{
        for (final d in days)
          if (d.hasConsumed) DateTime(d.day.year, d.day.month, d.day.day),
      };
      if (!mounted) return;
      if (_checkedInDays != uniqueDays.length) {
        setState(() => _checkedInDays = uniqueDays.length);
      }
    } catch (_) {
      // 静默忽略，保持已有展示
    }
  }

  String _todayLabel() {
    final now = DateTime.now();
    return '${now.month}月${now.day}日';
  }

  void _openHistoryDiary(BuildContext context) {
    HapticFeedback.lightImpact();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('历史日记')),
          body: const RepaintBoundary(child: DiaryPage()),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final amberText = isDark ? const Color(0xFFF3B353) : const Color(0xFFB86B10);
    final amberBg = isDark
        ? const Color(0xFF332818)
        : const Color(0xFFFFF3DF);
    final badgeLabel = _checkedInDays == null
        ? '打卡日历'
        : '已打卡 $_checkedInDays 天';

    return AppBar(
      title: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => _openHistoryDiary(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _todayLabel(),
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 22,
                color: Theme.of(context)
                    .colorScheme
                    .onSurface
                    .withValues(alpha: 0.7),
              ),
            ],
          ),
        ),
      ),
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 16),
          child: InkWell(
            borderRadius: BorderRadius.circular(99),
            onTap: () => _openHistoryDiary(context),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: amberBg,
                borderRadius: BorderRadius.circular(99),
                border: Border.all(
                  color: amberText.withValues(alpha: 0.22),
                  width: 0.8,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.local_fire_department_rounded,
                      size: 15, color: amberText),
                  const SizedBox(width: 4),
                  Text(
                    badgeLabel,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: amberText,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
