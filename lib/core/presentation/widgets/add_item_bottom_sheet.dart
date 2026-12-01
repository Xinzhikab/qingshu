import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/entity/weight_log_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_weight_log_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_usecase.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/core/utils/reload_diary_and_trends.dart';
import 'package:opennutritracker/features/add_meal/presentation/screens/bulk_add_screen.dart';
import 'package:opennutritracker/features/food_library/presentation/food_library_page.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/home/presentation/widgets/quick_activity_sheet.dart';
import 'package:opennutritracker/features/home/presentation/widgets/quick_water_sheet.dart';
import 'package:opennutritracker/features/profile/presentation/bloc/profile_bloc.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/set_weight_dialog.dart';

/// 吃有数同款底栏居中 `+` 浮层面板（MD3 × iOS 风格）：
/// 去掉旧版冲突的早/午/晚餐竖排列表，统一收口为：
/// - 顶部翡翠绿大卡：扫描食物（AI 视觉识别）
/// - 中间三格圆图标：一句话记 / 食物库 / 记录喝水
/// - 下方双格快捷卡：记录运动 / 记录体重
/// - 底部悬浮圆 `×` 关闭按钮
class AddItemBottomSheet extends StatelessWidget {
  final DateTime day;
  final bool showActivityTracking;
  final bool usesImperialUnits;
  final IntakeTypeEntity? suggestedType;

  const AddItemBottomSheet({
    super.key,
    required this.day,
    this.showActivityTracking = true,
    this.usesImperialUnits = false,
    this.suggestedType,
  });

  Future<void> _openWeightDialog(BuildContext parentContext) async {
    final user = await locator<GetUserUsecase>().getUserData();
    final config = await locator<GetConfigUsecase>().getConfig();
    if (!parentContext.mounted) return;
    final entered = await showDialog<({double weight, DateTime date})>(
      context: parentContext,
      builder: (_) => SetWeightDialog(
        initialKg: user.weightKG,
        unit: config.bodyWeightUnit,
        allowDateSelection: true,
      ),
    );
    if (entered == null) return;
    final weightKg = entered.weight;
    await locator<AddWeightLogUsecase>().addEntry(
      WeightLogEntity(date: entered.date, weightKg: weightKg),
    );
    user.weightKG = weightKg;
    await locator<ProfileBloc>().updateUser(user);
    locator<HomeBloc>().add(const LoadItemsEvent());
    reloadDiaryAndTrends();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final targetMealType = suggestedType ?? IntakeTypeEntity.lunch;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 主浮层玻璃卡片
            Container(
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF1A1F1E).withValues(alpha: 0.96)
                    : Colors.white.withValues(alpha: 0.97),
                borderRadius: BorderRadius.circular(28),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.10)
                      : palette.border,
                  width: 0.9,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.14),
                    blurRadius: 28,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 1. 顶部翡翠绿大卡：扫描食物（AI 视觉识别）
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: () {
                        HapticFeedback.lightImpact();
                        Navigator.of(context).pop();
                        Navigator.of(context).pushNamed(
                          NavigationOptions.bulkAddRoute,
                          arguments: BulkAddScreenArguments(
                            targetMealType,
                            day,
                            usesImperialUnits,
                            startWithPhoto: true,
                          ),
                        );
                      },
                      child: Ink(
                        padding: const EdgeInsets.fromLTRB(18, 20, 18, 20),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: isDark
                                ? const [Color(0xFF1F6A51), Color(0xFF174F41)]
                                : [scheme.primary, const Color(0xFF1B645A)],
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 48,
                              height: 48,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: const Icon(
                                Icons.center_focus_strong_rounded,
                                color: Colors.white,
                                size: 26,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '扫描食物',
                                    style: text.titleLarge?.copyWith(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    'AI 视觉识别，智能估算热量',
                                    style: text.bodySmall?.copyWith(
                                      color: Colors.white.withValues(alpha: 0.86),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              width: 38,
                              height: 38,
                              decoration: const BoxDecoration(
                                color: Colors.white,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.chevron_right_rounded,
                                color: Color(0xFF174F41),
                                size: 24,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // 2. 中间三格圆形图标快捷卡：一句话记 / 食物库 / 记录喝水
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: _QuickCircleTile(
                            label: '一句话记',
                            icon: Icons.auto_awesome_rounded,
                            color: const Color(0xFFD66A86),
                            palette: palette,
                            isDark: isDark,
                            onTap: () {
                              HapticFeedback.lightImpact();
                              Navigator.of(context).pop();
                              Navigator.of(context).pushNamed(
                                NavigationOptions.bulkAddRoute,
                                arguments: BulkAddScreenArguments(
                                  targetMealType,
                                  day,
                                  usesImperialUnits,
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _QuickCircleTile(
                            label: '食物库',
                            icon: Icons.eco_rounded,
                            color: const Color(0xFF66B34E),
                            palette: palette,
                            isDark: isDark,
                            onTap: () {
                              HapticFeedback.lightImpact();
                              Navigator.of(context).pop();
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => FoodLibraryPage(
                                    targetDay: day,
                                    initialMealType: targetMealType,
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _QuickCircleTile(
                            label: '记录喝水',
                            icon: Icons.water_drop_rounded,
                            color: const Color(0xFF36BFE8),
                            palette: palette,
                            isDark: isDark,
                            onTap: () {
                              HapticFeedback.lightImpact();
                              final nav = Navigator.of(context);
                              final parentCtx = nav.context;
                              nav.pop();
                              showQuickWaterSheet(parentCtx);
                            },
                          ),
                        ),
                      ],
                    ),
                  ),

                  // 3. 下方双格功能卡：记录运动 / 记录体重
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                    child: Row(
                      children: [
                        if (showActivityTracking) ...[
                          Expanded(
                            child: _ActionSubCard(
                              title: '记录运动',
                              icon: Icons.directions_run_rounded,
                              accent: const Color(0xFF4D8DF6),
                              palette: palette,
                              isDark: isDark,
                              onTap: () {
                                HapticFeedback.lightImpact();
                                final nav = Navigator.of(context);
                                final parentCtx = nav.context;
                                nav.pop();
                                showQuickActivitySheet(parentCtx, day: day);
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: _ActionSubCard(
                            title: '记录体重',
                            icon: Icons.monitor_weight_outlined,
                            accent: const Color(0xFF45B889),
                            palette: palette,
                            isDark: isDark,
                            onTap: () {
                              HapticFeedback.lightImpact();
                              final nav = Navigator.of(context);
                              final parentCtx = nav.context;
                              nav.pop();
                              _openWeightDialog(parentCtx);
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // 4. 底部悬浮圆 × 关闭按钮（与底栏 + 对齐）
            Material(
              color: isDark
                  ? const Color(0xFF282E2D)
                  : Colors.white.withValues(alpha: 0.95),
              shape: const CircleBorder(),
              elevation: 4,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () {
                  HapticFeedback.selectionClick();
                  Navigator.of(context).pop();
                },
                child: SizedBox(
                  width: 52,
                  height: 52,
                  child: Icon(
                    Icons.close_rounded,
                    size: 24,
                    color: palette.textStrong,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickCircleTile extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;
  final AppPalette palette;
  final bool isDark;
  final VoidCallback onTap;

  const _QuickCircleTile({
    required this.label,
    required this.icon,
    required this.color,
    required this.palette,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Material(
      color: isDark ? const Color(0xFF242A29) : palette.surfaceMuted,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: Colors.white, size: 22),
              ),
              const SizedBox(height: 10),
              Text(
                label,
                style: text.labelLarge?.copyWith(
                  color: palette.textStrong,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActionSubCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final Color accent;
  final AppPalette palette;
  final bool isDark;
  final VoidCallback onTap;

  const _ActionSubCard({
    required this.title,
    required this.icon,
    required this.accent,
    required this.palette,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Material(
      color: isDark ? const Color(0xFF232B30) : palette.surfaceMuted,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: text.titleSmall?.copyWith(
                        color: palette.textStrong,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Container(
                          width: 20,
                          height: 20,
                          decoration: BoxDecoration(
                            color: accent,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.chevron_right_rounded,
                            size: 15,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          '去记录',
                          style: text.labelSmall?.copyWith(
                            color: palette.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: accent, size: 22),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
