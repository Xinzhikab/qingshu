import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/domain/entity/user_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_gender_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_pal_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_weight_goal_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_user_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/section_group.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/calc/calorie_goal_calc.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/reload_diary_and_trends.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/profile/presentation/bloc/profile_bloc.dart';
import 'package:opennutritracker/features/settings/presentation/bloc/settings_bloc.dart';

/// 打开「每日热量预算与目标」全屏二级页（与「工具与记录」保持统一页面规范与转场）。
Future<void> showCalorieBudgetSheet(BuildContext context) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(builder: (_) => const CalorieBudgetPage()),
  );
}

class _PalTier {
  final UserPALEntity pal;
  final String label;
  final double multiplier;
  final String desc;

  const _PalTier({
    required this.pal,
    required this.label,
    required this.multiplier,
    required this.desc,
  });
}

/// 科学 TDEE 与每日热量预算全屏二级页：
/// - 顶部汇总大卡（BMR × 活动系数 = TDEE + 当前目标预算）
/// - 分组卡片：日常活动水平 / 基于 TDEE 的科学方案 / 自定义每日预算与安全预警
class CalorieBudgetPage extends StatefulWidget {
  const CalorieBudgetPage({super.key});

  @override
  State<CalorieBudgetPage> createState() => _CalorieBudgetPageState();
}

class _CalorieBudgetPageState extends State<CalorieBudgetPage> {
  static const _palTiers = [
    _PalTier(
      pal: UserPALEntity.sedentary,
      label: '久坐 ×1.2',
      multiplier: 1.20,
      desc: '办公室/居家为主，日均步数 <4000，极少系统运动（不确定建议选此档）',
    ),
    _PalTier(
      pal: UserPALEntity.lowActive,
      label: '轻度 ×1.375',
      multiplier: 1.375,
      desc: '每周轻中度运动 1–3 次，或日均步数 5000–7000',
    ),
    _PalTier(
      pal: UserPALEntity.active,
      label: '中度 ×1.55',
      multiplier: 1.55,
      desc: '每周规律运动 3–5 次（跑步/力量/球类）',
    ),
    _PalTier(
      pal: UserPALEntity.veryActive,
      label: '活跃 ×1.725',
      multiplier: 1.725,
      desc: '每周高强度训练 6–7 次，或体力消耗大的工作',
    ),
  ];

  bool _loaded = false;
  late UserEntity _user;
  late UserPALEntity _pal;
  late UserWeightGoalEntity _goal;
  double _bmr = 1500;
  double _targetBudget = 1600;
  final _budgetCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _budgetCtrl.dispose();
    super.dispose();
  }

  double _calcMifflinBmr(UserEntity u) {
    final base = 10.0 * u.weightKG + 6.25 * u.heightCM - 5.0 * u.age;
    return switch (u.gender) {
      UserGenderEntity.male => base + 5.0,
      UserGenderEntity.female => base - 161.0,
      _ => base - 78.0,
    }.clamp(900.0, 3200.0);
  }

  _PalTier get _currentTier =>
      _palTiers.firstWhere((t) => t.pal == _pal, orElse: () => _palTiers.first);

  double get _tdee => (_bmr * _currentTier.multiplier).roundToDouble();

  double get _safetyFloor =>
      _user.gender == UserGenderEntity.male ? 1500.0 : 1200.0;

  Future<void> _load() async {
    final user = await locator<GetUserUsecase>().getUserData();
    final adj = await locator<SettingsBloc>().getKcalAdjustment();
    final currentGoal = CalorieGoalCalc.getTotalKcalGoal(
      user,
      0,
      kcalUserAdjustment: adj,
      caloriesTaperEnabled: user.caloriesTaperEnabled,
    ).clamp(800.0, 4500.0).roundToDouble();
    final bmr = _calcMifflinBmr(user);
    if (!mounted) return;
    _budgetCtrl.text = currentGoal.round().toString();
    setState(() {
      _user = user;
      _pal = user.pal;
      _goal = user.goal;
      _bmr = bmr;
      _targetBudget = currentGoal;
      _loaded = true;
    });
  }

  void _setBudget(double kcal, {UserWeightGoalEntity? goal}) {
    final clamped = kcal.clamp(800.0, 4500.0).roundToDouble();
    setState(() {
      if (goal != null) _goal = goal;
      _targetBudget = clamped;
      _budgetCtrl.text = clamped.round().toString();
    });
  }

  Future<void> _save() async {
    HapticFeedback.lightImpact();
    final parsed = double.tryParse(_budgetCtrl.text.trim()) ?? _targetBudget;
    final desired = parsed.clamp(800.0, 4500.0).roundToDouble();

    final userChanged = _goal != _user.goal || _pal != _user.pal;
    if (userChanged) {
      _user.goal = _goal;
      _user.pal = _pal;
      await locator<AddUserUsecase>().addUser(_user);
    }

    // 计算相对底层公式的精确偏差，使首页可吃额度与所设预算 100% 一致
    final engineBase = CalorieGoalCalc.getTotalKcalGoal(
      _user,
      0,
      kcalUserAdjustment: 0,
      caloriesTaperEnabled: _user.caloriesTaperEnabled,
    );
    final adjustment = desired - engineBase;

    final settingsBloc = locator<SettingsBloc>();
    await settingsBloc.setKcalAdjustment(adjustment);
    final day = await settingsBloc.getCurrentLogicalDay();
    await settingsBloc.updateTrackedDay(day);

    locator<HomeBloc>().add(const LoadItemsEvent());
    locator<ProfileBloc>().add(LoadProfileEvent());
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

    return Scaffold(
      appBar: AppBar(
        title: const Text('每日热量预算与目标'),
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
          : _buildBody(
              context,
              palette: palette,
              scheme: scheme,
              text: text,
              isDark: isDark,
              mutedFill: mutedFill,
              dividerColor: dividerColor,
            ),
    );
  }

  Widget _buildBody(
    BuildContext context, {
    required AppPalette palette,
    required ColorScheme scheme,
    required TextTheme text,
    required bool isDark,
    required Color mutedFill,
    required Color dividerColor,
  }) {
    final tdee = _tdee;
    final delta = _targetBudget - tdee;
    final weeklyKg = (delta * 7.0) / 7700.0;
    final deltaLabel = delta.abs() < 40
        ? '与 TDEE 基本持平 · 体重维持'
        : delta < 0
            ? '每日缺口 ${delta.round()} 千卡 · 预计每周减重 ${weeklyKg.abs().toStringAsFixed(2)} kg'
            : '每日盈余 +${delta.round()} 千卡 · 预计每周增重 ${weeklyKg.toStringAsFixed(2)} kg';

    final belowBmr = _targetBudget < _bmr;
    final belowFloor = _targetBudget < _safetyFloor;

    final strategyPresets = [
      (
        label: '温和减脂 (-300)',
        kcal: (tdee - 300).clamp(_safetyFloor, 4000.0),
        goal: UserWeightGoalEntity.loseWeight,
      ),
      (
        label: '标准减脂 (-500)',
        kcal: (tdee - 500).clamp(_safetyFloor, 4000.0),
        goal: UserWeightGoalEntity.loseWeight,
      ),
      (
        label: '健康维持 (TDEE)',
        kcal: tdee,
        goal: UserWeightGoalEntity.maintainWeight,
      ),
      (
        label: '干净增肌 (+250)',
        kcal: tdee + 250,
        goal: UserWeightGoalEntity.gainWeight,
      ),
    ];

    final warnTint = belowFloor ? scheme.error : palette.fatColor;
    final warnText = belowFloor
        ? scheme.error
        : (isDark
            ? palette.fatColor
            : (Color.lerp(palette.fatColor, palette.textStrong, 0.35) ??
                palette.textStrong));

    return ListView(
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
                      color: scheme.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(
                      Icons.flag_rounded,
                      color: scheme.primary,
                      size: 19,
                    ),
                  ),
                  const SizedBox(width: Dimens.spacing12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'TDEE 与每日热量预算',
                          style: text.titleMedium?.copyWith(
                            color: palette.textStrong,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Mifflin-St Jeor 公式测算 · 同步首页可吃额度',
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
                      color: scheme.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      '${_targetBudget.round()} 千卡',
                      style: text.labelSmall?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Dimens.spacing12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: Dimens.spacing12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: mutedFill,
                  borderRadius: Dimens.borderRadiusS,
                  border: Border.all(
                    color: dividerColor,
                    width: Dimens.hairline,
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _FormulaBox(
                        label: '基础代谢 BMR',
                        value: '${_bmr.round()}',
                        unit: '千卡',
                        palette: palette,
                      ),
                    ),
                    Text(
                      '×',
                      style: text.titleMedium?.copyWith(
                        color: palette.textMuted,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Expanded(
                      child: _FormulaBox(
                        label: '活动系数',
                        value: '${_currentTier.multiplier}',
                        unit: '',
                        palette: palette,
                      ),
                    ),
                    Text(
                      '=',
                      style: text.titleMedium?.copyWith(
                        color: palette.textMuted,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Expanded(
                      child: _FormulaBox(
                        label: '每日总消耗 TDEE',
                        value: '${tdee.round()}',
                        unit: '千卡',
                        valueColor: scheme.primary,
                        palette: palette,
                      ),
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
                  child: Text('应用每日预算（${_targetBudget.round()} 千卡）'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: Dimens.spacing20),

        // 2. 日常活动系数选择
        SectionHeader(label: '日常活动水平', palette: palette),
        const SizedBox(height: Dimens.spacing8),
        AppCard(
          borderRadius: Dimens.radiusL,
          padding: const EdgeInsets.all(Dimens.spacing16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: Dimens.spacing8,
                runSpacing: Dimens.spacing8,
                children: _palTiers.map((tier) {
                  final selected = _pal == tier.pal;
                  return ChoiceChip(
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    label: Text(tier.label),
                    selected: selected,
                    onSelected: (_) {
                      HapticFeedback.selectionClick();
                      final oldOffset = _targetBudget - _tdee;
                      setState(() {
                        _pal = tier.pal;
                        final nextTdee =
                            (_bmr * tier.multiplier).roundToDouble();
                        final nextBudget = (nextTdee + oldOffset)
                            .clamp(800.0, 4500.0)
                            .roundToDouble();
                        _targetBudget = nextBudget;
                        _budgetCtrl.text = nextBudget.round().toString();
                      });
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: Dimens.spacing12),
              Text(
                _currentTier.desc,
                style: text.bodySmall?.copyWith(
                  color: palette.textMuted,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: Dimens.spacing20),

        // 3. 科学缺口/盈余方案一键套用
        SectionHeader(label: '基于 TDEE 的科学方案', palette: palette),
        const SizedBox(height: Dimens.spacing8),
        AppCard(
          borderRadius: Dimens.radiusL,
          padding: const EdgeInsets.all(Dimens.spacing16),
          child: Wrap(
            spacing: Dimens.spacing8,
            runSpacing: Dimens.spacing8,
            children: strategyPresets.map((p) {
              final selected = (_targetBudget - p.kcal).abs() < 25;
              return ChoiceChip(
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                label: Text('${p.label} · ${p.kcal.round()}'),
                selected: selected,
                onSelected: (_) {
                  HapticFeedback.selectionClick();
                  _setBudget(p.kcal, goal: p.goal);
                },
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: Dimens.spacing20),

        // 4. 每日预算直输 + 滑块微调 + 安全提醒
        SectionHeader(label: '自定义每日预算', palette: palette),
        const SizedBox(height: Dimens.spacing8),
        AppCard(
          borderRadius: Dimens.radiusL,
          padding: const EdgeInsets.fromLTRB(
            Dimens.spacing16,
            Dimens.spacing16,
            Dimens.spacing16,
            Dimens.spacing12,
          ),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  SizedBox(
                    width: 136,
                    child: TextField(
                      controller: _budgetCtrl,
                      textAlign: TextAlign.center,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                      ],
                      style: text.displaySmall?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w800,
                      ),
                      decoration: InputDecoration(
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: UnderlineInputBorder(
                          borderSide: BorderSide(
                            color: scheme.primary,
                            width: 1.6,
                          ),
                        ),
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                      onChanged: (v) {
                        final n = double.tryParse(v);
                        if (n != null && n >= 800 && n <= 4500) {
                          setState(() => _targetBudget = n);
                        }
                      },
                    ),
                  ),
                  Text(
                    '千卡 / 天',
                    style: text.bodyMedium?.copyWith(
                      color: palette.textMuted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Dimens.spacing4),
              Text(
                deltaLabel,
                textAlign: TextAlign.center,
                style: text.labelSmall?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: Dimens.spacing4),
              Slider(
                value: _targetBudget.clamp(1000.0, 3200.0),
                min: 1000,
                max: 3200,
                divisions: 44,
                onChanged: (v) => _setBudget((v / 50).round() * 50.0),
              ),
              if (belowBmr || belowFloor) ...[
                const SizedBox(height: Dimens.spacing8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: Dimens.spacing12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: warnTint.withValues(alpha: 0.12),
                    borderRadius: Dimens.borderRadiusS,
                    border: Border.all(
                      color: warnTint.withValues(alpha: 0.32),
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
                          belowFloor
                              ? '当前预算低于建议安全底线（${_safetyFloor.round()} 千卡）与基础代谢（${_bmr.round()} 千卡），长期过低易导致掉肌肉与代谢适应。'
                              : '当前预算低于你的基础代谢 BMR（${_bmr.round()} 千卡），减脂期建议尽量维持在 BMR 以上并配合高蛋白饮食。',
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
    );
  }
}

class _FormulaBox extends StatelessWidget {
  final String label;
  final String value;
  final String unit;
  final Color? valueColor;
  final AppPalette palette;

  const _FormulaBox({
    required this.label,
    required this.value,
    required this.unit,
    this.valueColor,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: text.labelSmall?.copyWith(
            color: palette.textMuted,
            fontSize: 10,
          ),
        ),
        const SizedBox(height: 3),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            unit.isEmpty ? value : '$value $unit',
            style: text.titleSmall?.copyWith(
              color: valueColor ?? palette.textStrong,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ],
    );
  }
}
