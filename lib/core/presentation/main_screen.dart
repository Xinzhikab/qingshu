import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/add_item_bottom_sheet.dart';
import 'package:opennutritracker/core/presentation/widgets/demo_mode_banner.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/utils/health_rationale_service.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/meal_type_suggester.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/core/utils/wallpaper_provider.dart';
import 'package:opennutritracker/core/presentation/widgets/home_appbar.dart';
import 'package:opennutritracker/features/food_library/data/food_visual_lookup.dart';
import 'package:opennutritracker/features/home/home_page.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/core/presentation/widgets/main_appbar.dart';
import 'package:opennutritracker/features/profile/profile_page.dart';
import 'package:opennutritracker/features/settings/data/app_update_service.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/app_update_dialog.dart';
import 'package:opennutritracker/features/supplies/presentation/supplies_page.dart';
import 'package:opennutritracker/features/trends/presentation/trends_page.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:provider/provider.dart';

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  int _selectedPageIndex = 0;
  int? _outgoingPageIndex;
  int _tabSlideDirection = 1;
  bool _isDemoData = false;
  bool _checkingHealthRationale = false;
  bool _isAddSheetOpen = false;
  bool _programmaticPageMove = false;
  final List<bool> _visitedTabs = [true, false, false, false];

  late List<Widget> _bodyPages;
  late List<PreferredSizeWidget> _appbarPages;

  /// 同级 Tab 切换控制器（承载横向共享轴 / 纵向轻浮 / 微缩淡穿三种非划页模式）。
  late final AnimationController _tabController;
  late final Animation<double> _tabMotion;
  late final Animation<double> _tabEnterOpacity;
  late final Animation<double> _tabExitOpacity;

  /// 仅在「手势横划」模式下激活的 PageController 与 1:1 随指联动进度源。
  PageController? _pageController;
  final ValueNotifier<double?> _swipePageNotifier = ValueNotifier<double?>(null);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tabController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
      value: 1.0,
    );
    _tabMotion = CurvedAnimation(
      parent: _tabController,
      curve: Curves.easeInOutCubicEmphasized,
    );
    _tabEnterOpacity = CurvedAnimation(
      parent: _tabController,
      curve: const Interval(0.18, 0.66, curve: Curves.easeOut),
    );
    _tabExitOpacity = CurvedAnimation(
      parent: _tabController,
      curve: const Interval(0.0, 0.26, curve: Curves.easeOut),
    );
    _tabController.addStatusListener((status) {
      if (status == AnimationStatus.completed &&
          _outgoingPageIndex != null &&
          mounted) {
        setState(() => _outgoingPageIndex = null);
      }
    });
    _loadConfigDrivenUi();
    unawaited(FoodVisualLookup.prewarmVisualIndex().catchError((_) {}));
    _checkUpdateOnStartup();
  }

  PageController _ensurePageController() {
    if (_pageController != null) return _pageController!;
    final controller = PageController(initialPage: _selectedPageIndex);
    controller.addListener(_onPageControllerScroll);
    _pageController = controller;
    _swipePageNotifier.value = _selectedPageIndex.toDouble();
    return controller;
  }

  void _disposePageController() {
    final c = _pageController;
    if (c == null) return;
    c.removeListener(_onPageControllerScroll);
    c.dispose();
    _pageController = null;
    _swipePageNotifier.value = null;
  }

  void _onPageControllerScroll() {
    final c = _pageController;
    if (c == null || !c.hasClients) return;
    final page = c.page;
    if (page != null) {
      _swipePageNotifier.value = page;
    }
  }

  Future<void> _checkUpdateOnStartup() async {
    await Future<void>.delayed(const Duration(seconds: 3));
    if (!mounted) return;
    final result = await AppUpdateService.checkForUpdate();
    if (!mounted || !result.hasUpdate || result.latest == null) return;
    final skipped = await AppUpdateService.getSkippedTag();
    if (skipped == result.latest!.tagName) return;
    if (!await AppUpdateService.shouldAutoCheckToday()) return;
    await AppUpdateService.markAutoCheckedToday();
    if (!mounted) return;
    await showAppUpdateDialog(context, result);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposePageController();
    _swipePageNotifier.dispose();
    _tabController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      _maybeOpenHealthRationale();
    }
  }

  Future<void> _loadConfigDrivenUi() async {
    final config = await locator<GetConfigUsecase>().getConfig();
    if (!mounted) return;
    setState(() => _isDemoData = config.isDemoData);
    await _maybeOpenHealthRationale();
  }

  Future<void> _maybeOpenHealthRationale() async {
    if (_checkingHealthRationale) return;
    _checkingHealthRationale = true;
    final bool requested;
    try {
      requested = await HealthRationaleService.consumePendingRequest();
    } finally {
      _checkingHealthRationale = false;
    }
    if (!requested || !mounted) return;
    await Navigator.of(context).pushNamed(NavigationOptions.healthSyncRoute);
  }

  @override
  void didChangeDependencies() {
    _bodyPages = [
      const HomePage(),
      const TrendsPage(),
      const SuppliesPage(),
      const ProfilePage(),
    ];
    _appbarPages = [
      const HomeAppbar(),
      MainAppbar(title: S.of(context).trendsLabel, iconData: Icons.insights),
      const MainAppbar(title: '日用', iconData: Icons.inventory_2_rounded),
      MainAppbar(title: S.of(context).youLabel, iconData: Icons.account_circle),
    ];
    super.didChangeDependencies();
  }

  Future<void> _onCenterAddPressed(BuildContext context) async {
    HapticFeedback.lightImpact();
    final config = await locator<GetConfigUsecase>().getConfig();
    if (!context.mounted) return;
    final homeBloc = locator<HomeBloc>();
    final selectedDay = homeBloc.selectedDay ?? homeBloc.currentDay;
    setState(() => _isAddSheetOpen = true);
    try {
      await showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        elevation: 0,
        shape: const RoundedRectangleBorder(),
        builder: (BuildContext context) {
          return AddItemBottomSheet(
            day: selectedDay,
            showActivityTracking: config.showActivityTracking,
            usesImperialUnits: config.usesImperialFoodUnits,
            suggestedType: MealTypeSuggester.suggestFromTime(
              DateTime.now(),
              mealSharesPct: config.mealKcalSharesPct,
            ),
          );
        },
      );
    } finally {
      if (mounted) {
        setState(() => _isAddSheetOpen = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final wallpaper = context.watch<WallpaperProvider?>();
    final hasWallpaper = wallpaper != null && wallpaper.hasWallpaper;
    final navAlpha = hasWallpaper ? wallpaper.config.navOpacity : 0.96;
    final tabStyle =
        wallpaper?.config.tabTransition ?? TabTransitionStyle.sharedAxis;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final useSwipeMode = tabStyle == TabTransitionStyle.swipe && !reduceMotion;

    if (useSwipeMode) {
      _ensurePageController();
    } else if (_pageController != null) {
      _disposePageController();
    }

    final appBarDuration = (reduceMotion || tabStyle == TabTransitionStyle.instant)
        ? Duration.zero
        : switch (tabStyle) {
            TabTransitionStyle.verticalLift => const Duration(milliseconds: 210),
            TabTransitionStyle.fadeThrough => const Duration(milliseconds: 240),
            _ => const Duration(milliseconds: 260),
          };

    return Scaffold(
      extendBody: true,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(kToolbarHeight),
        child: AnimatedSwitcher(
          duration: appBarDuration,
          switchInCurve: Curves.easeInOutCubicEmphasized,
          switchOutCurve: Curves.easeOut,
          transitionBuilder: (child, animation) {
            if (appBarDuration == Duration.zero) return child;
            final isIncoming =
                child.key == ValueKey<int>(_selectedPageIndex);
            final opacityAnim = isIncoming
                ? CurvedAnimation(
                    parent: animation,
                    curve: const Interval(0.20, 0.72, curve: Curves.easeOut),
                  )
                : CurvedAnimation(
                    parent: animation,
                    curve: const Interval(0.68, 1.0, curve: Curves.easeIn),
                  );
            final beginOffset = switch (tabStyle) {
              TabTransitionStyle.verticalLift => Offset(
                0,
                isIncoming ? 0.14 : -0.08,
              ),
              TabTransitionStyle.fadeThrough => Offset.zero,
              _ => Offset(
                (isIncoming ? 0.06 : -0.06) * _tabSlideDirection,
                0,
              ),
            };
            return FadeTransition(
              opacity: opacityAnim,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: beginOffset,
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              ),
            );
          },
          child: KeyedSubtree(
            key: ValueKey<int>(_selectedPageIndex),
            child: _appbarPages[_selectedPageIndex],
          ),
        ),
      ),
      body: Stack(
        children: [
          if (!hasWallpaper)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(-0.8, -1.0),
                      radius: 1.25,
                      colors: [
                        scheme.primary.withValues(alpha: isDark ? 0.14 : 0.10),
                        palette.canvas.withValues(alpha: 0.0),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          if (!hasWallpaper)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(0.95, -0.7),
                      radius: 1.05,
                      colors: [
                        palette.carbsColor
                            .withValues(alpha: isDark ? 0.10 : 0.07),
                        palette.canvas.withValues(alpha: 0.0),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          Column(
            children: [
              if (_isDemoData) const DemoModeBanner(),
              Expanded(
                child: useSwipeMode
                    ? PageView.builder(
                        controller: _pageController,
                        physics: const BouncingScrollPhysics(
                          parent: AlwaysScrollableScrollPhysics(),
                        ),
                        itemCount: _bodyPages.length,
                        onPageChanged: _onSwipePageChanged,
                        itemBuilder: (context, i) => _KeepAliveTabSlot(
                          key: ValueKey<String>('swipe_tab_$i'),
                          child: _bodyPages[i],
                        ),
                      )
                    : Stack(
                        fit: StackFit.expand,
                        children: [
                          for (var i = 0; i < _bodyPages.length; i++)
                            _buildTabSlot(i, tabStyle),
                        ],
                      ),
              ),
            ],
          ),
        ],
      ),
      // 静态半透明磨砂底栏 + 紧致空间弹簧 / 1:1 随指联动滑块（零 BackdropFilter，120Hz 丝滑）
      bottomNavigationBar: _FluidBottomNavBar(
        selectedPageIndex: _selectedPageIndex,
        swipePageListenable: useSwipeMode ? _swipePageNotifier : null,
        isDark: isDark,
        hasWallpaper: hasWallpaper,
        navAlpha: navAlpha,
        palette: palette,
        scheme: scheme,
        isAddSheetOpen: _isAddSheetOpen,
        onSelectTab: (index) => _selectTab(index, tabStyle),
        onCenterAddPressed: () => _onCenterAddPressed(context),
      ),
    );
  }

  void _onSwipePageChanged(int index) {
    if (index == _selectedPageIndex) return;
    if (!_programmaticPageMove) {
      HapticFeedback.selectionClick();
    }
    setState(() {
      _tabSlideDirection = index > _selectedPageIndex ? 1 : -1;
      _visitedTabs[index] = true;
      _selectedPageIndex = index;
    });
  }

  /// 同级页固定结构槽位（支持横向共享轴 / 纵向轻浮 / 微缩淡穿 / 极速直出 4 套模式）：
  /// 节点层级恒定不变，仅驱动 GPU 变换与透明度，100% 保留滚动位置且零重影、零抽动。
  Widget _buildTabSlot(int index, TabTransitionStyle style) {
    final isCurrent = index == _selectedPageIndex;
    final isOutgoing = index == _outgoingPageIndex;
    final isVisible = isCurrent || isOutgoing;

    return Offstage(
      offstage: !isVisible,
      child: TickerMode(
        enabled: isVisible,
        child: IgnorePointer(
          ignoring: !isCurrent,
          child: AnimatedBuilder(
            animation: _tabController,
            child: _visitedTabs[index]
                ? _bodyPages[index]
                : const SizedBox.shrink(),
            builder: (context, child) {
              final m = _tabMotion.value;
              double fx = 0.0;
              double fy = 0.0;
              double scale = 1.0;
              double opacity = 1.0;
              if (_outgoingPageIndex != null) {
                switch (style) {
                  case TabTransitionStyle.sharedAxis:
                    if (isCurrent) {
                      fx = (1.0 - m) * 0.10 * _tabSlideDirection;
                      scale = 0.988 + 0.012 * m;
                      opacity = _tabEnterOpacity.value;
                    } else if (isOutgoing) {
                      fx = -m * 0.08 * _tabSlideDirection;
                      scale = 1.0 - 0.012 * m;
                      opacity = 1.0 - _tabExitOpacity.value;
                    }
                  case TabTransitionStyle.verticalLift:
                    if (isCurrent) {
                      fy = (1.0 - m) * 0.032;
                      opacity = _tabEnterOpacity.value;
                    } else if (isOutgoing) {
                      opacity = 1.0 - _tabExitOpacity.value;
                    }
                  case TabTransitionStyle.fadeThrough:
                    if (isCurrent) {
                      scale = 0.945 + 0.055 * m;
                      opacity = _tabEnterOpacity.value;
                    } else if (isOutgoing) {
                      opacity = 1.0 - _tabExitOpacity.value;
                    }
                  case TabTransitionStyle.instant:
                  case TabTransitionStyle.swipe:
                    break;
                }
              }
              return FractionalTranslation(
                translation: Offset(fx, fy),
                child: Transform.scale(
                  scale: scale,
                  alignment: Alignment.center,
                  child: Opacity(opacity: opacity, child: child),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  void _selectTab(int index, TabTransitionStyle style) {
    if (index == _selectedPageIndex) return;
    HapticFeedback.selectionClick();
    final previous = _selectedPageIndex;
    final direction = index > previous ? 1 : -1;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    if (style == TabTransitionStyle.swipe && !reduceMotion) {
      final controller = _pageController;
      setState(() {
        _tabSlideDirection = direction;
        _outgoingPageIndex = null;
        _visitedTabs[index] = true;
        _selectedPageIndex = index;
      });
      if (controller != null && controller.hasClients) {
        _programmaticPageMove = true;
        // 跨多格跳转（如首页→我的）先瞬跳到相邻页再平滑滑入，避免闪过中间页
        if ((index - previous).abs() > 1) {
          controller.jumpToPage(index - direction);
        }
        controller
            .animateToPage(
              index,
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeInOutCubicEmphasized,
            )
            .whenComplete(() => _programmaticPageMove = false);
      }
      return;
    }

    final instant = reduceMotion || style == TabTransitionStyle.instant;
    _tabController.duration = switch (style) {
      TabTransitionStyle.verticalLift => const Duration(milliseconds: 220),
      TabTransitionStyle.fadeThrough => const Duration(milliseconds: 260),
      _ => const Duration(milliseconds: 280),
    };
    setState(() {
      _tabSlideDirection = direction;
      _outgoingPageIndex = instant ? null : previous;
      _visitedTabs[index] = true;
      _selectedPageIndex = index;
    });
    if (instant) {
      _tabController.value = 1.0;
    } else {
      _tabController.forward(from: 0.0);
    }
  }
}

/// 为「手势横划」模式下的每个 Tab 页面保活滚动位置与 BLoC 状态，无需侵入业务页代码。
class _KeepAliveTabSlot extends StatefulWidget {
  final Widget child;

  const _KeepAliveTabSlot({super.key, required this.child});

  @override
  State<_KeepAliveTabSlot> createState() => _KeepAliveTabSlotState();
}

class _KeepAliveTabSlotState extends State<_KeepAliveTabSlot>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// 紧致空间弹簧 / 1:1 随指联动滑块底栏：
/// 手势横划模式下胶囊 1:1 实时跟随手指跨越中间 `+` 键，非划页模式下以 M3 Expressive 弹簧滑行。
class _FluidBottomNavBar extends StatefulWidget {
  final int selectedPageIndex;
  final ValueNotifier<double?>? swipePageListenable;
  final bool isDark;
  final bool hasWallpaper;
  final double navAlpha;
  final AppPalette palette;
  final ColorScheme scheme;
  final bool isAddSheetOpen;
  final ValueChanged<int> onSelectTab;
  final VoidCallback onCenterAddPressed;

  const _FluidBottomNavBar({
    required this.selectedPageIndex,
    required this.swipePageListenable,
    required this.isDark,
    required this.hasWallpaper,
    required this.navAlpha,
    required this.palette,
    required this.scheme,
    required this.isAddSheetOpen,
    required this.onSelectTab,
    required this.onCenterAddPressed,
  });

  @override
  State<_FluidBottomNavBar> createState() => _FluidBottomNavBarState();
}

class _FluidBottomNavBarState extends State<_FluidBottomNavBar>
    with SingleTickerProviderStateMixin {
  // Material 3 Expressive 空间弹簧参数（stiffness 520, dampingRatio 0.84）：
  // 灵动跟手带极轻磁吸落位感，零反复震荡抽动
  static final _glideSpring = SpringDescription.withDampingRatio(
    mass: 1.0,
    stiffness: 520.0,
    ratio: 0.84,
  );

  late final AnimationController _slotController;

  double _slotForPage(double page) {
    final p = page.clamp(0.0, 3.0);
    if (p <= 1.0) return p;
    if (p <= 2.0) return 1.0 + (p - 1.0) * 2.0; // 平滑跨越中间 + 键
    return p + 1.0;
  }

  @override
  void initState() {
    super.initState();
    _slotController = AnimationController.unbounded(
      vsync: this,
      value: _slotForPage(widget.selectedPageIndex.toDouble()),
    );
  }

  @override
  void didUpdateWidget(covariant _FluidBottomNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedPageIndex != widget.selectedPageIndex) {
      final target = _slotForPage(widget.selectedPageIndex.toDouble());
      if (MediaQuery.disableAnimationsOf(context)) {
        _slotController.value = target;
      } else {
        _slotController.animateWith(
          SpringSimulation(
            _glideSpring,
            _slotController.value,
            target,
            _slotController.velocity,
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    _slotController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final hasWallpaper = widget.hasWallpaper;
    final palette = widget.palette;
    final scheme = widget.scheme;
    final swipeListenable = widget.swipePageListenable;
    final indicatorListenable = swipeListenable != null
        ? Listenable.merge([_slotController, swipeListenable])
        : _slotController;

    return Container(
      decoration: BoxDecoration(
        color: isDark
            ? const Color(0xFF151918).withValues(alpha: widget.navAlpha)
            : Colors.white.withValues(alpha: widget.navAlpha),
        border: Border(
          top: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: hasWallpaper ? 0.14 : 0.08)
                : (hasWallpaper
                    ? Colors.white.withValues(alpha: 0.65)
                    : palette.border.withValues(alpha: 0.8)),
            width: 0.7,
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 60,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final slotWidth = constraints.maxWidth / 5.0;
              final pillWidth = (slotWidth - 14.0).clamp(44.0, 68.0);
              const pillHeight = 36.0;
              const dotWidth = 18.0;
              return Stack(
                children: [
                  // 底层空间弹簧 / 1:1 随指联动滑块胶囊与底部指示短条
                  IgnorePointer(
                    child: AnimatedBuilder(
                      animation: indicatorListenable,
                      builder: (context, _) {
                        final swipePage = swipeListenable?.value;
                        final visualSlot = swipePage != null
                            ? _slotForPage(swipePage)
                            : _slotController.value;
                        final centerX = (visualSlot + 0.5) * slotWidth;
                        return Stack(
                          children: [
                            Positioned(
                              left: centerX - pillWidth / 2.0,
                              top: (60.0 - pillHeight) / 2.0 - 1.5,
                              width: pillWidth,
                              height: pillHeight,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(14),
                                  color: scheme.primary.withValues(
                                    alpha: isDark ? 0.17 : 0.11,
                                  ),
                                ),
                              ),
                            ),
                            Positioned(
                              left: centerX - dotWidth / 2.0,
                              bottom: 5.5,
                              width: dotWidth,
                              height: 3.0,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(2),
                                  color: scheme.primary.withValues(alpha: 0.90),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                  Row(
                    children: [
                      _TextNavTab(
                        label: '首页',
                        selected: widget.selectedPageIndex == 0,
                        palette: palette,
                        scheme: scheme,
                        onTap: () => widget.onSelectTab(0),
                      ),
                      _TextNavTab(
                        label: '进展',
                        selected: widget.selectedPageIndex == 1,
                        palette: palette,
                        scheme: scheme,
                        onTap: () => widget.onSelectTab(1),
                      ),
                      Expanded(
                        child: Center(
                          child: _SpringCenterAddButton(
                            isDark: isDark,
                            scheme: scheme,
                            isOpen: widget.isAddSheetOpen,
                            onTap: widget.onCenterAddPressed,
                          ),
                        ),
                      ),
                      _TextNavTab(
                        label: '日用',
                        selected: widget.selectedPageIndex == 2,
                        palette: palette,
                        scheme: scheme,
                        onTap: () => widget.onSelectTab(2),
                      ),
                      ValueListenableBuilder<AppUpdateCheckResult?>(
                        valueListenable: AppUpdateService.latestAvailable,
                        builder: (context, updateResult, _) {
                          return _TextNavTab(
                            label: '我的',
                            selected: widget.selectedPageIndex == 3,
                            palette: palette,
                            scheme: scheme,
                            showRedDot: updateResult?.hasUpdate == true,
                            onTap: () => widget.onSelectTab(3),
                          );
                        },
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 中间绿色 `+` 按钮：利落紧致按压缩放 + 打开弹窗时干脆旋转 45°。
class _SpringCenterAddButton extends StatefulWidget {
  final bool isDark;
  final ColorScheme scheme;
  final bool isOpen;
  final VoidCallback onTap;

  const _SpringCenterAddButton({
    required this.isDark,
    required this.scheme,
    required this.isOpen,
    required this.onTap,
  });

  @override
  State<_SpringCenterAddButton> createState() => _SpringCenterAddButtonState();
}

class _SpringCenterAddButtonState extends State<_SpringCenterAddButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final scheme = widget.scheme;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return AnimatedScale(
      scale: _pressed ? 0.92 : 1.0,
      duration: reduceMotion
          ? Duration.zero
          : Duration(milliseconds: _pressed ? 70 : 140),
      curve: const Cubic(0.16, 1.0, 0.3, 1.0),
      child: Container(
        width: 52,
        height: 38,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(13),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              scheme.primary,
              Color.lerp(scheme.primary, const Color(0xFF34D08A), 0.35)!,
            ],
          ),
          border: Border.all(
            color: Colors.white.withValues(alpha: isDark ? 0.22 : 0.45),
            width: 0.8,
          ),
          boxShadow: [
            BoxShadow(
              color: scheme.primary
                  .withValues(alpha: widget.isOpen ? 0.44 : 0.30),
              blurRadius: widget.isOpen ? 16 : 12,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(13),
          child: InkWell(
            borderRadius: BorderRadius.circular(13),
            onHighlightChanged: (v) {
              if (_pressed != v) setState(() => _pressed = v);
            },
            onTap: widget.onTap,
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(end: widget.isOpen ? math.pi / 4 : 0.0),
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              curve: const Cubic(0.16, 1.0, 0.3, 1.0),
              builder: (context, angle, icon) =>
                  Transform.rotate(angle: angle, child: icon),
              child: Icon(
                Icons.add_rounded,
                size: 26,
                color: isDark ? const Color(0xFF04221B) : Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TextNavTab extends StatefulWidget {
  final String label;
  final bool selected;
  final AppPalette palette;
  final ColorScheme scheme;
  final bool showRedDot;
  final VoidCallback onTap;

  const _TextNavTab({
    required this.label,
    required this.selected,
    required this.palette,
    required this.scheme,
    this.showRedDot = false,
    required this.onTap,
  });

  @override
  State<_TextNavTab> createState() => _TextNavTabState();
}

class _TextNavTabState extends State<_TextNavTab> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final baseStyle = Theme.of(context).textTheme.titleSmall ?? const TextStyle();
    final targetStyle = baseStyle.copyWith(
      fontSize: 15,
      fontWeight: widget.selected ? FontWeight.w800 : FontWeight.w500,
      color: widget.selected ? widget.scheme.primary : widget.palette.textMuted,
    );

    return Expanded(
      child: InkWell(
        onTap: widget.onTap,
        onHighlightChanged: (v) {
          if (_pressed != v) setState(() => _pressed = v);
        },
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: Center(
          child: AnimatedScale(
            scale: _pressed ? 0.94 : 1.0,
            duration: reduceMotion
                ? Duration.zero
                : Duration(milliseconds: _pressed ? 65 : 130),
            curve: Curves.easeOut,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Text(widget.label, style: targetStyle),
                if (widget.showRedDot)
                  Positioned(
                    right: -8,
                    top: -2,
                    child: Container(
                      width: 7,
                      height: 7,
                      decoration: const BoxDecoration(
                        color: Color(0xFFE5484D),
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
