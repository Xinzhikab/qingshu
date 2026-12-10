import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/domain/entity/user_weight_goal_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_kcal_goal_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/section_group.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/calc/macro_calc.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/reload_diary_and_trends.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/settings/presentation/bloc/settings_bloc.dart';

/// 打开「营养素分配方案」全屏二级页（与「工具与记录」保持统一页面规范与转场）。
Future<void> showMacroPlanSheet(BuildContext context) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(builder: (_) => const MacroPlanPage()),
  );
}

class _MacroPreset {
  final String name;
  final String desc;
  final int protein;
  final int carbs;
  final int fat;

  const _MacroPreset({
    required this.name,
    required this.desc,
    required this.protein,
    required this.carbs,
    required this.fat,
  });
}

/// 营养素分配方案全屏二级页：
/// - 顶部汇总大卡（三色比例条、克数、g/kg 体重系数 + 主保存按钮）
/// - 分组卡片：科学方案预设（含按体重智能推荐）/ 自定义滑块微调
class MacroPlanPage extends StatefulWidget {
  const MacroPlanPage({super.key});

  @override
  State<MacroPlanPage> createState() => _MacroPlanPageState();
}

class _MacroPlanPageState extends State<MacroPlanPage> {
  static const _presets = [
    _MacroPreset(
      name: '标准均衡',
      desc: '吃有数同款经典比例（蛋白30% · 碳水40% · 脂肪30%），减脂维持都好执行',
      protein: 30,
      carbs: 40,
      fat: 30,
    ),
    _MacroPreset(
      name: '减脂高蛋白',
      desc: '热量缺口下低油护肌（蛋白30% · 碳水45% · 脂肪25%），饱腹感强',
      protein: 30,
      carbs: 45,
      fat: 25,
    ),
    _MacroPreset(
      name: '膳食指南',
      desc: '《中国居民膳食指南》日常维持比（蛋白20% · 碳水55% · 脂肪25%）',
      protein: 20,
      carbs: 55,
      fat: 25,
    ),
    _MacroPreset(
      name: '运动增肌',
      desc: '力量/耐力训练高碳供能 + 足量蛋白（蛋白25% · 碳水55% · 脂肪20%）',
      protein: 25,
      carbs: 55,
      fat: 20,
    ),
    _MacroPreset(
      name: '温和低碳',
      desc: '减少精制碳水波动（蛋白30% · 碳水35% · 脂肪35%），更易坚持',
      protein: 30,
      carbs: 35,
      fat: 35,
    ),
    _MacroPreset(
      name: '严格生酮',
      desc: '经典生酮供能比（脂肪75% · 蛋白20% · 碳水5%），仅建议短期执行',
      protein: 20,
      carbs: 5,
      fat: 75,
    ),
  ];

  bool _loaded = false;
  int _proteinPct = 30;
  int _carbsPct = 45;
  int _fatPct = 25;
  double _dailyKcal = 2000;
  double _weightKg = 65;
  UserWeightGoalEntity _goal = UserWeightGoalEntity.maintainWeight;

  int? get _matchedPresetIndex {
    for (int i = 0; i < _presets.length; i++) {
      final p = _presets[i];
      if (p.protein == _proteinPct && p.carbs == _carbsPct && p.fat == _fatPct) {
        return i;
      }
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final settingsBloc = locator<SettingsBloc>();
    final c = await settingsBloc.getUserCarbGoalPct();
    final p = await settingsBloc.getUserProteinGoalPct();
    final kcal = await locator<GetKcalGoalUsecase>().getKcalGoal(
      totalKcalActivitiesParam: 0,
    );
    final user = await locator<GetUserUsecase>().getUserData();
    if (!mounted) return;
    final pPct = ((p ?? MacroCalc.defaultProteinsPercentageGoal) * 100)
        .round()
        .clamp(10, 50);
    final cPct = ((c ?? MacroCalc.defaultCarbsPercentageGoal) * 100)
        .round()
        .clamp(5, 100 - pPct - 10);
    final fPct = (100 - pPct - cPct).clamp(10, 80);
    setState(() {
      _proteinPct = pPct;
      _carbsPct = cPct;
      _fatPct = fPct;
      if (kcal > 0) _dailyKcal = kcal;
      if (user.weightKG > 0) _weightKg = user.weightKG;
      _goal = user.goal;
      _loaded = true;
    });
  }

  /// 按当前体重（g/kg）与减脂/维持/增肌目标计算科学推荐比例。
  ({int p, int c, int f, String note}) _computeSmartRecommendation() {
    final (targetProteinPerKg, targetFatPerKg, goalLabel) = switch (_goal) {
      UserWeightGoalEntity.loseWeight => (1.8, 0.8, '减脂护肌'),
      UserWeightGoalEntity.gainWeight => (1.8, 0.9, '力量增肌'),
      UserWeightGoalEntity.maintainWeight => (1.4, 0.9, '健康维持'),
    };
    final kcal = _dailyKcal.clamp(1000.0, 5000.0);
    final pPct = ((_weightKg * targetProteinPerKg * 4.0) / kcal * 100)
        .round()
        .clamp(18, 40);
    final fPct = ((_weightKg * targetFatPerKg * 9.0) / kcal * 100)
        .round()
        .clamp(20, 35);
    final cPct = (100 - pPct - fPct).clamp(25, 62);
    final adjustedFat = 100 - pPct - cPct;
    return (
      p: pPct,
      c: cPct,
      f: adjustedFat,
      note:
          '基于 ${_weightKg.toStringAsFixed(1)}kg · $goalLabel · ${_dailyKcal.round()}千卡推荐（蛋白约 $targetProteinPerKg g/kg，脂肪约 $targetFatPerKg g/kg）',
    );
  }

  void _updateProtein(int nextP) {
    final p = nextP.clamp(10, 50);
    var c = _carbsPct;
    var f = 100 - p - c;
    if (f < 10) {
      f = 10;
      c = 100 - p - f;
    } else if (f > 75) {
      f = 75;
      c = 100 - p - f;
    }
    setState(() {
      _proteinPct = p;
      _carbsPct = c.clamp(5, 80);
      _fatPct = 100 - _proteinPct - _carbsPct;
    });
  }

  void _updateCarbs(int nextC) {
    final maxC = (90 - _proteinPct).clamp(5, 75);
    final c = nextC.clamp(5, maxC);
    setState(() {
      _carbsPct = c;
      _fatPct = 100 - _proteinPct - _carbsPct;
    });
  }

  void _updateFat(int nextF) {
    final f = nextF.clamp(10, 75);
    var c = 100 - _proteinPct - f;
    var p = _proteinPct;
    if (c < 5) {
      c = 5;
      p = (100 - f - c).clamp(10, 50);
    }
    setState(() {
      _fatPct = f;
      _proteinPct = p;
      _carbsPct = 100 - _fatPct - _proteinPct;
    });
  }

  Future<void> _save() async {
    HapticFeedback.lightImpact();
    final settingsBloc = locator<SettingsBloc>();
    await settingsBloc.setMacroGoals(
      _carbsPct.toDouble(),
      _proteinPct.toDouble(),
      _fatPct.toDouble(),
    );
    final day = await settingsBloc.getCurrentLogicalDay();
    await settingsBloc.updateTrackedDay(day);
    locator<HomeBloc>().add(const LoadItemsEvent());
    reloadDiaryAndTrends();
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final mutedFill =
        Theme.of(context).inputDecorationTheme.fillColor ?? palette.surfaceMuted;
    final dividerColor = Theme.of(context).dividerColor;

    final proteinG = (_dailyKcal * (_proteinPct / 100.0) / 4.0).round();
    final carbsG = (_dailyKcal * (_carbsPct / 100.0) / 4.0).round();
    final fatG = (_dailyKcal * (_fatPct / 100.0) / 9.0).round();

    final proteinPerKg = _weightKg > 0 ? proteinG / _weightKg : 0.0;
    final carbsPerKg = _weightKg > 0 ? carbsG / _weightKg : 0.0;
    final fatPerKg = _weightKg > 0 ? fatG / _weightKg : 0.0;

    final matchedIdx = _matchedPresetIndex;
    final smart = _computeSmartRecommendation();

    final warnings = <String>[];
    if (fatPerKg > 0 && (fatPerKg < 0.6 || _fatPct < 15)) {
      warnings.add('脂肪偏低（建议 ≥0.6 g/kg 且 ≥15%），过低易影响激素与脂溶性维生素吸收');
    }
    if (proteinPerKg > 0 && proteinPerKg < 0.8) {
      warnings.add('蛋白质低于成人基础线（建议 ≥0.8 g/kg，减脂/运动建议 1.4–2.0 g/kg）');
    }
    if (proteinPerKg > 2.5) {
      warnings.add('蛋白质超过 2.5 g/kg，日常无需如此高比例，可适当分配给复合碳水');
    }

    final warnText = isDark
        ? palette.fatColor
        : (Color.lerp(palette.fatColor, palette.textStrong, 0.35) ??
            palette.textStrong);

    return Scaffold(
      appBar: AppBar(
        title: const Text('营养素分配方案'),
        actions: [
          if (_loaded)
            Padding(
              padding: const EdgeInsets.only(right: Dimens.spacing8),
              child: TextButton(
                onPressed: _save,
                child: const Text('保存'),
              ),
            ),
        ],
      ),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(
                Dimens.spacing16,
                Dimens.spacing12,
                Dimens.spacing16,
                40,
              ),
              children: [
                // 1. 顶部汇总大卡（与工具与记录页顶部 Hero 卡片同构）
                AppCard(
                  borderRadius: Dimens.radiusL,
                  padding: const EdgeInsets.all(Dimens.spacing16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: palette.carbsColor.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(11),
                            ),
                            child: Icon(
                              Icons.pie_chart_outline_rounded,
                              color: palette.carbsColor,
                              size: 19,
                            ),
                          ),
                          const SizedBox(width: Dimens.spacing12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '三大营养素比例',
                                  style: text.titleMedium?.copyWith(
                                    color: palette.textStrong,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '按当前每日预算 ${_dailyKcal.round()} 千卡换算',
                                  style: text.bodySmall?.copyWith(
                                    color: palette.textMuted,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: palette.carbsColor.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              '$_proteinPct/$_carbsPct/$_fatPct',
                              style: text.labelSmall?.copyWith(
                                color: palette.carbsColor,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: Dimens.spacing12),
                      Container(
                        padding: const EdgeInsets.all(Dimens.spacing12),
                        decoration: BoxDecoration(
                          color: mutedFill,
                          borderRadius: Dimens.borderRadiusS,
                          border: Border.all(
                            color: dividerColor,
                            width: Dimens.hairline,
                          ),
                        ),
                        child: Column(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(99),
                              child: SizedBox(
                                height: 10,
                                child: Row(
                                  children: [
                                    Expanded(
                                      flex: _proteinPct,
                                      child: Container(
                                        color: palette.proteinColor,
                                      ),
                                    ),
                                    const SizedBox(width: 2),
                                    Expanded(
                                      flex: _carbsPct,
                                      child: Container(
                                        color: palette.carbsColor,
                                      ),
                                    ),
                                    const SizedBox(width: 2),
                                    Expanded(
                                      flex: _fatPct,
                                      child: Container(color: palette.fatColor),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: Dimens.spacing12),
                            Row(
                              children: [
                                Expanded(
                                  child: _MacroMetricCol(
                                    label: '蛋白质',
                                    pct: _proteinPct,
                                    grams: proteinG,
                                    perKg: proteinPerKg,
                                    color: palette.proteinColor,
                                    palette: palette,
                                  ),
                                ),
                                Expanded(
                                  child: _MacroMetricCol(
                                    label: '碳水',
                                    pct: _carbsPct,
                                    grams: carbsG,
                                    perKg: carbsPerKg,
                                    color: palette.carbsColor,
                                    palette: palette,
                                  ),
                                ),
                                Expanded(
                                  child: _MacroMetricCol(
                                    label: '脂肪',
                                    pct: _fatPct,
                                    grams: fatG,
                                    perKg: fatPerKg,
                                    color: palette.fatColor,
                                    palette: palette,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: Dimens.spacing16),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: _save,
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(46),
                          ),
                          child: Text(
                            '应用方案（蛋白 $_proteinPct% · 碳水 $_carbsPct% · 脂肪 $_fatPct%）',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: Dimens.spacing20),

                // 2. 智能推荐与科学预设
                SectionHeader(label: '科学方案预设', palette: palette),
                const SizedBox(height: Dimens.spacing8),
                AppCard(
                  borderRadius: Dimens.radiusL,
                  padding: const EdgeInsets.all(Dimens.spacing16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      InkWell(
                        borderRadius: Dimens.borderRadiusS,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() {
                            _proteinPct = smart.p;
                            _carbsPct = smart.c;
                            _fatPct = smart.f;
                          });
                        },
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: Dimens.spacing12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.primary.withValues(alpha: 0.10),
                            borderRadius: Dimens.borderRadiusS,
                            border: Border.all(
                              color: scheme.primary.withValues(alpha: 0.28),
                              width: Dimens.hairline,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.auto_awesome_rounded,
                                size: 18,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: Dimens.spacing8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '按体重智能推荐：蛋白 ${smart.p}% · 碳水 ${smart.c}% · 脂肪 ${smart.f}%',
                                      style: text.labelMedium?.copyWith(
                                        color: scheme.primary,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      smart.note,
                                      style: text.labelSmall?.copyWith(
                                        color: palette.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '套用',
                                style: text.labelMedium?.copyWith(
                                  color: scheme.primary,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: Dimens.spacing12),
                      Wrap(
                        spacing: Dimens.spacing8,
                        runSpacing: Dimens.spacing8,
                        children: [
                          for (int i = 0; i < _presets.length; i++)
                            ChoiceChip(
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              label: Text(_presets[i].name),
                              selected: matchedIdx == i,
                              onSelected: (_) {
                                HapticFeedback.selectionClick();
                                setState(() {
                                  _proteinPct = _presets[i].protein;
                                  _carbsPct = _presets[i].carbs;
                                  _fatPct = _presets[i].fat;
                                });
                              },
                            ),
                          ChoiceChip(
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            label: const Text('自定义'),
                            selected: matchedIdx == null,
                            onSelected: (_) => HapticFeedback.selectionClick(),
                          ),
                        ],
                      ),
                      const SizedBox(height: Dimens.spacing12),
                      Text(
                        matchedIdx != null
                            ? _presets[matchedIdx].desc
                            : '拖动下方任意滑块，三项比例自动联动保持总和 100%',
                        style: text.bodySmall?.copyWith(
                          color: palette.textMuted,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: Dimens.spacing20),

                // 3. 三滑块联动微调
                SectionHeader(label: '自定义比例微调', palette: palette),
                const SizedBox(height: Dimens.spacing8),
                AppCard(
                  borderRadius: Dimens.radiusL,
                  padding: const EdgeInsets.all(Dimens.spacing16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _RatioSlider(
                        label: '蛋白质比例（推荐 15–35%）',
                        value: _proteinPct,
                        min: 10,
                        max: 50,
                        color: palette.proteinColor,
                        palette: palette,
                        onChanged: _updateProtein,
                      ),
                      const SizedBox(height: Dimens.spacing4),
                      _RatioSlider(
                        label: '碳水比例（推荐 35–55%）',
                        value: _carbsPct,
                        min: 5,
                        max: (90 - _proteinPct).clamp(10, 75),
                        color: palette.carbsColor,
                        palette: palette,
                        onChanged: _updateCarbs,
                      ),
                      const SizedBox(height: Dimens.spacing4),
                      _RatioSlider(
                        label: '脂肪比例（推荐 20–35%）',
                        value: _fatPct,
                        min: 10,
                        max: 75,
                        color: palette.fatColor,
                        palette: palette,
                        onChanged: _updateFat,
                      ),
                      if (warnings.isNotEmpty) ...[
                        const SizedBox(height: Dimens.spacing8),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: Dimens.spacing12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: palette.fatColor.withValues(alpha: 0.12),
                            borderRadius: Dimens.borderRadiusS,
                            border: Border.all(
                              color: palette.fatColor.withValues(alpha: 0.32),
                              width: Dimens.hairline,
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.warning_amber_rounded,
                                size: 18,
                                color: warnText,
                              ),
                              const SizedBox(width: Dimens.spacing8),
                              Expanded(
                                child: Text(
                                  warnings.join('\n'),
                                  style: text.labelSmall?.copyWith(
                                    color: warnText,
                                    height: 1.4,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

class _MacroMetricCol extends StatelessWidget {
  final String label;
  final int pct;
  final int grams;
  final double perKg;
  final Color color;
  final AppPalette palette;

  const _MacroMetricCol({
    required this.label,
    required this.pct,
    required this.grams,
    required this.perKg,
    required this.color,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: text.labelSmall?.copyWith(color: palette.textMuted),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          '$pct%',
          style: text.titleLarge?.copyWith(
            color: palette.textStrong,
            fontWeight: FontWeight.w800,
          ),
        ),
        Text(
          '约 $grams g',
          style: text.labelSmall?.copyWith(
            color: color,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (perKg > 0)
          Text(
            '${perKg.toStringAsFixed(1)} g/kg',
            style: text.labelSmall?.copyWith(
              color: palette.textMuted,
              fontSize: 10.5,
            ),
          ),
      ],
    );
  }
}

class _RatioSlider extends StatelessWidget {
  final String label;
  final int value;
  final int min;
  final int max;
  final Color color;
  final AppPalette palette;
  final ValueChanged<int> onChanged;

  const _RatioSlider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.color,
    required this.palette,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final safeVal = value.clamp(min, max);
    return Column(
      children: [
        Row(
          children: [
            Text(label, style: text.labelMedium),
            const Spacer(),
            Text(
              '$safeVal%',
              style: text.labelLarge?.copyWith(
                color: color,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: color,
            thumbColor: color,
            inactiveTrackColor: palette.surfaceMuted,
            overlayColor: color.withValues(alpha: 0.16),
          ),
          child: Slider(
            value: safeVal.toDouble(),
            min: min.toDouble(),
            max: max.toDouble(),
            divisions: (max - min).clamp(1, 100),
            onChanged: (v) => onChanged(v.round()),
          ),
        ),
      ],
    );
  }
}
