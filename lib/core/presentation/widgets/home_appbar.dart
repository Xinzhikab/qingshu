import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/features/diary/diary_page.dart';

/// 对标「吃有数」顶栏：左侧日期下拉（点开历史日记），右侧暖金连续打卡胶囊。
class HomeAppbar extends StatelessWidget implements PreferredSizeWidget {
  const HomeAppbar({super.key});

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
          body: const DiaryPage(),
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
                color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.7),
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
                  Icon(Icons.local_fire_department_rounded, size: 15, color: amberText),
                  const SizedBox(width: 4),
                  Text(
                    '打卡日历',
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

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);
}
