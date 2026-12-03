import 'package:flutter/material.dart';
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

class _MainScreenState extends State<MainScreen> with WidgetsBindingObserver {
  int _selectedPageIndex = 0;
  bool _isDemoData = false;
  bool _checkingHealthRationale = false;
  final List<bool> _visitedTabs = [true, false, false, false];

  late List<Widget> _bodyPages;
  late List<PreferredSizeWidget> _appbarPages;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadConfigDrivenUi();
    _checkUpdateOnStartup();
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
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      elevation: 0,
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
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final wallpaper = context.watch<WallpaperProvider?>();
    final hasWallpaper = wallpaper != null && wallpaper.hasWallpaper;
    final navAlpha = hasWallpaper ? wallpaper.config.navOpacity : 0.96;
    return Scaffold(
      extendBody: true,
      appBar: _appbarPages[_selectedPageIndex],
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
                        palette.carbsColor.withValues(alpha: isDark ? 0.10 : 0.07),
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
                child: IndexedStack(
                  index: _selectedPageIndex,
                  children: [
                    for (var i = 0; i < _bodyPages.length; i++)
                      _visitedTabs[i] ? _bodyPages[i] : const SizedBox.shrink(),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      // 静态半透明磨砂底栏（零 BackdropFilter 逐帧回读，120Hz 滚动绝对丝滑）
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: isDark
              ? const Color(0xFF151918).withValues(alpha: navAlpha)
              : Colors.white.withValues(alpha: navAlpha),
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
            child: Row(
              children: [
                _TextNavTab(
                  label: '首页',
                  selected: _selectedPageIndex == 0,
                  palette: palette,
                  onTap: () => _selectTab(0),
                ),
                _TextNavTab(
                  label: '进展',
                  selected: _selectedPageIndex == 1,
                  palette: palette,
                  onTap: () => _selectTab(1),
                ),
                Expanded(
                  child: Center(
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
                            color: scheme.primary.withValues(alpha: 0.30),
                            blurRadius: 12,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: Material(
                        color: Colors.transparent,
                        borderRadius: BorderRadius.circular(13),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(13),
                          onTap: () => _onCenterAddPressed(context),
                          child: Icon(
                            Icons.add_rounded,
                            size: 26,
                            color: isDark ? const Color(0xFF04221B) : Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                _TextNavTab(
                  label: '日用',
                  selected: _selectedPageIndex == 2,
                  palette: palette,
                  onTap: () => _selectTab(2),
                ),
                ValueListenableBuilder<AppUpdateCheckResult?>(
                  valueListenable: AppUpdateService.latestAvailable,
                  builder: (context, updateResult, _) {
                    return _TextNavTab(
                      label: '我的',
                      selected: _selectedPageIndex == 3,
                      palette: palette,
                      showRedDot: updateResult?.hasUpdate == true,
                      onTap: () => _selectTab(3),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _selectTab(int index) {
    if (index == _selectedPageIndex) return;
    HapticFeedback.selectionClick();
    setState(() {
      _visitedTabs[index] = true;
      _selectedPageIndex = index;
    });
  }
}

class _TextNavTab extends StatelessWidget {
  final String label;
  final bool selected;
  final AppPalette palette;
  final bool showRedDot;
  final VoidCallback onTap;

  const _TextNavTab({
    required this.label,
    required this.selected,
    required this.palette,
    this.showRedDot = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Center(
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Text(
                label,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontSize: 15,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                      color: selected ? palette.textStrong : palette.textMuted,
                    ),
              ),
              if (showRedDot)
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
    );
  }
}
