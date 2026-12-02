import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';

/// 「轻数」品牌启动页：
/// 视觉完全呼应应用图标（翡翠青渐变底 + 270° 进度光环 + 水滴绿叶核心图标），
/// 开屏光环顺滑扫过 270° 同时图标轻弹浮现，1.15 秒后无缝进入主界面。
class SplashScreen extends StatefulWidget {
  final bool userInitialized;

  const SplashScreen({super.key, required this.userInitialized});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  static const _totalDuration = Duration(milliseconds: 1150);

  late final AnimationController _controller;
  late final Animation<double> _iconScale;
  late final Animation<double> _iconFade;
  late final Animation<double> _ringSweep;
  late final Animation<double> _textFade;
  late final Animation<Offset> _textSlide;
  Timer? _reduceMotionTimer;
  bool _navigated = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: _totalDuration);

    _iconScale = Tween<double>(begin: 0.84, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.55, curve: Curves.easeOutBack),
      ),
    );
    _iconFade = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.35, curve: Curves.easeOut),
      ),
    );
    _ringSweep = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.08, 0.82, curve: Cubic(0.22, 1.0, 0.36, 1.0)),
      ),
    );
    _textFade = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.28, 0.72, curve: Curves.easeOut),
      ),
    );
    _textSlide = Tween<Offset>(
      begin: const Offset(0, 0.18),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.28, 0.76, curve: Curves.easeOutCubic),
      ),
    );

    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) _goNext();
    });

    final reduceMotion = WidgetsBinding.instance.platformDispatcher
        .accessibilityFeatures.disableAnimations;
    if (reduceMotion) {
      _controller.value = 1.0;
      _reduceMotionTimer = Timer(const Duration(milliseconds: 500), _goNext);
    } else {
      _controller.forward();
    }
  }

  void _goNext() {
    if (_navigated || !mounted) return;
    _navigated = true;
    Navigator.of(context).pushReplacementNamed(
      widget.userInitialized
          ? NavigationOptions.mainRoute
          : NavigationOptions.onboardingRoute,
    );
  }

  @override
  void dispose() {
    _reduceMotionTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const brandTeal = Color(0xFF159A89);
    const brandMint = Color(0xFF56DFC9);

    final bgColors = isDark
        ? const [Color(0xFF0A1918), Color(0xFF0E1D1C), Color(0xFF0A1214)]
        : const [Color(0xFFEAF8F4), Color(0xFFF6FCFA), Color(0xFFFFFFFF)];
    final titleColor = isDark ? const Color(0xFFF0FBF8) : const Color(0xFF0D2D2A);
    final subtitleColor = isDark
        ? const Color(0xFF8FB8B2)
        : const Color(0xFF547974);

    return Scaffold(
      backgroundColor: bgColors.last,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 呼应图标左上柔光与翡翠青色调的背景渐变
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: bgColors,
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(-0.45, -0.55),
                radius: 1.05,
                colors: [
                  brandMint.withValues(alpha: isDark ? 0.18 : 0.28),
                  Colors.transparent,
                ],
              ),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                const Spacer(flex: 5),
                // 核心图标 + 呼应图标内环的 270° 动态翡翠进度光环
                AnimatedBuilder(
                  animation: _controller,
                  builder: (context, child) {
                    return SizedBox(
                      width: 156,
                      height: 156,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          CustomPaint(
                            size: const Size(156, 156),
                            painter: _SplashHaloRingPainter(
                              progress: _ringSweep.value,
                              trackColor: brandTeal.withValues(
                                alpha: isDark ? 0.16 : 0.12,
                              ),
                              startColor: brandMint,
                              endColor: brandTeal,
                            ),
                          ),
                          FadeTransition(
                            opacity: _iconFade,
                            child: ScaleTransition(
                              scale: _iconScale,
                              child: Container(
                                width: 106,
                                height: 106,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(28),
                                  boxShadow: [
                                    BoxShadow(
                                      color: brandTeal.withValues(
                                        alpha: isDark ? 0.40 : 0.28,
                                      ),
                                      blurRadius: 28,
                                      offset: const Offset(0, 10),
                                    ),
                                  ],
                                ),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(28),
                                  child: Image.asset(
                                    'assets/icon/qingshu_logo.png',
                                    width: 106,
                                    height: 106,
                                    fit: BoxFit.cover,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                const SizedBox(height: 24),
                FadeTransition(
                  opacity: _textFade,
                  child: SlideTransition(
                    position: _textSlide,
                    child: Column(
                      children: [
                        Text(
                          '轻数',
                          style: Theme.of(context)
                              .textTheme
                              .headlineMedium
                              ?.copyWith(
                                color: titleColor,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 2.4,
                              ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '轻记饮食 · 轻算热量',
                          style: Theme.of(context)
                              .textTheme
                              .bodyMedium
                              ?.copyWith(
                                color: subtitleColor,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 1.6,
                              ),
                        ),
                      ],
                    ),
                  ),
                ),
                const Spacer(flex: 6),
                FadeTransition(
                  opacity: _textFade,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 24),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.shield_outlined,
                          size: 14,
                          color: subtitleColor.withValues(alpha: 0.72),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '本地优先 · 纯净无广',
                          style: Theme.of(context)
                              .textTheme
                              .labelSmall
                              ?.copyWith(
                                color: subtitleColor.withValues(alpha: 0.72),
                                letterSpacing: 1.0,
                              ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 呼应「轻数」图标核心视觉元素的 270° 翡翠进度光环画笔。
class _SplashHaloRingPainter extends CustomPainter {
  final double progress;
  final Color trackColor;
  final Color startColor;
  final Color endColor;

  const _SplashHaloRingPainter({
    required this.progress,
    required this.trackColor,
    required this.startColor,
    required this.endColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = (size.shortestSide - 10) / 2;
    const strokeWidth = 5.0;

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, radius, trackPaint);

    if (progress <= 0.001) return;

    final rect = Rect.fromCircle(center: center, radius: radius);
    // 从右侧 3 点钟方向顺时针扫过 270° 至顶部 12 点钟方向，与图标白色进度环缺口位置完全呼应
    const startAngle = 0.0;
    final sweepAngle = math.pi * 1.5 * progress.clamp(0.0, 1.0);

    final ringPaint = Paint()
      ..shader = SweepGradient(
        startAngle: startAngle,
        endAngle: math.pi * 2,
        colors: [startColor, endColor, startColor],
      ).createShader(rect)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(rect, startAngle, sweepAngle, false, ringPaint);
  }

  @override
  bool shouldRepaint(covariant _SplashHaloRingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.trackColor != trackColor;
}
