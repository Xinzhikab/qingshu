import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/activity_credit_sheet.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/calorie_budget_sheet.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/macro_plan_sheet.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/water_goal_sheet.dart';

/// 吃有数同款「今日数据」透明公式底部详情面板：
/// 展示今日剩余、热量预算账单（怎么算的）、营养素进度与饮水进度。
Future<void> showTodaySummarySheet(
  BuildContext context, {
  required double totalKcalDaily,
  required double totalKcalLeft,
  required double totalKcalSupplied,
  required double totalKcalBurned,
  required double totalCarbsIntake,
  required double totalFatsIntake,
  required double totalProteinsIntake,
  required double totalCarbsGoal,
  required double totalFatsGoal,
  required double totalProteinsGoal,
  required int waterMlToday,
  required int waterGoalMl,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => DraggableScrollableSheet(
      initialChildSize: 0.82,
      minChildSize: 0.55,
      maxChildSize: 0.94,
      expand: false,
      builder: (context, scrollCtrl) => _TodaySummaryContent(
        scrollController: scrollCtrl,
        totalKcalDaily: totalKcalDaily,
        totalKcalLeft: totalKcalLeft,
        totalKcalSupplied: totalKcalSupplied,
        totalKcalBurned: totalKcalBurned,
        totalCarbsIntake: totalCarbsIntake,
        totalFatsIntake: totalFatsIntake,
        totalProteinsIntake: totalProteinsIntake,
        totalCarbsGoal: totalCarbsGoal,
        totalFatsGoal: totalFatsGoal,
        totalProteinsGoal: totalProteinsGoal,
        waterMlToday: waterMlToday,
        waterGoalMl: waterGoalMl,
      ),
    ),
  );
}

class _TodaySummaryContent extends StatelessWidget {
  final ScrollController scrollController;
  final double totalKcalDaily;
  final double totalKcalLeft;
  final double totalKcalSupplied;
  final double totalKcalBurned;
  final double totalCarbsIntake;
  final double totalFatsIntake;
  final double totalProteinsIntake;
  final double totalCarbsGoal;
  final double totalFatsGoal;
  final double totalProteinsGoal;
  final int waterMlToday;
  final int waterGoalMl;

  const _TodaySummaryContent({
    required this.scrollController,
    required this.totalKcalDaily,
    required this.totalKcalLeft,
    required this.totalKcalSupplied,
    required this.totalKcalBurned,
    required this.totalCarbsIntake,
    required this.totalFatsIntake,
    required this.totalProteinsIntake,
    required this.totalCarbsGoal,
    required this.totalFatsGoal,
    required this.totalProteinsGoal,
    required this.waterMlToday,
    required this.waterGoalMl,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    final isOver = totalKcalLeft < 0;
    final baseGoal = (totalKcalDaily - totalKcalBurned).clamp(0.0, 99999.0);
    final progress = totalKcalDaily <= 0
        ? 0.0
        : (totalKcalSupplied / totalKcalDaily).clamp(0.0, 1.0);
    final waterPct =
        waterGoalMl <= 0 ? 0.0 : (waterMlToday / waterGoalMl).clamp(0.0, 1.0);

    return ListView(
      controller: scrollController,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
      children: [
        // 顶部标题行
        Row(
          children: [
            Text('今日数据', style: text.titleLarge),
            const Spacer(),
            IconButton(
              onPressed: () => Navigator.of(context).pop(),
              icon: Icon(Icons.close_rounded, color: palette.textMuted),
            ),
          ],
        ),
        const SizedBox(height: 8),

        // 1. 今日剩余大卡
        AppCard(
          borderRadius: 20,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    isOver ? '今日已超标' : '今日剩余',
                    style: text.labelLarge?.copyWith(color: palette.textMuted),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () {
                      HapticFeedback.lightImpact();
                      Navigator.of(context).pop();
                      showCalorieBudgetSheet(context);
                    },
                    icon: const Icon(Icons.tune_rounded, size: 15),
                    label: const Text('自定义预算'),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 30),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    '${totalKcalLeft.abs().round()}',
                    style: text.displaySmall?.copyWith(
                      color: isOver ? scheme.error : palette.textStrong,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text('千卡', style: text.bodyMedium?.copyWith(color: palette.textMuted)),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                isOver ? '今日摄入已超过可吃额度' : '还可吃',
                style: text.labelSmall?.copyWith(color: palette.textMuted),
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 8,
                  backgroundColor: palette.surfaceMuted,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    isOver ? scheme.error : scheme.primary,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '已摄入 ${totalKcalSupplied.round()} 千卡',
                    style: text.labelSmall?.copyWith(color: palette.textMuted),
                  ),
                  Text(
                    '可吃额度 ${totalKcalDaily.round()} 千卡',
                    style: text.labelSmall?.copyWith(color: scheme.primary),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 2. 怎么算的透明公式账单
        AppCard(
          borderRadius: 20,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('怎么算的', style: text.titleMedium),
                  const Spacer(),
                  TextButton(
                    onPressed: () {
                      HapticFeedback.lightImpact();
                      Navigator.of(context).pop();
                      showCalorieBudgetSheet(context);
                    },
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: const Size(0, 32),
                    ),
                    child: Text(
                      '调整 TDEE 预算 >',
                      style: text.labelSmall?.copyWith(color: scheme.primary),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _FormulaRow(
                label: '基础目标摄入（按体征与目标）',
                value: '${baseGoal.round()}',
                palette: palette,
              ),
              _FormulaRow(
                label: '+ 运动消耗计入',
                value: '+${totalKcalBurned.round()}',
                valueColor: palette.fatColor,
                palette: palette,
              ),
              Divider(height: 18, color: palette.border.withValues(alpha: 0.5)),
              _FormulaRow(
                label: '= 今日可吃额度',
                value: '${totalKcalDaily.round()}',
                bold: true,
                palette: palette,
              ),
              _FormulaRow(
                label: '- 今日已摄入',
                value: '-${totalKcalSupplied.round()}',
                palette: palette,
              ),
              Divider(height: 18, color: palette.border.withValues(alpha: 0.5)),
              _FormulaRow(
                label: '= 今日剩余',
                value: '${totalKcalLeft.round()}',
                bold: true,
                valueColor: isOver ? scheme.error : scheme.primary,
                palette: palette,
              ),
              const SizedBox(height: 10),
              Text(
                '基础代谢（BMR）采用 Mifflin-St Jeor 公式结合你的身高、体重、年龄与性别计算，再乘以日常活动系数得到每日总消耗（TDEE）。',
                style: text.bodySmall?.copyWith(
                  color: palette.textMuted,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 10),
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () {
                  HapticFeedback.lightImpact();
                  final nav = Navigator.of(context);
                  final parentCtx = nav.context;
                  nav.pop();
                  showActivityCreditSheet(parentCtx);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: palette.surfaceMuted,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.local_fire_department_rounded,
                        size: 16,
                        color: palette.fatColor,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '运动消耗补偿设置',
                          style: text.labelLarge?.copyWith(color: palette.textStrong),
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded, size: 18, color: palette.textMuted),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 3. 营养素进度卡
        AppCard(
          borderRadius: 20,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('营养素', style: text.titleMedium),
                  const Spacer(),
                  TextButton(
                    onPressed: () {
                      HapticFeedback.lightImpact();
                      final nav = Navigator.of(context);
                      final parentCtx = nav.context;
                      nav.pop();
                      showMacroPlanSheet(parentCtx);
                    },
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: const Size(0, 32),
                    ),
                    child: Text(
                      '调整方案 >',
                      style: text.labelSmall?.copyWith(color: scheme.primary),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _MacroDetailRow(
                label: '蛋白质',
                intake: totalProteinsIntake,
                goal: totalProteinsGoal,
                color: palette.proteinColor,
                palette: palette,
              ),
              const SizedBox(height: 14),
              _MacroDetailRow(
                label: '碳水化合物',
                intake: totalCarbsIntake,
                goal: totalCarbsGoal,
                color: palette.carbsColor,
                palette: palette,
              ),
              const SizedBox(height: 14),
              _MacroDetailRow(
                label: '脂肪',
                intake: totalFatsIntake,
                goal: totalFatsGoal,
                color: palette.fatColor,
                palette: palette,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 4. 饮水进度卡
        AppCard(
          borderRadius: 20,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('饮水', style: text.titleMedium),
                  const Spacer(),
                  TextButton(
                    onPressed: () {
                      HapticFeedback.lightImpact();
                      final nav = Navigator.of(context);
                      final parentCtx = nav.context;
                      nav.pop();
                      showWaterGoalSheet(parentCtx);
                    },
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: const Size(0, 32),
                    ),
                    child: Text(
                      '调整目标 >',
                      style: text.labelSmall?.copyWith(color: const Color(0xFF39B9EB)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '已喝 $waterMlToday / $waterGoalMl ml',
                style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: waterPct,
                  minHeight: 8,
                  backgroundColor: palette.surfaceMuted,
                  valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF39B9EB)),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _FormulaRow extends StatelessWidget {
  final String label;
  final String value;
  final bool bold;
  final Color? valueColor;
  final AppPalette palette;

  const _FormulaRow({
    required this.label,
    required this.value,
    this.bold = false,
    this.valueColor,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: text.bodyMedium?.copyWith(
                color: bold ? palette.textStrong : palette.textMuted,
                fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
          Text(
            value,
            style: text.titleSmall?.copyWith(
              color: valueColor ?? (bold ? palette.textStrong : palette.textMuted),
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _MacroDetailRow extends StatelessWidget {
  final String label;
  final double intake;
  final double goal;
  final Color color;
  final AppPalette palette;

  const _MacroDetailRow({
    required this.label,
    required this.intake,
    required this.goal,
    required this.color,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final pct = goal <= 0 ? 0.0 : (intake / goal).clamp(0.0, 1.0);
    final remain = (goal - intake).clamp(0.0, 9999.0).round();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(label, style: text.labelLarge),
            const Spacer(),
            Text(
              '${intake.round()} / ${goal.round()} g',
              style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(
            value: pct,
            minHeight: 7,
            backgroundColor: palette.surfaceMuted,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerRight,
          child: Text(
            '剩余 $remain g',
            style: text.labelSmall?.copyWith(color: palette.textMuted),
          ),
        ),
      ],
    );
  }
}
