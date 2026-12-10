import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:opennutritracker/core/presentation/main_screen.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/core/utils/wallpaper_provider.dart';
import 'package:opennutritracker/features/onboarding/onboarding_screen.dart';
import 'package:provider/provider.dart';

/// 「轻数」品牌启动页：
/// 若用户已设置壁纸则直接透明透出全局固定壁纸（首帧即见壁纸，进主界面无缝衔接），
/// 未设壁纸时呈现翡翠青渐变底；760ms 利落完成光环扫掠后迅速切入主界面。
class SplashScreen extends StatefulWidget {
  final bool userInitialized;

  const SplashScreen({super.key, required this.userInitialized});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  static const _totalDuration = Duration(milliseconds: 760);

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

    const snappy = Cubic(0.16, 1.0, 0.3, 1.0);
    _iconScale = Tween<double>(begin: 0.90, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.45, curve: snappy),
      ),
    );
    _iconFade = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.28, curve: Curves.easeOut),
      ),
    );
    _ringSweep = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.05, 0.78, curve: snappy),
      ),
    );
    _textFade = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.20, 0.58, curve: Curves.easeOut),
      ),
    );
    _textSlide = Tween<Offset>(
      begin: const Offset(0, 0.12),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.20, 0.62, curve: snappy),
      ),
    );

    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) _goNext();
    });

    final reduceMotion = WidgetsBinding.instance.platformDispatcher
        .accessibilityFeatures.disableAnimations;
    if (reduceMotion) {
      _controller.value = 1.0;
      _reduceMotionTimer = Timer(const Duration(milliseconds: 350), _goNext);
    } else {
      _controller.forward();
    }
  }

  void _goNext() {
    if (_navigated || !mounted) return;
    _navigated = true;
    final targetRoute = widget.userInitialized
        ? NavigationOptions.mainRoute
        : NavigationOptions.onboardingRoute;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    Navigator.of(context).pushReplacement(
      _SplashToHomeRoute<void>(
        settings: RouteSettings(name: targetRoute),
        reduceMotion: reduceMotion,
        builder: (_) => widget.userInitialized
            ? const MainScreen()
            : const OnboardingScreen(),
      ),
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
    final wallpaper = context.watch<WallpaperProvider?>();
    final hasWallpaper = wallpaper != null && wallpaper.hasWallpaper;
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
      backgroundColor: hasWallpaper ? Colors.transparent : bgColors.last,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 开启壁纸时保持背景透明，让底层 GlobalWallpaperLayer 从首帧起直接可见
          if (!hasWallpaper)
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: bgColors,
                ),
              ),
            ),
          if (!hasWallpaper)
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(-0.45, -0.55),
                  radius: 1.05,
                  colors: [
                    brandMint.withValues(alpha: isDark ? 0.18 : 0.26),
                    Colors.transparent,
                  ],
                ),
              ),
            )
          else
            ColoredBox(
              color: (isDark ? Colors.black : Colors.white)
                  .withValues(alpha: isDark ? 0.16 : 0.18),
            ),
          SafeArea(
            child: Column(
              children: [
                const Spacer(flex: 5),
                // 核心图标 + 呼应图标内环的 270° 动态翡翠进度光环与光点扫尾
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
                              sparkColor: isDark
                                  ? const Color(0xFFA8FFF0)
                                  : Colors.white,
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

/// 呼应「轻数」图标核心视觉元素的 270° 翡翠进度光环画笔（含头部微光拖尾光点）。
class _SplashHaloRingPainter extends CustomPainter {
  final double progress;
  final Color trackColor;
  final Color startColor;
  final Color endColor;
  final Color sparkColor;

  const _SplashHaloRingPainter({
    required this.progress,
    required this.trackColor,
    required this.startColor,
    required this.endColor,
    required this.sparkColor,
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

    final p = progress.clamp(0.0, 1.0);
    final rect = Rect.fromCircle(center: center, radius: radius);
    // 从右侧 3 点钟方向顺时针扫过 270° 至顶部 12 点钟方向，与图标白色进度环缺口位置完全呼应
    const startAngle = 0.0;
    final sweepAngle = math.pi * 1.5 * p;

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

    // 进度前端的晶莹微光点，收尾时柔和收敛
    final tipAngle = startAngle + sweepAngle;
    final tip = Offset(
      center.dx + radius * math.cos(tipAngle),
      center.dy + radius * math.sin(tipAngle),
    );
    final sparkIntensity = p < 0.85 ? 1.0 : (1.0 - (p - 0.85) / 0.15) * 0.55 + 0.45;
    final haloPaint = Paint()
      ..color = startColor.withValues(alpha: 0.45 * sparkIntensity)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5.0);
    canvas.drawCircle(tip, 5.5, haloPaint);

    final corePaint = Paint()
      ..color = sparkColor.withValues(alpha: 0.92 * sparkIntensity);
    canvas.drawCircle(tip, 2.3, corePaint);
  }

  @override
  bool shouldRepaint(covariant _SplashHaloRingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.trackColor != trackColor;
}

/// 开屏页进主界面专用路由：
/// - 入场（`animation`）使用 180ms 极速纯淡入无缝承接开屏；
/// - 退场/被二级页覆盖（`secondaryAnimation`）完整委托给全局 [PageTransitionsTheme]，
///   确保从首页推入食物库/打卡日历/设置等透明底色页面时，底层首页立刻干净退隐，彻底杜绝两页重影叠加。
class _SplashToHomeRoute<T> extends MaterialPageRoute<T> {
  final bool reduceMotion;

  _SplashToHomeRoute({
    required super.builder,
    required super.settings,
    required this.reduceMotion,
  });

  @override
  Duration get transitionDuration =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 180);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (reduceMotion) return child;
    final entered = FadeTransition(
      opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
      child: child,
    );
    return Theme.of(context).pageTransitionsTheme.buildTransitions<T>(
      this,
      context,
      kAlwaysCompleteAnimation,
      secondaryAnimation,
      entered,
    );
  }
}
