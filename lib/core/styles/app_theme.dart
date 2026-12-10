import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/wallpaper_provider.dart';

/// Friendly, highly readable type. Nunito carries everything — rounded enough to
/// feel warm, calm enough to stay legible in dense lists. Heavy weights give the
/// hero numbers presence without needing a separate display face.
TextTheme appTextTheme(AppPalette p) {
  const f = 'Nunito';
  const tnum = [FontFeature.tabularFigures()];
  TextStyle s(double size, FontWeight w, {double spacing = 0, Color? color}) =>
      TextStyle(
        fontFamily: f,
        fontSize: size,
        fontWeight: w,
        letterSpacing: spacing,
        color: color ?? p.textStrong,
        fontFeatures: tnum,
      );
  return TextTheme(
    displayLarge: s(57, FontWeight.w800, spacing: -1),
    displayMedium: s(45, FontWeight.w800, spacing: -0.5),
    displaySmall: s(36, FontWeight.w800),
    headlineLarge: s(32, FontWeight.w800),
    headlineMedium: s(28, FontWeight.w700),
    headlineSmall: s(23, FontWeight.w700),
    titleLarge: s(21, FontWeight.w700),
    titleMedium: s(16, FontWeight.w700),
    titleSmall: s(14, FontWeight.w600),
    bodyLarge: s(16, FontWeight.w500),
    bodyMedium: s(14, FontWeight.w500),
    bodySmall: s(12.5, FontWeight.w500, color: p.textMuted),
    labelLarge: s(15, FontWeight.w700),
    labelMedium: s(13, FontWeight.w700),
    labelSmall: s(11.5, FontWeight.w700, color: p.textMuted),
  );
}

/// Builds the unified QingShu design language [ThemeData] for a palette.
/// Component themes carry consistent rounded radii, hairline glass borders,
/// flat surfaces and restrained elevation so every screen — cards, dialogs,
/// bottom sheets, inputs, chips, menus and floating snackbars — speaks one
/// cohesive visual language in both wallpaper and solid-canvas modes.
ThemeData buildAppTheme(
  AppPalette p, {
  bool hasWallpaper = false,
  PageTransitionStyle pageTransition = PageTransitionStyle.fadeForwards,
}) {
  final isDark = p.brightness == Brightness.dark;
  final scheme = p.colorScheme;
  final text = appTextTheme(p);
  const pill = StadiumBorder();

  final glassBorder = hasWallpaper
      ? Colors.white.withValues(alpha: isDark ? 0.16 : 0.72)
      : p.border.withValues(alpha: 0.85);
  final cardFill = hasWallpaper
      ? (isDark ? const Color(0xFF1A2020) : Colors.white)
            .withValues(alpha: 0.82)
      : p.surface;
  final modalFill = hasWallpaper
      ? (isDark ? const Color(0xFF192020) : Colors.white)
            .withValues(alpha: 0.94)
      : p.surface;
  final mutedFill = hasWallpaper
      ? (isDark ? Colors.white : const Color(0xFF153432))
            .withValues(alpha: isDark ? 0.08 : 0.06)
      : p.surfaceMuted;
  final dividerColor = isDark
      ? Colors.white.withValues(alpha: 0.08)
      : p.border.withValues(alpha: 0.65);

  final modalBorder = BorderSide(color: glassBorder, width: Dimens.hairline);

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: hasWallpaper ? Colors.transparent : p.canvas,
    dividerColor: dividerColor,
    textTheme: text,
    splashFactory: InkSparkle.splashFactory,
    cardTheme: CardThemeData(
      color: cardFill,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: Dimens.borderRadiusL,
        side: modalBorder,
      ),
      margin: EdgeInsets.zero,
    ),
    appBarTheme: AppBarThemeData(
      backgroundColor: hasWallpaper ? Colors.transparent : p.canvas,
      surfaceTintColor: Colors.transparent,
      foregroundColor: p.textStrong,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleSpacing: 4,
      titleTextStyle: text.titleLarge?.copyWith(
        fontSize: 19,
        fontWeight: FontWeight.w700,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: cardFill,
      indicatorColor: p.accent.withValues(alpha: 0.16),
      elevation: 0,
      height: 72,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      indicatorShape: pill,
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: p.accent,
      foregroundColor: p.onAccent,
      elevation: 0,
      focusElevation: 0,
      hoverElevation: 0,
      highlightElevation: 0,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(22)),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: p.accent,
        foregroundColor: p.onAccent,
        minimumSize: const Size(64, Dimens.minTouchTarget),
        shape: pill,
        textStyle: text.labelLarge,
        elevation: 0,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: p.accent,
        foregroundColor: p.onAccent,
        minimumSize: const Size(64, 46),
        shape: pill,
        textStyle: text.labelLarge,
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: p.textStrong,
        backgroundColor: hasWallpaper ? cardFill : Colors.transparent,
        minimumSize: const Size(64, 46),
        shape: pill,
        side: modalBorder,
        textStyle: text.labelLarge,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: p.accent,
        textStyle: text.labelLarge,
        shape: pill,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: p.textStrong),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: mutedFill,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: Dimens.spacing16,
        vertical: Dimens.spacing12,
      ),
      hintStyle: text.bodyMedium?.copyWith(
        color: p.textMuted.withValues(alpha: 0.72),
      ),
      border: OutlineInputBorder(
        borderRadius: Dimens.borderRadiusM,
        borderSide: hasWallpaper ? modalBorder : BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: Dimens.borderRadiusM,
        borderSide: hasWallpaper ? modalBorder : BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: Dimens.borderRadiusM,
        borderSide: BorderSide(color: p.accent, width: 1.6),
      ),
    ),
    chipTheme: ChipThemeData(
      showCheckmark: false,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      backgroundColor: mutedFill,
      selectedColor: p.accent.withValues(alpha: isDark ? 0.24 : 0.16),
      side: WidgetStateBorderSide.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? BorderSide(color: p.accent.withValues(alpha: 0.65), width: 1.1)
            : (hasWallpaper
                  ? modalBorder
                  : const BorderSide(color: Colors.transparent, width: 1.1)),
      ),
      labelStyle: text.labelMedium?.copyWith(
        color: p.textStrong,
        fontWeight: FontWeight.w600,
      ),
      secondaryLabelStyle: text.labelMedium?.copyWith(
        color: p.accent,
        fontWeight: FontWeight.w600,
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: modalFill,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: Dimens.borderRadiusL,
        side: modalBorder,
      ),
      titleTextStyle: text.titleLarge,
      contentTextStyle: text.bodyMedium?.copyWith(color: p.textMuted),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: modalFill,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: Dimens.borderRadiusM,
        side: modalBorder,
      ),
      textStyle: text.bodyMedium,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      backgroundColor: isDark
          ? const Color(0xFF232B2B)
          : const Color(0xFF1A2423),
      contentTextStyle: text.bodyMedium?.copyWith(color: Colors.white),
      actionTextColor: const Color(0xFF56DFC9),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: Colors.white.withValues(alpha: isDark ? 0.12 : 0.06),
          width: Dimens.hairline,
        ),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: dividerColor,
      thickness: Dimens.hairline,
      space: 1,
    ),
    tabBarTheme: TabBarThemeData(
      dividerColor: Colors.transparent,
      indicatorSize: TabBarIndicatorSize.tab,
      labelColor: p.accent,
      unselectedLabelColor: p.textMuted,
      labelStyle: text.labelLarge,
      unselectedLabelStyle: text.labelMedium,
      indicator: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: p.accent.withValues(alpha: isDark ? 0.18 : 0.12),
      ),
    ),
    datePickerTheme: DatePickerThemeData(
      backgroundColor: modalFill,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: Dimens.borderRadiusL,
        side: modalBorder,
      ),
    ),
    timePickerTheme: TimePickerThemeData(
      backgroundColor: modalFill,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: Dimens.borderRadiusL,
        side: modalBorder,
      ),
    ),
    // An off switch's thumb and outline in the muted text colour, 3:1
    // against the card (WCAG 1.4.11); the hairline `outline` it took before
    // was about 1.2:1.
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ||
                states.contains(WidgetState.disabled)
            ? null
            : p.textMuted,
      ),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ||
                states.contains(WidgetState.disabled)
            ? null
            : p.textMuted,
      ),
    ),
    // The chosen segment in the accent with its on-colour, so the choice
    // shows without the check mark (WCAG 1.4.11); `secondaryContainer`, its
    // default, is about 1.1:1 against the rest.
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? scheme.primary : null,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? scheme.onPrimary : null,
        ),
        iconColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? scheme.onPrimary : null,
        ),
      ),
    ),
    listTileTheme: ListTileThemeData(
      shape: const RoundedRectangleBorder(borderRadius: Dimens.borderRadiusM),
      iconColor: p.textMuted,
      textColor: p.textStrong,
      titleTextStyle: text.titleSmall,
      subtitleTextStyle: text.bodySmall,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: modalFill,
      modalBackgroundColor: modalFill,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      modalElevation: 0,
      clipBehavior: Clip.antiAlias,
      dragHandleColor: p.textMuted.withValues(alpha: 0.35),
      dragHandleSize: const Size(36, 4),
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(Dimens.radiusXL),
        ),
        side: modalBorder,
      ),
    ),
    // 统一使用透明安全的多风格路由转场（用户可在设置页实时切换 4 套旗舰方案），
    // 全程不铺设不透明底色，确保固定壁纸连续可见且两页绝不叠字重影。
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        TargetPlatform.android: _WallpaperSafePageTransitionsBuilder(
          style: pageTransition,
        ),
        TargetPlatform.linux: _WallpaperSafePageTransitionsBuilder(
          style: pageTransition,
        ),
        TargetPlatform.windows: _WallpaperSafePageTransitionsBuilder(
          style: pageTransition,
        ),
        TargetPlatform.fuchsia: _WallpaperSafePageTransitionsBuilder(
          style: pageTransition,
        ),
        TargetPlatform.iOS: _WallpaperSafePageTransitionsBuilder(
          style: pageTransition,
        ),
        TargetPlatform.macOS: const CupertinoPageTransitionsBuilder(),
      },
    ),
  );
}

/// 基于 Android 16 Material 3 `FadeForwardsPageTransitionsBuilder` 架构打造的
/// 多风格透明壁纸安全路由转场（`DualTransitionBuilder` + `delegatedTransition`）：
/// 支持 4 套旗舰方案实时切换：
/// 1. `fadeForwards`：Android 16 M3 横向平推（+22% / -18%，340ms）
/// 2. `sharedZ`：澎湃 / Pixel Z 轴景深缩放（0.92↔1.0 / 1.0↔1.06，290ms）
/// 3. `bottomLift`：现代玻璃卡微上浮（下方 +7.5% 上浮 + 微缩，280ms）
/// 4. `parallaxPush`：iOS / OriginOS 全幅视差侧推（+72% / -26%，340ms）
/// 全部采用零重影透明度接力（退场前 24% 彻底退隐、入场 18%→62% 显影），壁纸全程不断层。
class _WallpaperSafePageTransitionsBuilder extends PageTransitionsBuilder {
  final PageTransitionStyle style;

  const _WallpaperSafePageTransitionsBuilder({
    this.style = PageTransitionStyle.fadeForwards,
  });

  static const Curve _motionCurve = Curves.easeInOutCubicEmphasized;

  static final Animatable<double> _fadeIn = Tween<double>(
    begin: 0.0,
    end: 1.0,
  ).chain(CurveTween(curve: const Interval(0.18, 0.62, curve: Curves.easeOut)));

  static final Animatable<double> _fadeOut = Tween<double>(
    begin: 1.0,
    end: 0.0,
  ).chain(CurveTween(curve: const Interval(0.0, 0.24, curve: Curves.easeOut)));

  static final Animatable<Offset> _forwardsEnterSlide = Tween<Offset>(
    begin: const Offset(0.22, 0.0),
    end: Offset.zero,
  ).chain(CurveTween(curve: _motionCurve));

  static final Animatable<Offset> _forwardsPopSlide = Tween<Offset>(
    begin: Offset.zero,
    end: const Offset(0.22, 0.0),
  ).chain(CurveTween(curve: _motionCurve));

  static final Animatable<Offset> _forwardsSecondaryExit = Tween<Offset>(
    begin: Offset.zero,
    end: const Offset(-0.18, 0.0),
  ).chain(CurveTween(curve: _motionCurve));

  static final Animatable<Offset> _forwardsSecondaryReturn = Tween<Offset>(
    begin: const Offset(-0.18, 0.0),
    end: Offset.zero,
  ).chain(CurveTween(curve: _motionCurve));

  static final Animatable<double> _zEnterScale = Tween<double>(
    begin: 0.92,
    end: 1.0,
  ).chain(CurveTween(curve: _motionCurve));

  static final Animatable<double> _zPopScale = Tween<double>(
    begin: 1.0,
    end: 0.92,
  ).chain(CurveTween(curve: _motionCurve));

  static final Animatable<double> _zSecondaryExitScale = Tween<double>(
    begin: 1.0,
    end: 1.06,
  ).chain(CurveTween(curve: _motionCurve));

  static final Animatable<double> _zSecondaryReturnScale = Tween<double>(
    begin: 1.06,
    end: 1.0,
  ).chain(CurveTween(curve: _motionCurve));

  static final Animatable<Offset> _liftEnterSlide = Tween<Offset>(
    begin: const Offset(0.0, 0.075),
    end: Offset.zero,
  ).chain(CurveTween(curve: _motionCurve));

  static final Animatable<Offset> _liftPopSlide = Tween<Offset>(
    begin: Offset.zero,
    end: const Offset(0.0, 0.075),
  ).chain(CurveTween(curve: _motionCurve));

  static final Animatable<double> _liftEnterScale = Tween<double>(
    begin: 0.975,
    end: 1.0,
  ).chain(CurveTween(curve: _motionCurve));

  static final Animatable<double> _liftPopScale = Tween<double>(
    begin: 1.0,
    end: 0.975,
  ).chain(CurveTween(curve: _motionCurve));

  static final Animatable<double> _liftSecondaryExitScale = Tween<double>(
    begin: 1.0,
    end: 0.965,
  ).chain(CurveTween(curve: _motionCurve));

  static final Animatable<double> _liftSecondaryReturnScale = Tween<double>(
    begin: 0.965,
    end: 1.0,
  ).chain(CurveTween(curve: _motionCurve));

  static final Animatable<Offset> _parallaxEnterSlide = Tween<Offset>(
    begin: const Offset(0.72, 0.0),
    end: Offset.zero,
  ).chain(CurveTween(curve: _motionCurve));

  static final Animatable<Offset> _parallaxPopSlide = Tween<Offset>(
    begin: Offset.zero,
    end: const Offset(0.72, 0.0),
  ).chain(CurveTween(curve: _motionCurve));

  static final Animatable<Offset> _parallaxSecondaryExit = Tween<Offset>(
    begin: Offset.zero,
    end: const Offset(-0.26, 0.0),
  ).chain(CurveTween(curve: _motionCurve));

  static final Animatable<Offset> _parallaxSecondaryReturn = Tween<Offset>(
    begin: const Offset(-0.26, 0.0),
    end: Offset.zero,
  ).chain(CurveTween(curve: _motionCurve));

  @override
  Duration get transitionDuration => switch (style) {
    PageTransitionStyle.fadeForwards => const Duration(milliseconds: 340),
    PageTransitionStyle.sharedZ => const Duration(milliseconds: 290),
    PageTransitionStyle.bottomLift => const Duration(milliseconds: 280),
    PageTransitionStyle.parallaxPush => const Duration(milliseconds: 340),
  };

  @override
  DelegatedTransitionBuilder? get delegatedTransition =>
      (
        BuildContext context,
        Animation<double> animation,
        Animation<double> secondaryAnimation,
        bool allowSnapshotting,
        Widget? child,
      ) => _buildSecondary(context, secondaryAnimation, child);

  Widget _buildSecondary(
    BuildContext context,
    Animation<double> secondaryAnimation,
    Widget? child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return child ?? const SizedBox.shrink();
    }
    return DualTransitionBuilder(
      animation: ReverseAnimation(secondaryAnimation),
      forwardBuilder: (context, animation, child) {
        final faded = FadeTransition(
          opacity: _fadeIn.animate(animation),
          child: child,
        );
        return switch (style) {
          PageTransitionStyle.fadeForwards => SlideTransition(
            position: _forwardsSecondaryReturn.animate(animation),
            child: faded,
          ),
          PageTransitionStyle.sharedZ => ScaleTransition(
            scale: _zSecondaryReturnScale.animate(animation),
            child: faded,
          ),
          PageTransitionStyle.bottomLift => ScaleTransition(
            scale: _liftSecondaryReturnScale.animate(animation),
            child: faded,
          ),
          PageTransitionStyle.parallaxPush => SlideTransition(
            position: _parallaxSecondaryReturn.animate(animation),
            child: faded,
          ),
        };
      },
      reverseBuilder: (context, animation, child) {
        final faded = FadeTransition(
          opacity: _fadeOut.animate(animation),
          child: child,
        );
        return switch (style) {
          PageTransitionStyle.fadeForwards => SlideTransition(
            position: _forwardsSecondaryExit.animate(animation),
            child: faded,
          ),
          PageTransitionStyle.sharedZ => ScaleTransition(
            scale: _zSecondaryExitScale.animate(animation),
            child: faded,
          ),
          PageTransitionStyle.bottomLift => ScaleTransition(
            scale: _liftSecondaryExitScale.animate(animation),
            child: faded,
          ),
          PageTransitionStyle.parallaxPush => SlideTransition(
            position: _parallaxSecondaryExit.animate(animation),
            child: faded,
          ),
        };
      },
      child: child,
    );
  }

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return child;
    }

    return DualTransitionBuilder(
      animation: animation,
      forwardBuilder: (context, animation, child) {
        final faded = FadeTransition(
          opacity: _fadeIn.animate(animation),
          child: child,
        );
        return switch (style) {
          PageTransitionStyle.fadeForwards => SlideTransition(
            position: _forwardsEnterSlide.animate(animation),
            child: faded,
          ),
          PageTransitionStyle.sharedZ => ScaleTransition(
            scale: _zEnterScale.animate(animation),
            child: faded,
          ),
          PageTransitionStyle.bottomLift => SlideTransition(
            position: _liftEnterSlide.animate(animation),
            child: ScaleTransition(
              scale: _liftEnterScale.animate(animation),
              child: faded,
            ),
          ),
          PageTransitionStyle.parallaxPush => SlideTransition(
            position: _parallaxEnterSlide.animate(animation),
            child: faded,
          ),
        };
      },
      reverseBuilder: (context, animation, child) {
        final faded = IgnorePointer(
          ignoring: animation.status == AnimationStatus.forward,
          child: FadeTransition(
            opacity: _fadeOut.animate(animation),
            child: child,
          ),
        );
        return switch (style) {
          PageTransitionStyle.fadeForwards => SlideTransition(
            position: _forwardsPopSlide.animate(animation),
            child: faded,
          ),
          PageTransitionStyle.sharedZ => ScaleTransition(
            scale: _zPopScale.animate(animation),
            child: faded,
          ),
          PageTransitionStyle.bottomLift => SlideTransition(
            position: _liftPopSlide.animate(animation),
            child: ScaleTransition(
              scale: _liftPopScale.animate(animation),
              child: faded,
            ),
          ),
          PageTransitionStyle.parallaxPush => SlideTransition(
            position: _parallaxPopSlide.animate(animation),
            child: faded,
          ),
        };
      },
      child: _buildSecondary(context, secondaryAnimation, child),
    );
  }
}
