import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/domain/entity/user_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_gender_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_pal_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_weight_goal_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_user_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_usecase.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/utils/calc/calorie_goal_calc.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/reload_diary_and_trends.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/profile/presentation/bloc/profile_bloc.dart';
import 'package:opennutritracker/features/settings/presentation/bloc/settings_bloc.dart';

/// MD3 × iOS 风格「科学 TDEE 与每日热量预算」面板：
/// - 采用金标准 Mifflin-St Jeor 公式计算 BMR，乘以 4 档日常活动系数（1.2 / 1.375 / 1.55 / 1.725）得出真实 TDEE
/// - 提供科学缺口/盈余方案（温和减脂 -300 / 标准减脂 -500 / 健康维持 / 干净增肌 +250）并实时换算预计每周体重变化
/// - 支持随时手动输入/滑动自定义任意预算，同时对低于 BMR 或安全底线（女1200 / 男1500）给出科学预警
Future<void> showCalorieBudgetSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => const _CalorieBudgetSheet(),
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

class _CalorieBudgetSheet extends StatefulWidget {
  const _CalorieBudgetSheet();

  @override
  State<_CalorieBudgetSheet> createState() => _CalorieBudgetSheetState();
}

class _CalorieBudgetSheetState extends State<_CalorieBudgetSheet> {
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

    if (!_loaded) {
      return const SizedBox(
        height: 240,
        child: Center(child: CircularProgressIndicator()),
      );
    }

    final tdee = _tdee;
    final delta = _targetBudget - tdee; // 负数=热量缺口，正数=热量盈余
    // 1 kg 体脂 ≈ 7700 kcal → 每周预计变化 kg = delta * 7 / 7700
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

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        4,
        20,
        MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('TDEE 与每日热量预算', style: text.titleMedium),
            const SizedBox(height: 10),

            // 1. 顶部透明 TDEE 测算卡（BMR × 活动系数 = TDEE）
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: palette.surfaceMuted,
                borderRadius: BorderRadius.circular(18),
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
            const SizedBox(height: 12),

            // 2. 日常活动系数选择（4 档 Mifflin-St Jeor PAL）
            Text(
              '日常活动水平（决定你的 TDEE）',
              style: text.labelMedium?.copyWith(color: palette.textMuted),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: _palTiers.map((tier) {
                final selected = _pal == tier.pal;
                return ChoiceChip(
                  label: Text(tier.label),
                  selected: selected,
                  selectedColor: scheme.primary.withValues(alpha: 0.2),
                  onSelected: (_) {
                    HapticFeedback.selectionClick();
                    final oldOffset = _targetBudget - _tdee;
                    setState(() {
                      _pal = tier.pal;
                      final nextTdee = (_bmr * tier.multiplier).roundToDouble();
                      final nextBudget =
                          (nextTdee + oldOffset).clamp(800.0, 4500.0).roundToDouble();
                      _targetBudget = nextBudget;
                      _budgetCtrl.text = nextBudget.round().toString();
                    });
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 4),
            Text(
              _currentTier.desc,
              style: text.labelSmall?.copyWith(color: palette.textMuted),
            ),
            const SizedBox(height: 12),

            // 3. 科学缺口/盈余方案一键套用
            Text(
              '基于 TDEE 的科学方案',
              style: text.labelMedium?.copyWith(color: palette.textMuted),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: strategyPresets.map((p) {
                final selected = (_targetBudget - p.kcal).abs() < 25;
                return ChoiceChip(
                  label: Text('${p.label} · ${p.kcal.round()}'),
                  selected: selected,
                  selectedColor: scheme.primary.withValues(alpha: 0.2),
                  onSelected: (_) {
                    HapticFeedback.selectionClick();
                    _setBudget(p.kcal, goal: p.goal);
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 12),

            // 4. 每日预算大数字直输 + 滑块微调 + 缺口/速度实时反馈
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
              decoration: BoxDecoration(
                color: palette.surfaceMuted,
                borderRadius: BorderRadius.circular(20),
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
                          decoration: const InputDecoration(
                            border: InputBorder.none,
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
                  const SizedBox(height: 4),
                  Text(
                    deltaLabel,
                    textAlign: TextAlign.center,
                    style: text.labelSmall?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Slider(
                    value: _targetBudget.clamp(1000.0, 3200.0),
                    min: 1000,
                    max: 3200,
                    divisions: 44,
                    onChanged: (v) => _setBudget((v / 50).round() * 50.0),
                  ),
                ],
              ),
            ),

            // 安全底线科学提醒
            if (belowBmr || belowFloor) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: const Color(0xFFE58B2E).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  belowFloor
                      ? '提醒：当前预算低于建议安全底线（${_safetyFloor.round()} 千卡）与基础代谢（${_bmr.round()} 千卡），长期过低易导致掉肌肉与代谢适应。'
                      : '提醒：当前预算低于你的基础代谢 BMR（${_bmr.round()} 千卡），减脂期建议尽量维持在 BMR 以上并配合高蛋白饮食。',
                  style: text.labelSmall?.copyWith(
                    color: const Color(0xFFC86D14),
                    height: 1.4,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 16),

            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                onPressed: _save,
                style: FilledButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: Text(
                  '应用每日预算（${_targetBudget.round()} 千卡）',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      ),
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
