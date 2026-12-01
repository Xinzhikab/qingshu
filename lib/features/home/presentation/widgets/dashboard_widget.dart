import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/calc/unit_calc.dart';
import 'package:opennutritracker/core/utils/energy_unit_provider.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/features/home/presentation/widgets/today_summary_sheet.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:provider/provider.dart';

/// 吃有数风格核心合卡：左 2/3 热量+营养素，右 1/3 圆柱玻璃水杯，底部融合轻断食入口。
class DashboardWidget extends StatefulWidget {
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
  final VoidCallback? onWaterTap;
  final VoidCallback? onWaterLongPress;

  const DashboardWidget({
    super.key,
    required this.totalKcalSupplied,
    required this.totalKcalBurned,
    required this.totalKcalDaily,
    required this.totalKcalLeft,
    required this.totalCarbsIntake,
    required this.totalFatsIntake,
    required this.totalProteinsIntake,
    required this.totalCarbsGoal,
    required this.totalFatsGoal,
    required this.totalProteinsGoal,
    this.waterMlToday = 0,
    this.waterGoalMl = 2000,
    this.onWaterTap,
    this.onWaterLongPress,
  });

  @override
  State<DashboardWidget> createState() => _DashboardWidgetState();
}

class _DashboardWidgetState extends State<DashboardWidget> {
  void _openKcalGoalInfoScreen() {
    HapticFeedback.lightImpact();
    showTodaySummarySheet(
      context,
      totalKcalDaily: widget.totalKcalDaily,
      totalKcalLeft: widget.totalKcalLeft,
      totalKcalSupplied: widget.totalKcalSupplied,
      totalKcalBurned: widget.totalKcalBurned,
      totalCarbsIntake: widget.totalCarbsIntake,
      totalFatsIntake: widget.totalFatsIntake,
      totalProteinsIntake: widget.totalProteinsIntake,
      totalCarbsGoal: widget.totalCarbsGoal,
      totalFatsGoal: widget.totalFatsGoal,
      totalProteinsGoal: widget.totalProteinsGoal,
      waterMlToday: widget.waterMlToday,
      waterGoalMl: widget.waterGoalMl,
    );
  }

  @override
  Widget build(BuildContext context) {
    final usesKilojoules = context.watch<EnergyUnitProvider>().usesKilojoules;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final unitLabel = usesKilojoules
        ? S.of(context).kjLabel
        : (isZh ? '千卡' : S.of(context).kcalLabel);
    final isOver = widget.totalKcalLeft < 0;
    final kcalValue = isOver
        ? widget.totalKcalLeft.abs()
        : widget.totalKcalLeft.clamp(0.0, widget.totalKcalDaily > 0 ? widget.totalKcalDaily : 99999.0);
    final progress = widget.totalKcalDaily <= 0
        ? 0.0
        : ((widget.totalKcalDaily - widget.totalKcalLeft) / widget.totalKcalDaily).clamp(0.0, 1.0);

    final displayValue = usesKilojoules ? UnitCalc.kcalToKj(kcalValue) : kcalValue;
    final displaySupplied = usesKilojoules ? UnitCalc.kcalToKj(widget.totalKcalSupplied) : widget.totalKcalSupplied;
    final displayDaily = usesKilojoules ? UnitCalc.kcalToKj(widget.totalKcalDaily) : widget.totalKcalDaily;
    final displayBurned = usesKilojoules ? UnitCalc.kcalToKj(widget.totalKcalBurned) : widget.totalKcalBurned;

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final progressColor = isOver ? scheme.error : scheme.primary;
    final statusTitle = isZh
        ? (isOver ? '今日已超标' : '今日剩余')
        : (isOver ? S.of(context).kcalTooMuchLabel : S.of(context).kcalLeftLabel);
    final baseDisplayBudget =
        (displayDaily - displayBurned).clamp(0.0, 99999.0);
    final summaryLine = isZh
        ? (displayBurned > 0
            ? '预算 ${baseDisplayBudget.round()} · 运动补偿 +${displayBurned.round()}'
            : '每日预算 ${displayDaily.round()} · 已吃 ${displaySupplied.round()}')
        : '${S.of(context).burnedLabel} ${displayBurned.round()} · ${S.of(context).suppliedLabel} ${displaySupplied.round()}';

    return Padding(
      padding: const EdgeInsets.fromLTRB(Dimens.spacing16, Dimens.spacing4, Dimens.spacing16, Dimens.spacing4),
      child: AppCard(
        borderRadius: 24,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        identifier: 'home-kcal-gauge',
                        label: '${displayValue.round()} $statusTitle',
                        button: true,
                        onTap: _openKcalGoalInfoScreen,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: _openKcalGoalInfoScreen,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(statusTitle, style: textTheme.titleMedium),
                                  const SizedBox(width: 2),
                                  Icon(Icons.chevron_right_rounded, size: 18, color: palette.textMuted),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Text(
                                    '${displayValue.round()}',
                                    style: textTheme.displaySmall?.copyWith(
                                      height: 1.05,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                      color: isOver
                                          ? scheme.error
                                          : palette.textStrong,
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    unitLabel,
                                    style: textTheme.bodyMedium?.copyWith(color: palette.textMuted),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        summaryLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(color: palette.fatColor, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 7),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 7,
                          backgroundColor: palette.surfaceMuted,
                          valueColor: AlwaysStoppedAnimation<Color>(progressColor),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${displaySupplied.round()}/${displayDaily.round()} $unitLabel',
                        style: textTheme.labelSmall?.copyWith(color: palette.textMuted),
                      ),
                      const SizedBox(height: 10),
                      Text('营养素(g)', style: textTheme.titleSmall),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: _CompactMacroColumn(
                              label: S.of(context).proteinLabel,
                              intake: widget.totalProteinsIntake,
                              goal: widget.totalProteinsGoal,
                              color: palette.proteinColor,
                              palette: palette,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _CompactMacroColumn(
                              label: S.of(context).carbsLabel,
                              intake: widget.totalCarbsIntake,
                              goal: widget.totalCarbsGoal,
                              color: palette.carbsColor,
                              palette: palette,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _CompactMacroColumn(
                              label: S.of(context).fatLabel,
                              intake: widget.totalFatsIntake,
                              goal: widget.totalFatsGoal,
                              color: palette.fatColor,
                              palette: palette,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (widget.waterGoalMl > 0) ...[
                  const SizedBox(width: 14),
                  _CylinderWaterGlass(
                    waterMl: widget.waterMlToday,
                    goalMl: widget.waterGoalMl,
                    palette: palette,
                    onTap: widget.onWaterTap,
                    onLongPress: widget.onWaterLongPress,
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            Divider(height: 1, thickness: 0.6, color: palette.border.withValues(alpha: 0.6)),
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () {
                HapticFeedback.lightImpact();
                Navigator.of(context).pushNamed(NavigationOptions.fastingRoute);
              },
              child: Padding(
                padding: const EdgeInsets.only(top: 7, bottom: 1),
                child: Row(
                  children: [
                    Icon(Icons.bedtime_outlined, size: 16, color: palette.textMuted),
                    const SizedBox(width: 6),
                    Text(
                      '轻断食 · 查看与开启',
                      style: textTheme.bodySmall?.copyWith(color: palette.textMuted),
                    ),
                    const Spacer(),
                    Icon(Icons.chevron_right_rounded, size: 18, color: palette.textMuted),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CompactMacroColumn extends StatelessWidget {
  final String label;
  final double intake;
  final double goal;
  final Color color;
  final AppPalette palette;

  const _CompactMacroColumn({
    required this.label,
    required this.intake,
    required this.goal,
    required this.color,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final pct = goal <= 0 ? 0.0 : (intake / goal).clamp(0.0, 1.0);
    final remain = (goal - intake).clamp(0.0, 9999.0).round();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.labelSmall?.copyWith(color: palette.textMuted),
        ),
        const SizedBox(height: 2),
        Text(
          '$remain',
          style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(
            value: pct,
            minHeight: 5,
            backgroundColor: palette.surfaceMuted,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '${intake.round()}/${goal.round()}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.labelSmall?.copyWith(color: palette.textMuted, fontSize: 10.5),
        ),
      ],
    );
  }
}

/// 吃有数同款 3D 圆柱玻璃水杯：椭圆杯口 + 刻度线 + 连续流动波浪水体 + 缓缓上升气泡 + 随水位浮动的百分比胶囊。
class _CylinderWaterGlass extends StatefulWidget {
  final int waterMl;
  final int goalMl;
  final AppPalette palette;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  const _CylinderWaterGlass({
    required this.waterMl,
    required this.goalMl,
    required this.palette,
    this.onTap,
    this.onLongPress,
  });

  @override
  State<_CylinderWaterGlass> createState() => _CylinderWaterGlassState();
}

class _CylinderWaterGlassState extends State<_CylinderWaterGlass>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3600),
    );
    if (widget.waterMl > 0) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant _CylinderWaterGlass oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.waterMl > 0 && !_controller.isAnimating) {
      _controller.repeat();
    } else if (widget.waterMl <= 0 && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ratio = widget.goalMl <= 0 ? 0.0 : (widget.waterMl / widget.goalMl).clamp(0.0, 1.0);
    final pct = (ratio * 100).round();
    const waterColor = Color(0xFF39B9EB);
    final textTheme = Theme.of(context).textTheme;
    const glassHeight = 166.0;
    const glassWidth = 78.0;
    // 百分比胶囊随水位上下浮动，始终保持在水面上方并限制在杯内
    final badgeBottom = (glassHeight * ratio + 8.0).clamp(14.0, glassHeight - 34.0);

    return SizedBox(
      width: glassWidth,
      child: Column(
        children: [
          Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.onTap,
              onLongPress: widget.onLongPress,
              child: SizedBox(
                height: glassHeight,
                width: glassWidth,
                child: Stack(
                  alignment: Alignment.bottomCenter,
                  children: [
                    CustomPaint(
                      size: const Size(glassWidth, glassHeight),
                      painter: _CylinderWaterPainter(
                        ratio: ratio,
                        waterColor: waterColor,
                        isDark: isDark,
                        outlineColor: isDark
                            ? Colors.white.withValues(alpha: 0.28)
                            : widget.palette.border,
                        wavePhase: _controller,
                      ),
                    ),
                    AnimatedPositioned(
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                      bottom: badgeBottom,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF233640).withValues(alpha: 0.92)
                              : Colors.white.withValues(alpha: 0.92),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: waterColor.withValues(alpha: 0.35),
                            width: 0.8,
                          ),
                        ),
                        child: Text(
                          '$pct%',
                          style: textTheme.labelSmall?.copyWith(
                            color: waterColor,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${widget.waterMl} / ${widget.goalMl}ml',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.labelSmall?.copyWith(
              color: widget.palette.textMuted,
              fontSize: 10.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _CylinderWaterPainter extends CustomPainter {
  final double ratio;
  final Color waterColor;
  final bool isDark;
  final Color outlineColor;
  final Animation<double> wavePhase;

  _CylinderWaterPainter({
    required this.ratio,
    required this.waterColor,
    required this.isDark,
    required this.outlineColor,
    required this.wavePhase,
  }) : super(repaint: wavePhase);

  // (x比例, 初始相位, 半径, 上升倍率, 左右摇摆幅度)
  static const _bubbles = [
    (0.26, 0.05, 2.8, 1.0, 2.6),
    (0.52, 0.28, 2.0, 1.0, 2.0),
    (0.72, 0.50, 3.1, 1.0, 2.4),
    (0.38, 0.72, 2.3, 2.0, 1.8),
    (0.62, 0.88, 1.8, 2.0, 1.5),
    (0.44, 0.16, 2.6, 1.0, 2.2),
  ];

  Path _buildGlassPath(Size size, double rimH) {
    // 经典上宽下窄玻璃水杯轮廓（杯口宽、杯底微收、圆润厚杯底），一眼辨认是水杯
    const topInset = 2.0;
    const bottomInset = 9.5;
    final topY = rimH * 0.55;
    final bottomY = size.height - 2.0;
    const cornerR = 11.0;

    return Path()
      ..moveTo(topInset, topY)
      ..lineTo(bottomInset, bottomY - cornerR)
      ..quadraticBezierTo(
        bottomInset + 1,
        bottomY,
        bottomInset + cornerR,
        bottomY,
      )
      ..lineTo(size.width - bottomInset - cornerR, bottomY)
      ..quadraticBezierTo(
        size.width - bottomInset - 1,
        bottomY,
        size.width - bottomInset,
        bottomY - cornerR,
      )
      ..lineTo(size.width - topInset, topY)
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    const rimH = 11.0;
    const glassBaseH = 6.0;
    final glassPath = _buildGlassPath(size, rimH);

    // 1. 杯内玻璃质感底色 + 水体裁剪
    canvas.save();
    canvas.clipPath(glassPath);
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: isDark
              ? [
                  Colors.white.withValues(alpha: 0.13),
                  Colors.white.withValues(alpha: 0.03),
                  Colors.white.withValues(alpha: 0.09),
                ]
              : [
                  waterColor.withValues(alpha: 0.12),
                  Colors.white.withValues(alpha: 0.55),
                  waterColor.withValues(alpha: 0.08),
                ],
        ).createShader(Offset.zero & size),
    );

    // 2. 连续流动的双层波浪水体 + 上升气泡（位于厚杯底上方）
    if (ratio > 0) {
      final t = wavePhase.value;
      final phase = t * math.pi * 2;
      final usableH = size.height - rimH - glassBaseH;
      final waterH = usableH * ratio;
      final bottomWaterY = size.height - glassBaseH;
      final topY = bottomWaterY - waterH;

      // 后层柔和波浪
      final backWave = Path()..moveTo(0, topY);
      for (double x = 0; x <= size.width; x += 2) {
        final y = topY +
            math.sin((x / size.width) * math.pi * 2 - phase + 1.2) * 2.4;
        backWave.lineTo(x, y);
      }
      backWave
        ..lineTo(size.width, bottomWaterY)
        ..lineTo(0, bottomWaterY)
        ..close();

      canvas.drawPath(
        backWave,
        Paint()..color = waterColor.withValues(alpha: isDark ? 0.36 : 0.30),
      );

      // 前层主波浪
      final wavePath = Path()..moveTo(0, topY);
      for (double x = 0; x <= size.width; x += 2) {
        final y =
            topY + math.sin((x / size.width) * math.pi * 2 + phase) * 3.0;
        wavePath.lineTo(x, y);
      }
      wavePath
        ..lineTo(size.width, bottomWaterY)
        ..lineTo(0, bottomWaterY)
        ..close();

      canvas.drawPath(
        wavePath,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              waterColor.withValues(alpha: isDark ? 0.88 : 0.78),
              waterColor.withValues(alpha: isDark ? 0.54 : 0.46),
            ],
          ).createShader(Rect.fromLTWH(0, topY, size.width, waterH)),
      );

      // 持续上升气泡
      if (waterH > 14) {
        final travel = (waterH - 10).clamp(4.0, usableH);
        for (final b in _bubbles) {
          final progress = (t * b.$4 + b.$2) % 1.0;
          final by = bottomWaterY - 4 - travel * progress;
          if (by <= topY + 3) continue;
          final bx = size.width * b.$1 +
              math.sin(progress * math.pi * 2 + b.$2 * 8) * b.$5;
          final fadeIn = (progress / 0.18).clamp(0.0, 1.0);
          final fadeOut = ((1.0 - progress) / 0.22).clamp(0.0, 1.0);
          final alpha = 0.55 * fadeIn * fadeOut;
          final bubblePaint = Paint()
            ..color = Colors.white.withValues(alpha: alpha);
          canvas.drawCircle(Offset(bx, by), b.$3, bubblePaint);
          if (b.$3 >= 2.3) {
            canvas.drawCircle(
              Offset(bx - b.$3 * 0.32, by - b.$3 * 0.32),
              b.$3 * 0.28,
              Paint()..color = Colors.white.withValues(alpha: alpha * 1.35),
            );
          }
        }
      }
    }

    // 3. 透明厚玻璃杯底质感
    canvas.drawRect(
      Rect.fromLTWH(0, size.height - glassBaseH, size.width, glassBaseH),
      Paint()
        ..color = isDark
            ? Colors.white.withValues(alpha: 0.14)
            : Colors.white.withValues(alpha: 0.72),
    );
    canvas.drawLine(
      Offset(0, size.height - glassBaseH),
      Offset(size.width, size.height - glassBaseH),
      Paint()
        ..color = outlineColor.withValues(alpha: 0.45)
        ..strokeWidth = 0.9,
    );

    // 4. 沿斜杯壁的左侧弧面高光反光带
    final highlight = Path()
      ..moveTo(9, rimH + 5)
      ..lineTo(14.5, rimH + 5)
      ..lineTo(19.5, size.height - glassBaseH - 6)
      ..lineTo(14.5, size.height - glassBaseH - 6)
      ..close();
    canvas.drawPath(
      highlight,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: isDark ? 0.22 : 0.65),
            Colors.white.withValues(alpha: 0.03),
          ],
        ).createShader(Offset.zero & size),
    );

    // 5. 右侧杯壁精致刻度线（长短交替）
    final tickPaint = Paint()
      ..color = outlineColor.withValues(alpha: 0.65)
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round;
    for (int i = 1; i <= 5; i++) {
      final frac = i / 6.0;
      final y = rimH + (size.height - rimH - glassBaseH - 4) * frac;
      final wallX = size.width - (2.0 + 7.5 * frac);
      final len = i.isEven ? 9.0 : 5.5;
      canvas.drawLine(Offset(wallX - len - 2, y), Offset(wallX - 2, y), tickPaint);
    }
    canvas.restore();

    // 6. 玻璃杯身外轮廓 + 3D 椭圆杯口
    final strokePaint = Paint()
      ..color = outlineColor.withValues(alpha: isDark ? 0.85 : 0.9)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(glassPath, strokePaint);

    final rimRect = Rect.fromLTWH(2.0, 1.0, size.width - 4.0, rimH);
    canvas.drawOval(
      rimRect,
      Paint()
        ..color = isDark
            ? Colors.white.withValues(alpha: 0.14)
            : Colors.white.withValues(alpha: 0.82)
        ..style = PaintingStyle.fill,
    );
    canvas.drawOval(rimRect, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _CylinderWaterPainter oldDelegate) =>
      oldDelegate.ratio != ratio ||
      oldDelegate.isDark != isDark ||
      oldDelegate.wavePhase != wavePhase;
}
