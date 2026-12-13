import 'package:opennutritracker/core/utils/calc/day_boundary_calc.dart';
import 'package:auto_size_text/auto_size_text.dart';
import 'package:flutter/material.dart';
import 'package:opennutritracker/core/domain/entity/calories_profile_entity.dart';
import 'package:opennutritracker/core/domain/entity/config_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/tracked_day_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_gender_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/calc/dri_reference.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_nutriments_entity.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:opennutritracker/core/utils/safe_url_launcher.dart';

/// Daily micronutrient summary that aggregates the nutrients reporters keep
/// asking for — fibre, sodium, saturated fat, sugar, calcium, iron, potassium,
/// vitamin D, vitamin B12, and magnesium — across the day's intake list and
/// renders each as a "value / reference" row with a small progress bar.
///
/// The references are sensible DRIs for an average adult (FDA Daily Values
/// where applicable). Iron and magnesium are gender-aware because the gap
/// between female and male DRIs is large enough that a single number would
/// mislead one group or the other.
///
/// As a follow-up to #160 the panel now supports two extra dimensions:
///   * a Day / Week SegmentedButton toggle. "Week" computes a 7-day rolling
///     average (today + the previous 6 days) so the user can see whether a
///     single low-iron day was actually an outlier; references stay the
///     same. The previous days' intakes are fetched via [GetIntakeUsecase]
///     in [didChangeDependencies] and again whenever [selectedDay] changes.
///   * a per-nutrient show/hide map persisted on [ConfigEntity]. Defaults to
///     "everything visible"; the user can hide individual nutrients from
///     Settings → Nutrients (see [NutrientPanelKeys]).
///
/// Computation is on the fly from [intakes] (plus the fetched week window
/// when Week is selected). PR #314 added the per-meal micronutrient fields
/// on [MealNutrimentsDBO]; this widget simply sums them.
class DailyNutrientPanel extends StatefulWidget {
  final List<IntakeEntity> intakes;

  /// The day the panel is summarising. Used as the anchor for the weekly
  /// rolling average (today + the previous 6 days). Defaults to "today".
  final DateTime? selectedDay;

  /// Forwarded from the diary day view so the panel can prefer the user's
  /// per-nutrient goals (set in Settings → Nutrient goals, #173) over
  /// the published daily references. Null on days the user hasn't tracked
  /// yet — in which case the panel falls back to the default DRIs.
  final TrackedDayEntity? trackedDay;

  const DailyNutrientPanel({
    super.key,
    required this.intakes,
    this.selectedDay,
    this.trackedDay,
  });

  // ---- Default daily references (#173) ----------------------------------
  // Published DRIs / FDA Daily Values used when the user hasn't set their
  // own target in Settings → Nutrient goals. Iron and magnesium default
  // to a gender-aware value; the rest are gender-neutral.
  static const double defaultFibreRefG = 30.0;
  static const double defaultSaturatedFatRefG = 20.0;
  static const double defaultSugarRefG = 50.0;
  static const double defaultSodiumRefMg = 2300.0;
  static const double defaultCalciumRefMg = 1000.0;
  static const double defaultPotassiumRefMg = 3500.0;
  static const double defaultVitaminDRefUg = 15.0;
  static const double defaultVitaminB12RefUg = 2.4;
  static const double defaultMagnesiumRefMg = 355.0; // non-binary midpoint
  static const double defaultZincRefMg = 9.5; // non-binary midpoint (8/11)
  static const double defaultVitaminCRefMg = 82.5; // non-binary midpoint (75/90)

  /// Pure helpers that prefer the user's [TrackedDayEntity] per-nutrient
  /// goal when set, falling back to the published default otherwise.
  /// Public because the unit test suite asserts each one in isolation.
  static double resolveFibreReference(TrackedDayEntity? trackedDay) =>
      trackedDay?.fibreGoal ?? defaultFibreRefG;

  /// The reference used when the user has set no goal of their own: the
  /// IOM row for [user]'s age and gender (#245) when the table has one,
  /// else [fallback]. The panel and Settings -> Nutrient goals both read
  /// their defaults through here, so the two cannot disagree (#1365).
  static double defaultReferenceFor(
    String nutrientKey,
    UserEntity? user,
    double fallback, {
    DriStandard standard = DriStandard.iom,
  }) {
    if (user != null) {
      final dri = getReferenceFor(
        nutrient: nutrientKey,
        user: user,
        standard: standard,
      );
      if (dri != null) return dri.amount;
    }
    if (standard == DriStandard.cn2023) {
      return getChinaAdultDefaultReference(nutrientKey) ?? fallback;
    }
    return fallback;
  }

  static double resolveSatFatReference(TrackedDayEntity? trackedDay) =>
      trackedDay?.satFatGoal ?? defaultSaturatedFatRefG;

  static double resolveSugarsReference(TrackedDayEntity? trackedDay) =>
      trackedDay?.sugarsGoal ?? defaultSugarRefG;

  static double resolveSodiumReference(TrackedDayEntity? trackedDay) =>
      trackedDay?.sodiumGoal ?? defaultSodiumRefMg;

  static double resolveCalciumReference(TrackedDayEntity? trackedDay) =>
      trackedDay?.calciumGoal ?? defaultCalciumRefMg;

  /// Iron uses a gender-aware default that the caller supplies, since the
  /// female / male DRIs (18 vs 8 mg) are far enough apart that an averaged
  /// number would mislead one group.
  static double resolveIronReference(
    TrackedDayEntity? trackedDay,
    double genderDefault,
  ) =>
      trackedDay?.ironGoal ?? genderDefault;

  static double resolvePotassiumReference(TrackedDayEntity? trackedDay) =>
      trackedDay?.potassiumGoal ?? defaultPotassiumRefMg;

  static double resolveVitaminDReference(TrackedDayEntity? trackedDay) =>
      trackedDay?.vitaminDGoal ?? defaultVitaminDRefUg;

  static double resolveVitaminB12Reference(TrackedDayEntity? trackedDay) =>
      trackedDay?.vitaminB12Goal ?? defaultVitaminB12RefUg;

  static double resolveMagnesiumReference(TrackedDayEntity? trackedDay) =>
      trackedDay?.magnesiumGoal ?? defaultMagnesiumRefMg;

  static String? _cachedFallbackCustomSig;
  static ({
    Map<String, MealNutrimentsEntity> byCode,
    Map<String, MealNutrimentsEntity> byName,
  })? _cachedFallbackMaps;
  static String? _cachedActiveCustomSig;
  static ({
    Map<String, FoodLibraryItem> byCode,
    Map<String, FoodLibraryItem> byName,
  })? _cachedActiveMaps;

  static String _customFoodsSignature(List<FoodLibraryItem> customs) {
    if (customs.isEmpty) return '';
    final buf = StringBuffer();
    for (final item in customs) {
      buf
        ..write(item.id)
        ..write(':')
        ..write(item.name)
        ..write(':')
        ..write(item.hasAnyMicronutrient ? '1' : '0')
        ..write(':')
        ..write(item.micronutrients.length)
        ..write('|');
    }
    return buf.toString();
  }

  /// 构建全量食物库（用户自建 > 补给品 > 内置 3,493 条标准食物库）的微量元素回溯映射表，
  /// 供打卡页「今日营养素」与首页「今日饮食分析」共享复用，历史已记录的餐食也能自动补齐微量元素。
  static Future<
      ({
        Map<String, MealNutrimentsEntity> byCode,
        Map<String, MealNutrimentsEntity> byName,
      })> loadCustomFallbackMaps() async {
    try {
      // 1. 用户自建食物优先级最高
      final customs = await CnFoodDataSource.instance.getCustomFoods();
      final sig = _customFoodsSignature(customs);
      if (_cachedFallbackMaps != null && _cachedFallbackCustomSig == sig) {
        return _cachedFallbackMaps!;
      }

      // 2. 内置全量食物库（含中国食物成分表第6版钙/铁/锌/钾/镁/钠/纤维/维C + 维D/维B12）
      final builtIn = await CnFoodDataSource.instance.getBuiltInNutrientMaps();
      if (customs.isEmpty) {
        _cachedFallbackCustomSig = sig;
        _cachedFallbackMaps = builtIn;
        return builtIn;
      }

      final byCode = Map<String, MealNutrimentsEntity>.of(builtIn.byCode);
      final byName = Map<String, MealNutrimentsEntity>.of(builtIn.byName);
      for (final item in customs) {
        if (!item.hasAnyMicronutrient) continue;
        final nut = item.toMealEntity().nutriments;
        if (item.id.isNotEmpty) byCode[item.id] = nut;
        final key = item.name.trim().toLowerCase();
        if (key.isNotEmpty) byName[key] = nut;
      }
      final merged = (byCode: byCode, byName: byName);
      _cachedFallbackCustomSig = sig;
      _cachedFallbackMaps = merged;
      return merged;
    } catch (_) {
      return (
        byCode: const <String, MealNutrimentsEntity>{},
        byName: const <String, MealNutrimentsEntity>{},
      );
    }
  }

  /// 构建含补剂/活性成分（`FoodLibraryItem.micronutrients`）的条目映射表，
  /// 用于在「今日营养素」与「今日饮食分析」中汇总肌酸、Omega-3、咖啡因等非标准成分。
  static Future<
      ({
        Map<String, FoodLibraryItem> byCode,
        Map<String, FoodLibraryItem> byName,
      })> loadActiveIngredientMaps() async {
    try {
      final customs = await CnFoodDataSource.instance.getCustomFoods();
      final sig = _customFoodsSignature(customs);
      if (_cachedActiveMaps != null && _cachedActiveCustomSig == sig) {
        return _cachedActiveMaps!;
      }
      final maps = await CnFoodDataSource.instance.getActiveIngredientItemMaps();
      _cachedActiveCustomSig = sig;
      _cachedActiveMaps = maps;
      return maps;
    } catch (_) {
      return (
        byCode: const <String, FoodLibraryItem>{},
        byName: const <String, FoodLibraryItem>{},
      );
    }
  }

  @override
  State<DailyNutrientPanel> createState() => _DailyNutrientPanelState();
}

class _DailyNutrientPanelState extends State<DailyNutrientPanel> {
  _NutrientView _view = _NutrientView.day;
  DriStandard _standard = DriStandard.cn2023;
  // Collapsed by default — see the build method's note on visual weight.
  // Persists for the lifetime of the screen; revisiting the day view
  // resets it, which feels right given how secondary the detail is.
  bool _expanded = false;

  _PanelData? _baseData;
  bool _loadingBaseData = false;
  List<IntakeEntity>? _weekIntakes;
  String? _weekIntakesKey;
  int _weekGeneration = 0;
  String? _pendingWeek;
  bool _weekFailed = false;
  String _lastIntakesSignature = '';

  static String _signatureOf(List<IntakeEntity> list) {
    if (list.isEmpty) return '';
    final buf = StringBuffer();
    for (final i in list) {
      buf
        ..write(i.id)
        ..write(':')
        ..write(i.amount.toStringAsFixed(2))
        ..write('|');
    }
    return buf.toString();
  }

  String _currentWeekKey() {
    final anchor = widget.selectedDay ?? DayBoundaryCalc.currentLogicalDayLabel(
      _baseData?.dayStartOffsetHours ?? 0,
      _baseData?.dayStartOffsetMinutes ?? 0,
    );
    return '${anchor.year}-${anchor.month}-${anchor.day}|$_lastIntakesSignature';
  }

  @override
  void initState() {
    super.initState();
    _lastIntakesSignature = _signatureOf(widget.intakes);
  }

  @override
  void didUpdateWidget(covariant DailyNutrientPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 折叠态不触发任何 Hive 扫描或全量食物库加载，彻底消除进入打卡页和切日期时的主线程卡顿。
    final nextSig = _signatureOf(widget.intakes);
    final changed = nextSig != _lastIntakesSignature ||
        oldWidget.selectedDay != widget.selectedDay;
    if (!changed) return;
    _lastIntakesSignature = nextSig;
    ++_weekGeneration;
    _pendingWeek = null;
    _weekFailed = false;
    _weekIntakes = null;
    _weekIntakesKey = null;
    if (_expanded && _view == _NutrientView.week) {
      _ensureWeekIntakesLoaded();
    }
  }

  Future<void> _ensureBaseDataLoaded() async {
    if (_baseData != null || _loadingBaseData) return;
    _loadingBaseData = true;
    try {
      final data = await _loadBaseData();
      if (!mounted) return;
      setState(() => _baseData = data);
      if (_expanded && _view == _NutrientView.week) {
        _ensureWeekIntakesLoaded();
      }
    } finally {
      _loadingBaseData = false;
    }
  }

  Future<void> _ensureWeekIntakesLoaded() async {
    final targetKey = _currentWeekKey();
    if (_weekIntakesKey == targetKey && _weekIntakes != null) return;
    if (_pendingWeek == targetKey) return;
    final request = ++_weekGeneration;
    _pendingWeek = targetKey;
    _weekFailed = false;
    try {
      final config = await locator<GetConfigUsecase>().getConfig();
      if (!mounted || request != _weekGeneration) return;
      final offsetHours = config.dayStartOffsetHours;
      final offsetMinutes = config.dayStartOffsetMinutes;
      final anchor = widget.selectedDay ?? DayBoundaryCalc.currentLogicalDayLabel(
        offsetHours,
        offsetMinutes,
      );
      final fetched = await _fetchLastSevenDaysIntakes(
        anchor,
        dayStartOffsetHours: offsetHours,
        dayStartOffsetMinutes: offsetMinutes,
      );
      if (!mounted || request != _weekGeneration) return;
      setState(() {
        _weekIntakes = fetched;
        _weekIntakesKey = targetKey;
      });
    } catch (_) {
      if (mounted && request == _weekGeneration) {
        setState(() => _weekFailed = true);
      }
    } finally {
      if (request == _weekGeneration) _pendingWeek = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return _buildPanel(context, _baseData);
  }

  Future<_PanelData> _loadBaseData() async {
    UserEntity? user;
    try {
      user = await locator<GetUserUsecase>().getUserData();
    } catch (_) {
      user = null;
    }

    Map<String, bool> visibility = const <String, bool>{};
    int offsetHours = 0;
    int offsetMinutes = 0;
    try {
      final config = await locator<GetConfigUsecase>().getConfig();
      visibility = config.nutrientPanelVisibility;
      offsetHours = config.dayStartOffsetHours;
      offsetMinutes = config.dayStartOffsetMinutes;
    } catch (_) {}

    // 为历史已记录的自建食物/补剂补齐微量元素（旧版记录存入 Hive 时未写入 micronutrients）
    final fallbacks = await DailyNutrientPanel.loadCustomFallbackMaps();
    final activeItems = await DailyNutrientPanel.loadActiveIngredientMaps();

    return _PanelData(
      user: user,
      visibility: visibility,
      dayStartOffsetHours: offsetHours,
      dayStartOffsetMinutes: offsetMinutes,
      fallbackByCode: fallbacks.byCode,
      fallbackByName: fallbacks.byName,
      activeItemByCode: activeItems.byCode,
      activeItemByName: activeItems.byName,
    );
  }

  Future<List<IntakeEntity>> _fetchLastSevenDaysIntakes(
    DateTime anchor, {
    int dayStartOffsetHours = 0,
    int dayStartOffsetMinutes = 0,
  }) async {
    final getIntakeUsecase = locator<GetIntakeUsecase>();
    final futures = <Future<List<IntakeEntity>>>[];
    for (int dayOffset = 0; dayOffset < 7; dayOffset++) {
      final day = DateTime(anchor.year, anchor.month, anchor.day - dayOffset);
      futures.add(
        getIntakeUsecase.getBreakfastIntakeByDay(
          day,
          dayStartOffsetHours: dayStartOffsetHours,
          dayStartOffsetMinutes: dayStartOffsetMinutes,
        ),
      );
      futures.add(
        getIntakeUsecase.getLunchIntakeByDay(
          day,
          dayStartOffsetHours: dayStartOffsetHours,
          dayStartOffsetMinutes: dayStartOffsetMinutes,
        ),
      );
      futures.add(
        getIntakeUsecase.getDinnerIntakeByDay(
          day,
          dayStartOffsetHours: dayStartOffsetHours,
          dayStartOffsetMinutes: dayStartOffsetMinutes,
        ),
      );
      futures.add(
        getIntakeUsecase.getSnackIntakeByDay(
          day,
          dayStartOffsetHours: dayStartOffsetHours,
          dayStartOffsetMinutes: dayStartOffsetMinutes,
        ),
      );
    }
    final lists = await Future.wait(futures);
    return [for (final list in lists) ...list];
  }

  Widget _buildPanel(BuildContext context, _PanelData? data) {
    final s = S.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final textTheme = Theme.of(context).textTheme;

    // 折叠态跳过全部微量元素聚合、DRI 查表和 12 行进度条构建，
    // 确保打开打卡页与切换日期首帧零多余计算。
    final List<Widget> expandedChildren = _expanded
        ? _buildExpandedChildren(context, data, s, palette, textTheme)
        : const <Widget>[];

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Dimens.spacing16,
        Dimens.spacing8,
        Dimens.spacing16,
        Dimens.spacing4,
      ),
      child: AppCard(
        padding: const EdgeInsets.symmetric(horizontal: Dimens.spacing8),
        child: Material(
          type: MaterialType.transparency,
          child: Theme(
            // Strips the dividers ExpansionTile would otherwise draw above and
            // below itself — they fight with the calm card surface the panel
            // now sits inside.
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              shape: const RoundedRectangleBorder(borderRadius: Dimens.borderRadiusL),
              collapsedShape: const RoundedRectangleBorder(borderRadius: Dimens.borderRadiusL),
              tilePadding: const EdgeInsets.symmetric(horizontal: Dimens.spacing12),
              childrenPadding: const EdgeInsets.fromLTRB(
                Dimens.spacing12,
                0.0,
                Dimens.spacing12,
                Dimens.spacing16,
              ),
              title: Row(
                children: [
                  Expanded(
                    child: AutoSizeText(
                      s.diaryNutrientPanelTitle,
                      maxLines: 1,
                      minFontSize: 12,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  // Inline info icon. Tapping it pops the data-disclaimer
                  // dialog without expanding the panel — IconButton's own
                  // InkResponse consumes the pointer event, so the
                  // surrounding ExpansionTile doesn't toggle.
                  Semantics(
                    identifier: 'dri-panel-info',
                    child: IconButton(
                      tooltip: s.driPanelInfoTitle,
                      icon: Icon(
                        Icons.info_outline_rounded,
                        size: 22,
                        color: palette.textMuted,
                      ),
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(),
                      padding: const EdgeInsets.symmetric(horizontal: Dimens.spacing8),
                      onPressed: () => _showDataDisclaimer(context, s),
                    ),
                  ),
                ],
              ),
              initiallyExpanded: _expanded,
              onExpansionChanged: (open) {
                setState(() => _expanded = open);
                if (open) {
                  _ensureBaseDataLoaded();
                  if (_view == _NutrientView.week) {
                    _ensureWeekIntakesLoaded();
                  }
                }
              },
              children: expandedChildren,
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildExpandedChildren(
    BuildContext context,
    _PanelData? data,
    S s,
    AppPalette palette,
    TextTheme textTheme,
  ) {
    final user = data?.user;
    final visibility = data?.visibility ?? const <String, bool>{};
    // Pick the right source for totals. Daily view sums today's intakes;
    // weekly view sums the seven-day window and then divides each total by
    // seven to get an average daily intake.
    final isWeekly = _view == _NutrientView.week;
    final controls = <Widget>[
      Row(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () {
              setState(() {
                _standard = _standard == DriStandard.cn2023
                    ? DriStandard.iom
                    : DriStandard.cn2023;
              });
            },
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 4,
              ),
              decoration: BoxDecoration(
                color: palette.surfaceMuted,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                _standard == DriStandard.cn2023
                    ? '中国 DRIs 2023 ▾'
                    : '美国 IOM ▾',
                style: textTheme.labelSmall?.copyWith(
                  color: palette.textStrong,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          const Spacer(),
          SegmentedButton<_NutrientView>(
            style: const ButtonStyle(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            showSelectedIcon: false,
            segments: <ButtonSegment<_NutrientView>>[
              ButtonSegment(
                value: _NutrientView.day,
                label: Text(s.nutrientPanelDayLabel),
              ),
              ButtonSegment(
                value: _NutrientView.week,
                label: Text(s.nutrientPanelWeekLabel),
              ),
            ],
            selected: <_NutrientView>{_view},
            onSelectionChanged: (selection) {
              final nextView = selection.first;
              setState(() => _view = nextView);
              if (nextView == _NutrientView.week) {
                _ensureWeekIntakesLoaded();
              }
            },
          ),
        ],
      ),
      const SizedBox(height: Dimens.spacing8),
    ];
    if (isWeekly && _weekIntakes == null) {
      return [
        ...controls,
        if (_weekFailed)
          Semantics(
            identifier: 'diary-week-retry',
            child: TextButton.icon(
              icon: const Icon(Icons.error_outline),
              label: Text(s.retryLabel),
              onPressed: () {
                setState(() => _weekFailed = false);
                _ensureWeekIntakesLoaded();
              },
            ),
          )
        else
          const LinearProgressIndicator(),
      ];
    }
    final source = isWeekly ? _weekIntakes! : widget.intakes;
    final totals = NutrientPanelTotals.fromIntakes(
      source,
      weekly: isWeekly,
      fallbackByCode: data?.fallbackByCode,
      fallbackByName: data?.fallbackByName,
      activeItemByCode: data?.activeItemByCode,
      activeItemByName: data?.activeItemByName,
    );
    final fiberG = totals.fiberG;
    final sodiumMg = totals.sodiumMg;
    final saturatedFatG = totals.saturatedFatG;
    final sugarG = totals.sugarG;
    final calciumMg = totals.calciumMg;
    final ironMg = totals.ironMg;
    final zincMg = totals.zincMg;
    final potassiumMg = totals.potassiumMg;
    final vitaminCMg = totals.vitaminCMg;
    final vitaminDMcg = totals.vitaminDMcg;
    final vitaminB12Mcg = totals.vitaminB12Mcg;
    final magnesiumMg = totals.magnesiumMg;

    final td = widget.trackedDay;
    double resolveWithDri(
      double? Function() trackedOverride,
      String nutrientKey,
      double fallback,
    ) {
      return trackedOverride() ??
          DailyNutrientPanel.defaultReferenceFor(
            nutrientKey,
            user,
            fallback,
            standard: _standard,
          );
    }

    final fiberRefG = resolveWithDri(
      () => td?.fibreGoal,
      NutrientPanelKeys.fiber,
      DailyNutrientPanel.defaultFibreRefG,
    );
    final sodiumRefMg = resolveWithDri(
      () => td?.sodiumGoal,
      NutrientPanelKeys.sodium,
      DailyNutrientPanel.defaultSodiumRefMg,
    );
    final saturatedFatRefG = DailyNutrientPanel.resolveSatFatReference(td);
    final sugarRefG = DailyNutrientPanel.resolveSugarsReference(td);
    final calciumRefMg = resolveWithDri(
      () => td?.calciumGoal,
      NutrientPanelKeys.calcium,
      DailyNutrientPanel.defaultCalciumRefMg,
    );
    final ironRefMg = resolveWithDri(
      () => td?.ironGoal,
      NutrientPanelKeys.iron,
      _ironRefForUser(user),
    );
    final potassiumRefMg = resolveWithDri(
      () => td?.potassiumGoal,
      NutrientPanelKeys.potassium,
      DailyNutrientPanel.defaultPotassiumRefMg,
    );
    final vitaminDRefMcg = resolveWithDri(
      () => td?.vitaminDGoal,
      NutrientPanelKeys.vitaminD,
      DailyNutrientPanel.defaultVitaminDRefUg,
    );
    final vitaminB12RefMcg = resolveWithDri(
      () => td?.vitaminB12Goal,
      NutrientPanelKeys.vitaminB12,
      DailyNutrientPanel.defaultVitaminB12RefUg,
    );
    final magnesiumRefMg = resolveWithDri(
      () => td?.magnesiumGoal,
      NutrientPanelKeys.magnesium,
      _magnesiumRefForUser(user),
    );
    final zincRefMg = DailyNutrientPanel.defaultReferenceFor(
      NutrientPanelKeys.zinc,
      user,
      _zincRefForUser(user),
      standard: _standard,
    );
    final vitaminCRefMg = DailyNutrientPanel.defaultReferenceFor(
      NutrientPanelKeys.vitaminC,
      user,
      _vitaminCRefForUser(user),
      standard: _standard,
    );

    final rowGroups = <({String title, List<_PanelRow> rows})>[
      (
        title: '基础与控量',
        rows: [
          _PanelRow(
            key: NutrientPanelKeys.fiber,
            label: s.fiberLabel,
            value: fiberG,
            reference: fiberRefG,
            unit: 'g',
            excessMatters: false,
          ),
          _PanelRow(
            key: NutrientPanelKeys.sodium,
            label: s.sodiumLabel,
            value: sodiumMg,
            reference: sodiumRefMg,
            unit: 'mg',
            excessMatters: true,
          ),
          _PanelRow(
            key: NutrientPanelKeys.saturatedFat,
            label: s.saturatedFatLabel,
            value: saturatedFatG,
            reference: saturatedFatRefG,
            unit: 'g',
            excessMatters: true,
          ),
          _PanelRow(
            key: NutrientPanelKeys.sugar,
            label: s.sugarLabel,
            value: sugarG,
            reference: sugarRefG,
            unit: 'g',
            excessMatters: true,
          ),
        ],
      ),
      (
        title: '矿物质',
        rows: [
          _PanelRow(
            key: NutrientPanelKeys.calcium,
            label: s.calciumLabel,
            value: calciumMg,
            reference: calciumRefMg,
            unit: 'mg',
            excessMatters: false,
          ),
          _PanelRow(
            key: NutrientPanelKeys.iron,
            label: s.ironLabel,
            value: ironMg,
            reference: ironRefMg,
            unit: 'mg',
            excessMatters: false,
          ),
          _PanelRow(
            key: NutrientPanelKeys.zinc,
            label: s.zincLabel,
            value: zincMg,
            reference: zincRefMg,
            unit: 'mg',
            excessMatters: false,
          ),
          _PanelRow(
            key: NutrientPanelKeys.potassium,
            label: s.potassiumLabel,
            value: potassiumMg,
            reference: potassiumRefMg,
            unit: 'mg',
            excessMatters: false,
          ),
          _PanelRow(
            key: NutrientPanelKeys.magnesium,
            label: s.magnesiumLabel,
            value: magnesiumMg,
            reference: magnesiumRefMg,
            unit: 'mg',
            excessMatters: false,
          ),
        ],
      ),
      (
        title: '维生素',
        rows: [
          _PanelRow(
            key: NutrientPanelKeys.vitaminC,
            label: s.vitaminCLabel,
            value: vitaminCMg,
            reference: vitaminCRefMg,
            unit: 'mg',
            excessMatters: false,
          ),
          _PanelRow(
            key: NutrientPanelKeys.vitaminD,
            label: s.vitaminDLabel,
            value: vitaminDMcg,
            reference: vitaminDRefMcg,
            unit: 'µg',
            excessMatters: false,
          ),
          _PanelRow(
            key: NutrientPanelKeys.vitaminB12,
            label: s.vitaminB12Label,
            value: vitaminB12Mcg,
            reference: vitaminB12RefMcg,
            unit: 'µg',
            excessMatters: false,
          ),
        ],
      ),
    ];

    final groupedWidgets = <Widget>[];
    for (final group in rowGroups) {
      final groupVisible = group.rows
          .where((row) => visibility[row.key] ?? true)
          .map(
            (row) => _NutrientRow(
              label: row.label,
              value: row.value,
              reference: row.reference,
              upperLimit: getUpperLimitFor(row.key, standard: _standard),
              unit: row.unit,
              excessMatters: row.excessMatters,
              coveredMeals: totals.coveredMealCountByKey[row.key] ?? 0,
              totalMeals: totals.totalMealCount,
              contributors:
                  totals.contributorsByKey[row.key] ?? const <NutrientContributor>[],
            ),
          )
          .toList();
      if (groupVisible.isEmpty) continue;
      if (groupedWidgets.isNotEmpty) {
        groupedWidgets.add(const SizedBox(height: Dimens.spacing8));
      }
      groupedWidgets.add(
        _NutrientSectionHeader(title: group.title, palette: palette),
      );
      groupedWidgets.addAll(groupVisible);
    }

    if (totals.activeSupplements.isNotEmpty) {
      if (groupedWidgets.isNotEmpty) {
        groupedWidgets.add(const SizedBox(height: Dimens.spacing8));
      }
      groupedWidgets.add(
        _NutrientSectionHeader(title: '补剂与活性成分', palette: palette),
      );
      for (final sup in totals.activeSupplements) {
        if (sup.reference != null && sup.reference! > 0) {
          groupedWidgets.add(
            _NutrientRow(
              label: sup.name,
              value: sup.amount,
              reference: sup.reference!,
              unit: sup.unit,
              excessMatters: sup.isLimit,
              contributors: sup.contributors,
            ),
          );
        } else {
          groupedWidgets.add(
            _ActiveSupplementRow(item: sup, palette: palette),
          );
        }
      }
    }

    return [
      ...controls,
      if (groupedWidgets.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Dimens.spacing4),
          child: Text(
            s.nutrientPanelAllHiddenLabel,
            style: textTheme.bodySmall?.copyWith(color: palette.textMuted),
          ),
        )
      else
        ...groupedWidgets,
    ];
  }

  void _showDataDisclaimer(BuildContext context, S s) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          icon: const Icon(Icons.info_outline),
          title: Text(s.driPanelInfoTitle),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(s.driPanelInfoBody),
                const SizedBox(height: 12.0),
                Text(s.diaryNutrientPanelDataDisclaimer),
                const SizedBox(height: 16.0),
                Semantics(
                  identifier: 'dri-panel-info-link',
                  child: InkWell(
                    // Best-effort link launch: silently no-ops if the platform
                    // cannot open the URL, which is friendlier than throwing
                    // in front of the user.
                    onTap: () => tryLaunchExternalUrl(driSourceUrl),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4.0),
                      child: Text(
                        s.driPanelInfoLinkLabel,
                        style:
                            Theme.of(dialogContext).textTheme.bodyMedium?.copyWith(
                                  color: Theme.of(dialogContext)
                                      .colorScheme
                                      .primary,
                                  decoration: TextDecoration.underline,
                                ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(s.dialogOKLabel),
            ),
          ],
        );
      },
    );
  }

  // Gender-aware defaults for the two nutrients where female / male DRIs
  // disagree substantively. Non-binary users route through their chosen
  // [CaloriesProfileEntity] just like the calorie calculation does
  // (see [TDEECalc.getTDEEKcalIOM2005]): Estrogen-typical → female value,
  // Testosterone-typical → male value, Averaged (default) → midpoint.
  // This keeps a single source of truth for what "non-binary → which
  // reference" means across the app, rather than the nutrient panel
  // silently disagreeing with the calorie panel a few sections above.
  static double _ironRefForUser(UserEntity? user) {
    const female = 18.0;
    const male = 8.0;
    const averaged = 14.0;
    return _dispatchGenderReference(
      user,
      female: female,
      male: male,
      averaged: averaged,
    );
  }

  static double _magnesiumRefForUser(UserEntity? user) {
    const female = 310.0;
    const male = 400.0;
    const averaged = 355.0;
    return _dispatchGenderReference(
      user,
      female: female,
      male: male,
      averaged: averaged,
    );
  }

  static double _zincRefForUser(UserEntity? user) {
    const female = 8.0;
    const male = 11.0;
    const averaged = 9.5;
    return _dispatchGenderReference(
      user,
      female: female,
      male: male,
      averaged: averaged,
    );
  }

  static double _vitaminCRefForUser(UserEntity? user) {
    const female = 75.0;
    const male = 90.0;
    const averaged = 82.5;
    return _dispatchGenderReference(
      user,
      female: female,
      male: male,
      averaged: averaged,
    );
  }

  static double _dispatchGenderReference(
    UserEntity? user, {
    required double female,
    required double male,
    required double averaged,
  }) {
    if (user == null) return averaged;
    switch (user.gender) {
      case UserGenderEntity.female:
        return female;
      case UserGenderEntity.male:
        return male;
      case UserGenderEntity.nonBinary:
        switch (user.caloriesProfile ?? CaloriesProfileEntity.averaged) {
          case CaloriesProfileEntity.averaged:
            return averaged;
          case CaloriesProfileEntity.estrogenTypical:
            return female;
          case CaloriesProfileEntity.testosteroneTypical:
            return male;
        }
    }
  }
}

enum _NutrientView { day, week }

/// 某项微量元素的单食物贡献明细（按食物名聚合后的贡献量）。
class NutrientContributor {
  final String name;
  final double amount;

  const NutrientContributor({required this.name, required this.amount});
}

/// 补剂/活性成分聚合汇总项（如肌酸、Omega-3、咖啡因、BCAA、EPA/DHA 等）。
class SupplementActiveTotal {
  final String name;
  final double amount;
  final String unit;
  final double? reference;
  final bool isLimit;
  final List<NutrientContributor> contributors;

  const SupplementActiveTotal({
    required this.name,
    required this.amount,
    required this.unit,
    this.reference,
    this.isLimit = false,
    this.contributors = const [],
  });
}

/// Pure-function helper that aggregates a list of intakes into per-nutrient
/// totals. Pulled out of the widget so unit tests can exercise it directly
/// without spinning up a Flutter binding. `weekly: true` divides every total
/// by 7 to convert a seven-day window into an average daily intake.
class NutrientPanelTotals {
  final double fiberG;
  final double sodiumMg;
  final double saturatedFatG;
  final double sugarG;
  final double calciumMg;
  final double ironMg;
  final double zincMg;
  final double potassiumMg;
  final double vitaminCMg;
  final double vitaminDMcg;
  final double vitaminB12Mcg;
  final double magnesiumMg;
  final int annotatedMealCount;
  final int totalMealCount;
  final Map<String, int> coveredMealCountByKey;
  final Map<String, List<NutrientContributor>> contributorsByKey;
  final List<SupplementActiveTotal> activeSupplements;

  const NutrientPanelTotals({
    required this.fiberG,
    required this.sodiumMg,
    required this.saturatedFatG,
    required this.sugarG,
    required this.calciumMg,
    required this.ironMg,
    this.zincMg = 0.0,
    required this.potassiumMg,
    this.vitaminCMg = 0.0,
    required this.vitaminDMcg,
    required this.vitaminB12Mcg,
    required this.magnesiumMg,
    this.annotatedMealCount = 0,
    this.totalMealCount = 0,
    this.coveredMealCountByKey = const {},
    this.contributorsByKey = const {},
    this.activeSupplements = const [],
  });

  static final _microParenPattern = RegExp(r'[（(\[【].*?[）)\]】]');

  /// 判断补剂 `micronutrients` 的键是否已映射到标准 12 项膳食营养素，避免重复统计。
  /// 会先去掉括号里的来源说明（如「维生素D3（来源于胆钙化醇）」→「维生素d3」），防止误判。
  static bool _isStandardNutrientKey(String rawKey) {
    final stripped = rawKey.replaceAll(_microParenPattern, '').trim();
    final target = stripped.isNotEmpty ? stripped : rawKey.trim();
    final k = target.toLowerCase().replaceAll(RegExp(r'\s+'), '');
    if (k.isEmpty) return false;
    const exactSymbols = {'na', 'k', 'mg', 'ca', 'fe', 'zn'};
    if (exactSymbols.contains(k)) return true;
    const excludeCompounds = ['胆钙化醇', '麦角钙化醇', '泛酸钙'];
    final isExcludedCalcium = excludeCompounds.any((ex) => k.contains(ex));
    const exactOrContains = [
      '钠',
      'sodium',
      '钾',
      'potassium',
      '镁',
      'magnesium',
      '钙',
      'calcium',
      '铁',
      'iron',
      '锌',
      'zinc',
      '维c',
      '维生素c',
      'vc',
      'vitaminc',
      '维d',
      '维生素d',
      'vd',
      'vitamind',
      '维b12',
      '维生素b12',
      'vb12',
      'b12',
      'vitaminb12',
    ];
    for (final kw in exactOrContains) {
      if (isExcludedCalcium && (kw == '钙' || kw == 'calcium')) continue;
      if (k == kw || k.contains(kw)) return true;
    }
    return false;
  }

  /// 常见补剂活性成分规范名与参考剂量（目标值或安全上限）。
  static ({String canonical, String? preferredUnit, double? ref, bool isLimit})
      _canonicalActiveMeta(String rawKey) {
    final trimmed = rawKey.trim();
    final lower = trimmed.toLowerCase().replaceAll(RegExp(r'[\s\-_]+'), '');
    if (lower.contains('肌酸') || lower.contains('creatine')) {
      return (canonical: '肌酸', preferredUnit: 'g', ref: 5.0, isLimit: false);
    }
    if (lower.contains('omega3') || lower.contains('欧米伽3')) {
      return (
        canonical: 'Omega-3',
        preferredUnit: 'mg',
        ref: 1000.0,
        isLimit: false,
      );
    }
    if (lower.contains('咖啡因') || lower.contains('caffeine')) {
      return (
        canonical: '咖啡因',
        preferredUnit: 'mg',
        ref: 400.0,
        isLimit: true,
      );
    }
    if (lower == 'epa') {
      return (canonical: 'EPA', preferredUnit: 'mg', ref: null, isLimit: false);
    }
    if (lower == 'dha') {
      return (canonical: 'DHA', preferredUnit: 'mg', ref: null, isLimit: false);
    }
    if (lower == 'bcaa' || lower.contains('支链氨基酸')) {
      return (canonical: 'BCAA', preferredUnit: 'g', ref: null, isLimit: false);
    }
    return (canonical: trimmed, preferredUnit: null, ref: null, isLimit: false);
  }

  static double? _convertUnit(double value, String fromUnit, String toUnit) {
    final f = fromUnit.trim().toLowerCase();
    final t = toUnit.trim().toLowerCase();
    if (f == t || f.isEmpty || t.isEmpty) return value;
    double? toMg(double v, String u) {
      if (u == 'g' || u == '克') return v * 1000.0;
      if (u == 'mg' || u == '毫克') return v;
      if (u == 'ug' || u == 'µg' || u == 'μg' || u == 'mcg' || u == '微克') {
        return v / 1000.0;
      }
      return null;
    }

    final mg = toMg(value, f);
    if (mg == null) return null;
    if (t == 'g' || t == '克') return mg / 1000.0;
    if (t == 'mg' || t == '毫克') return mg;
    if (t == 'ug' || t == 'µg' || t == 'μg' || t == 'mcg' || t == '微克') {
      return mg * 1000.0;
    }
    return null;
  }

  factory NutrientPanelTotals.fromIntakes(
    List<IntakeEntity> intakes, {
    bool weekly = false,
    Map<String, MealNutrimentsEntity>? fallbackByCode,
    Map<String, MealNutrimentsEntity>? fallbackByName,
    Map<String, FoodLibraryItem>? activeItemByCode,
    Map<String, FoodLibraryItem>? activeItemByName,
  }) {
    final divisor = weekly ? 7.0 : 1.0;

    MealNutrimentsEntity? resolveFallback(IntakeEntity intake) {
      final code = intake.meal.code;
      if (code != null && fallbackByCode != null) {
        final hit = fallbackByCode[code];
        if (hit != null) return hit;
      }
      final name = intake.meal.name?.trim().toLowerCase();
      if (name != null && name.isNotEmpty && fallbackByName != null) {
        return fallbackByName[name];
      }
      return null;
    }

    FoodLibraryItem? resolveActiveItem(IntakeEntity intake) {
      final code = intake.meal.code;
      if (code != null && activeItemByCode != null) {
        final hit = activeItemByCode[code];
        if (hit != null) return hit;
      }
      final name = intake.meal.name?.trim().toLowerCase();
      if (name != null && name.isNotEmpty && activeItemByName != null) {
        return activeItemByName[name];
      }
      return null;
    }

    final contributorsByKey = <String, List<NutrientContributor>>{};
    final coveredMealCountByKey = <String, int>{};

    double sumWithContributors(
      String key,
      double? Function(IntakeEntity intake, MealNutrimentsEntity? fb) pickPer100,
    ) {
      double total = 0;
      int covered = 0;
      final byFood = <String, double>{};
      for (final intake in intakes) {
        final per100 = pickPer100(intake, resolveFallback(intake));
        if (per100 == null) continue;
        covered++;
        if (per100 <= 0) continue;
        final contribution = intake.amount * per100 / 100.0;
        if (contribution <= 0) continue;
        total += contribution;
        final foodName = (intake.meal.name?.trim().isNotEmpty == true)
            ? intake.meal.name!.trim()
            : '未知食物';
        byFood[foodName] = (byFood[foodName] ?? 0) + contribution;
      }
      coveredMealCountByKey[key] = covered;
      if (byFood.isNotEmpty) {
        final sorted = byFood.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));
        contributorsByKey[key] = sorted
            .take(5)
            .map(
              (e) => NutrientContributor(
                name: e.key,
                amount: e.value / divisor,
              ),
            )
            .toList(growable: false);
      }
      return total / divisor;
    }

    double? pickField(
      IntakeEntity intake,
      MealNutrimentsEntity? fb,
      double? Function(MealNutrimentsEntity n) pick,
    ) {
      final direct = pick(intake.meal.nutriments);
      final fbVal = fb != null ? pick(fb) : null;
      // 用户自建食物/补剂以食物库最新定义为准，修复旧版误解析或编辑自建补剂后历史记录同步生效
      final isUserCustom =
          intake.meal.code != null && intake.meal.code!.startsWith('user_food_');
      if (isUserCustom && fbVal != null && fbVal > 0) {
        return fbVal;
      }
      if (direct != null && direct > 0) return direct;
      return fbVal ?? direct;
    }

    double? pickSodiumMg(IntakeEntity intake, MealNutrimentsEntity? fb) {
      final direct = intake.meal.nutriments.sodium100;
      final fbVal = fb?.sodium100;
      final isUserCustom =
          intake.meal.code != null && intake.meal.code!.startsWith('user_food_');
      if (isUserCustom && fbVal != null && fbVal > 0) {
        return fbVal;
      }
      // 仅当食物库当前标准值与历史记录恰好相差约 1000 倍（旧版曾误将 mg 除以 1000 存入）时，
      // 才采用食物库当前 mg/100g 值纠正；严禁对橘子(0.8)、白米饭(3.8)等天然低钠食物盲目乘 1000。
      if (direct != null && fbVal != null && direct > 0 && fbVal > 0) {
        final ratio = fbVal / direct;
        if (ratio >= 900.0 && ratio <= 1100.0) {
          return fbVal;
        }
      }
      if (direct != null && direct > 0) return direct;
      return fbVal ?? direct;
    }

    // 汇总非标准补剂活性成分（肌酸、Omega-3、咖啡因、BCAA、EPA/DHA 等）
    final activeAcc = <String, ({
      String unit,
      double? ref,
      bool isLimit,
      double total,
      Map<String, double> byFood,
    })>{};
    int annotatedCount = 0;

    for (final intake in intakes) {
      final fb = resolveFallback(intake);
      final activeItem = resolveActiveItem(intake);
      final n = intake.meal.nutriments;
      final hasStandard = (n.fiber100 ?? fb?.fiber100 ?? 0) > 0 ||
          (n.sodium100 ?? fb?.sodium100 ?? 0) > 0 ||
          (n.saturatedFat100 ?? fb?.saturatedFat100 ?? 0) > 0 ||
          (n.sugars100 ?? fb?.sugars100 ?? 0) > 0 ||
          (n.calcium100 ?? fb?.calcium100 ?? 0) > 0 ||
          (n.iron100 ?? fb?.iron100 ?? 0) > 0 ||
          (n.zinc100 ?? fb?.zinc100 ?? 0) > 0 ||
          (n.potassium100 ?? fb?.potassium100 ?? 0) > 0 ||
          (n.magnesium100 ?? fb?.magnesium100 ?? 0) > 0 ||
          (n.vitaminC100 ?? fb?.vitaminC100 ?? 0) > 0 ||
          (n.vitaminD100 ?? fb?.vitaminD100 ?? 0) > 0 ||
          (n.vitaminB12100 ?? fb?.vitaminB12100 ?? 0) > 0;
      var hasActive = false;

      if (activeItem != null && activeItem.micronutrients.isNotEmpty) {
        final baseG = activeItem.effectiveMicroBaseGrams;
        final factor = baseG > 0 ? intake.amount / baseG : 1.0;
        final foodName = (intake.meal.name?.trim().isNotEmpty == true)
            ? intake.meal.name!.trim()
            : activeItem.name;
        for (final entry in activeItem.micronutrients.entries) {
          if (_isStandardNutrientKey(entry.key)) continue;
          final parsed = MicroDoseParser.parse(entry.value);
          if (parsed == null || parsed.value <= 0) continue;
          hasActive = true;
          final meta = _canonicalActiveMeta(entry.key);
          final existing = activeAcc[meta.canonical];
          final targetUnit =
              existing?.unit ?? meta.preferredUnit ?? parsed.unit;
          final converted =
              _convertUnit(parsed.value * factor, parsed.unit, targetUnit);
          if (converted == null || converted <= 0) continue;
          if (existing == null) {
            activeAcc[meta.canonical] = (
              unit: targetUnit,
              ref: meta.ref,
              isLimit: meta.isLimit,
              total: converted,
              byFood: {foodName: converted},
            );
          } else {
            existing.byFood[foodName] =
                (existing.byFood[foodName] ?? 0) + converted;
            activeAcc[meta.canonical] = (
              unit: existing.unit,
              ref: existing.ref,
              isLimit: existing.isLimit,
              total: existing.total + converted,
              byFood: existing.byFood,
            );
          }
        }
      }
      if (hasStandard || hasActive) {
        annotatedCount++;
      }
    }

    final activeSupplements = activeAcc.entries.map((e) {
      final sorted = e.value.byFood.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      return SupplementActiveTotal(
        name: e.key,
        amount: e.value.total / divisor,
        unit: e.value.unit,
        reference: e.value.ref,
        isLimit: e.value.isLimit,
        contributors: sorted
            .take(3)
            .map(
              (c) => NutrientContributor(
                name: c.key,
                amount: c.value / divisor,
              ),
            )
            .toList(growable: false),
      );
    }).toList()
      ..sort((a, b) {
        final aHasRef = a.reference != null ? 0 : 1;
        final bHasRef = b.reference != null ? 0 : 1;
        if (aHasRef != bHasRef) return aHasRef.compareTo(bHasRef);
        return a.name.compareTo(b.name);
      });

    return NutrientPanelTotals(
      fiberG: sumWithContributors(
        NutrientPanelKeys.fiber,
        (i, fb) => pickField(i, fb, (n) => n.fiber100),
      ),
      sodiumMg: sumWithContributors(NutrientPanelKeys.sodium, pickSodiumMg),
      saturatedFatG: sumWithContributors(
        NutrientPanelKeys.saturatedFat,
        (i, fb) => pickField(i, fb, (n) => n.saturatedFat100),
      ),
      sugarG: sumWithContributors(
        NutrientPanelKeys.sugar,
        (i, fb) => pickField(i, fb, (n) => n.sugars100),
      ),
      calciumMg: sumWithContributors(
        NutrientPanelKeys.calcium,
        (i, fb) => pickField(i, fb, (n) => n.calcium100),
      ),
      ironMg: sumWithContributors(
        NutrientPanelKeys.iron,
        (i, fb) => pickField(i, fb, (n) => n.iron100),
      ),
      zincMg: sumWithContributors(
        NutrientPanelKeys.zinc,
        (i, fb) => pickField(i, fb, (n) => n.zinc100),
      ),
      potassiumMg: sumWithContributors(
        NutrientPanelKeys.potassium,
        (i, fb) => pickField(i, fb, (n) => n.potassium100),
      ),
      vitaminCMg: sumWithContributors(
        NutrientPanelKeys.vitaminC,
        (i, fb) => pickField(i, fb, (n) => n.vitaminC100),
      ),
      vitaminDMcg: sumWithContributors(
        NutrientPanelKeys.vitaminD,
        (i, fb) => pickField(i, fb, (n) => n.vitaminD100),
      ),
      vitaminB12Mcg: sumWithContributors(
        NutrientPanelKeys.vitaminB12,
        (i, fb) => pickField(i, fb, (n) => n.vitaminB12100),
      ),
      magnesiumMg: sumWithContributors(
        NutrientPanelKeys.magnesium,
        (i, fb) => pickField(i, fb, (n) => n.magnesium100),
      ),
      annotatedMealCount: annotatedCount,
      totalMealCount: intakes.length,
      coveredMealCountByKey: coveredMealCountByKey,
      contributorsByKey: contributorsByKey,
      activeSupplements: activeSupplements,
    );
  }
}

/// Stable identifiers for the panel's nutrient rows. These are the keys the
/// per-nutrient visibility map uses on [ConfigEntity], so renaming any of
/// them is a backward-incompatible change: existing visibility overrides
/// would silently lose their associations.
class NutrientPanelKeys {
  NutrientPanelKeys._();

  static const String fiber = 'fiber';
  static const String sodium = 'sodium';
  static const String saturatedFat = 'saturated_fat';
  static const String sugar = 'sugar';
  static const String calcium = 'calcium';
  static const String iron = 'iron';
  static const String zinc = 'zinc';
  static const String potassium = 'potassium';
  static const String vitaminC = 'vitamin_c';
  static const String vitaminD = 'vitamin_d';
  static const String vitaminB12 = 'vitamin_b12';
  static const String magnesium = 'magnesium';

  static const List<String> all = <String>[
    fiber,
    sodium,
    saturatedFat,
    sugar,
    calcium,
    iron,
    zinc,
    potassium,
    vitaminC,
    vitaminD,
    vitaminB12,
    magnesium,
  ];
}

class _PanelData {
  final UserEntity? user;
  final Map<String, bool> visibility;
  final int dayStartOffsetHours;
  final int dayStartOffsetMinutes;
  final Map<String, MealNutrimentsEntity> fallbackByCode;
  final Map<String, MealNutrimentsEntity> fallbackByName;
  final Map<String, FoodLibraryItem> activeItemByCode;
  final Map<String, FoodLibraryItem> activeItemByName;

  _PanelData({
    required this.user,
    required this.visibility,
    this.dayStartOffsetHours = 0,
    this.dayStartOffsetMinutes = 0,
    this.fallbackByCode = const {},
    this.fallbackByName = const {},
    this.activeItemByCode = const {},
    this.activeItemByName = const {},
  });
}

class _NutrientSectionHeader extends StatelessWidget {
  final String title;
  final AppPalette palette;

  const _NutrientSectionHeader({
    required this.title,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: Dimens.spacing4, bottom: 2),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: palette.textMuted,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.3,
            ),
      ),
    );
  }
}

class _ActiveSupplementRow extends StatelessWidget {
  final SupplementActiveTotal item;
  final AppPalette palette;

  const _ActiveSupplementRow({
    required this.item,
    required this.palette,
  });

  String _fmt(double v) =>
      '${v.toStringAsFixed(v >= 10 ? 0 : (v >= 1 ? 1 : 2)).replaceFirst(RegExp(r'\.?0+$'), '')}${item.unit}';

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  item.name,
                  style: textTheme.bodyMedium?.copyWith(color: palette.textStrong),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: palette.surfaceMuted,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  _fmt(item.amount),
                  style: textTheme.bodySmall?.copyWith(
                    color: palette.textStrong,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          if (item.contributors.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              '来源：${item.contributors.map((c) => '${c.name} ${_fmt(c.amount)}').join(' · ')}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall?.copyWith(
                color: palette.textMuted,
                fontSize: 11.5,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PanelRow {
  final String key;
  final String label;
  final double value;
  final double reference;
  final String unit;
  final bool excessMatters;

  _PanelRow({
    required this.key,
    required this.label,
    required this.value,
    required this.reference,
    required this.unit,
    required this.excessMatters,
  });
}

class _NutrientRow extends StatelessWidget {
  final String label;
  final double value;
  final double reference;
  final double? upperLimit;
  final String unit;

  /// Whether going over the reference is a problem (sodium, saturated fat,
  /// sugar) versus simply not meeting a target (fibre, calcium, iron,
  /// potassium, vitamin D, vitamin B12, magnesium). Affects the colour the
  /// bar turns when the user goes over.
  final bool excessMatters;
  final int coveredMeals;
  final int totalMeals;
  final List<NutrientContributor> contributors;

  const _NutrientRow({
    required this.label,
    required this.value,
    required this.reference,
    this.upperLimit,
    required this.unit,
    required this.excessMatters,
    this.coveredMeals = 0,
    this.totalMeals = 0,
    this.contributors = const [],
  });

  String _formatNum(double v) => v.toStringAsFixed(v >= 10 ? 0 : 1);

  String _formatContribution(double v) => '${_formatNum(v)}$unit';

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final ratio = reference > 0 ? value / reference : 0.0;
    final clamped = ratio.clamp(0.0, 1.0).toDouble();
    final exceedsUl = upperLimit != null && upperLimit! > 0 && value > upperLimit!;
    final color = exceedsUl ? scheme.error : _colorForRatio(context, ratio);
    final isLowerBound =
        totalMeals > 0 && coveredMeals < totalMeals && value > 0;
    final valuePrefix = isLowerBound ? '≥ ' : '';
    final valueLabel =
        '$valuePrefix${_formatNum(value)} / ${_formatNum(reference)}$unit';

    final coverageNote = (totalMeals > 0 && coveredMeals < totalMeals)
        ? '仅 $coveredMeals/$totalMeals 项有数据'
        : null;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Dimens.spacing8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        label,
                        style: textTheme.bodyMedium?.copyWith(color: palette.textStrong),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (exceedsUl) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.error.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '超上限 ${_formatNum(upperLimit!)}$unit',
                          style: textTheme.labelSmall?.copyWith(
                            color: scheme.error,
                            fontWeight: FontWeight.w700,
                            fontSize: 10.5,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (excessMatters) ...[
                    Text(
                      s.nutrientPanelLimitLabel,
                      style: textTheme.labelSmall?.copyWith(
                        color: palette.textMuted,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                    const SizedBox(width: Dimens.spacing4),
                  ],
                  Text(
                    valueLabel,
                    style: textTheme.bodySmall?.copyWith(
                      color: exceedsUl ? scheme.error : palette.textStrong,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: Dimens.spacing8),
          ClipRRect(
            borderRadius: BorderRadius.circular(8.0),
            child: LinearProgressIndicator(
              value: clamped,
              minHeight: 8.0,
              backgroundColor: palette.surfaceMuted,
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
          if (contributors.isNotEmpty || coverageNote != null) ...[
            const SizedBox(height: 5),
            Text(
              [
                ?coverageNote,
                if (contributors.isNotEmpty)
                  '来源：${contributors.map((c) => '${c.name} ${_formatContribution(c.amount)}').join(' · ')}',
              ].join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall?.copyWith(
                color: palette.textMuted,
                fontSize: 11.5,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Color _colorForRatio(BuildContext context, double ratio) {
    final scheme = Theme.of(context).colorScheme;
    if (excessMatters) {
      // Sodium / saturated fat / sugar: amber as you approach the reference,
      // red once you cross it, green while comfortably below.
      if (ratio >= 1.0) return scheme.error;
      if (ratio >= 0.8) return Colors.amber.shade700;
      return scheme.primary;
    } else {
      // Fibre / calcium / iron / potassium / vitamin D / B12 / magnesium:
      // amber while still well short of the reference, primary green once
      // you reach it. Going over isn't a concern at these values from food
      // alone.
      if (ratio >= 1.0) return scheme.primary;
      if (ratio >= 0.5) return Colors.amber.shade700;
      return scheme.primary.withValues(alpha: 0.6);
    }
  }
}
