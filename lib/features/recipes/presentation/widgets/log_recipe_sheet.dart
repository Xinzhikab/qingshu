import 'package:opennutritracker/generated/l10n.dart';
import 'package:opennutritracker/features/meal_detail/util/meal_quantity_converter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/meal_type_suggester.dart';
import 'package:opennutritracker/core/utils/reload_diary_and_trends.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/meal_detail/presentation/bloc/meal_detail_bloc.dart';

/// MD3 × iOS 风格「食谱一键记入今日餐食」底部面板：
/// - 默认直接选中「1 份」（按食谱总重 ÷ 份数自动换算克数），支持 0.5 / 1 / 1.5 / 2 / 3 份快捷选，也可切换按克记入
/// - 顶部按当前时间自动推荐餐次（早/午/晚/加餐），一键记入并自动触发日用打卡
Future<void> showLogRecipeSheet(
  BuildContext context, {
  required RecipeEntity recipe,
  DateTime? day,
  IntakeTypeEntity? initialMealType,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _LogRecipeSheet(
      recipe: recipe,
      day: day ?? DateTime.now(),
      initialMealType:
          initialMealType ?? MealTypeSuggester.suggestFromTime(DateTime.now()),
    ),
  );
}

class _LogRecipeSheet extends StatefulWidget {
  final RecipeEntity recipe;
  final DateTime day;
  final IntakeTypeEntity initialMealType;

  const _LogRecipeSheet({
    required this.recipe,
    required this.day,
    required this.initialMealType,
  });

  @override
  State<_LogRecipeSheet> createState() => _LogRecipeSheetState();
}

class _LogRecipeSheetState extends State<_LogRecipeSheet> {
  late IntakeTypeEntity _mealType;
  bool _byServing = true;
  double _servings = 1.0;
  late double _grams;
  late TextEditingController _inputCtrl;
  bool _saving = false;

  int get _recipeServingsCount =>
      (widget.recipe.servingsCount != null && widget.recipe.servingsCount! > 0)
          ? widget.recipe.servingsCount!
          : 1;

  double get _gramsPerServing =>
      widget.recipe.totalWeightG > 0
          ? widget.recipe.totalWeightG / _recipeServingsCount
          : 100.0;

  @override
  void initState() {
    super.initState();
    _mealType = widget.initialMealType;
    _grams = _gramsPerServing;
    _inputCtrl = TextEditingController(text: '1');
  }

  @override
  void dispose() {
    _inputCtrl.dispose();
    super.dispose();
  }

  String _fmtNum(double v) {
    if ((v - v.roundToDouble()).abs() < 0.01) return v.round().toString();
    return v.toStringAsFixed(1).replaceFirst(RegExp(r'\.?0+$'), '');
  }

  double get _effectiveGrams =>
      _byServing ? (_servings * _gramsPerServing) : _grams;

  Future<void> _submit() async {
    final g = _effectiveGrams;
    if (!g.isFinite || g <= 0 || _saving) return;
    setState(() => _saving = true);
    HapticFeedback.lightImpact();

    try {
      final meal = widget.recipe.toMealEntity();
      final bloc = locator<MealDetailBloc>();
      await bloc.addIntake(
        context,
        'g',
        g.toString(),
        _mealType,
        meal,
        widget.day,
      );
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(S.of(context).logTrayLogFailedLabel)),
        );
      }
      return;
    }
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

    final g = _effectiveGrams;
    final n100 = widget.recipe.aggregatedNutrimentsPer100;
    final kcal = (n100.energyKcal100 ?? 0) * g / 100.0;
    final p = (n100.proteins100 ?? 0) * g / 100.0;
    final c = (n100.carbohydrates100 ?? 0) * g / 100.0;
    final f = (n100.fat100 ?? 0) * g / 100.0;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.recipe.name,
                        style: text.titleLarge
                            ?.copyWith(fontWeight: FontWeight.w800),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '1份约 ${_fmtNum(_gramsPerServing)}g（共 $_recipeServingsCount 份 · 含 ${widget.recipe.ingredients.length} 项食材）',
                        style:
                            text.labelSmall?.copyWith(color: palette.textMuted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // 实时热量与宏量预览卡
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: palette.surfaceMuted,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${kcal.round()} 千卡',
                        style: text.titleLarge?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        '本次约 ${_fmtNum(g)}g',
                        style:
                            text.labelSmall?.copyWith(color: palette.textMuted),
                      ),
                    ],
                  ),
                  const Spacer(),
                  _MacroPill('蛋白', '${p.toStringAsFixed(1)}g',
                      palette.proteinColor),
                  const SizedBox(width: 10),
                  _MacroPill(
                      '碳水', '${c.toStringAsFixed(1)}g', palette.carbsColor),
                  const SizedBox(width: 10),
                  _MacroPill('脂肪', '${f.toStringAsFixed(1)}g', palette.fatColor),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // 餐次选择
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final entry in const [
                  (IntakeTypeEntity.breakfast, '早餐'),
                  (IntakeTypeEntity.lunch, '午餐'),
                  (IntakeTypeEntity.dinner, '晚餐'),
                  (IntakeTypeEntity.snack, '加餐'),
                ])
                  ChoiceChip(
                    label: Text(entry.$2),
                    selected: _mealType == entry.$1,
                    selectedColor: scheme.primary.withValues(alpha: 0.2),
                    onSelected: (_) {
                      HapticFeedback.selectionClick();
                      setState(() => _mealType = entry.$1);
                    },
                  ),
              ],
            ),
            const SizedBox(height: 12),

            // 按份 / 按克切换
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: true, label: Text('按份记入（推荐）')),
                ButtonSegment(value: false, label: Text('按克数记入')),
              ],
              selected: {_byServing},
              onSelectionChanged: (sel) {
                HapticFeedback.selectionClick();
                final toServing = sel.first;
                setState(() {
                  _byServing = toServing;
                  if (_grams <= 0) {
                    _inputCtrl.clear();
                    return;
                  }
                  if (toServing) {
                    _servings = _grams / _gramsPerServing;
                    _inputCtrl.text = _fmtNum(_servings);
                  } else {
                    _grams = _servings * _gramsPerServing;
                    _inputCtrl.text = _fmtNum(_grams);
                  }
                });
              },
            ),
            const SizedBox(height: 10),

            // 份数或克数快捷胶囊
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _byServing
                  ? [
                      for (final s in const [0.5, 1.0, 1.5, 2.0, 3.0])
                        ChoiceChip(
                          label: Text('${_fmtNum(s)} 份'),
                          selected: (_servings - s).abs() < 0.02,
                          selectedColor: scheme.primary.withValues(alpha: 0.2),
                          onSelected: (_) {
                            HapticFeedback.selectionClick();
                            setState(() {
                              _servings = s;
                              _grams = s * _gramsPerServing;
                              _inputCtrl.text = _fmtNum(s);
                            });
                          },
                        ),
                    ]
                  : [
                      for (final gram in const [100.0, 200.0, 300.0, 500.0])
                        ChoiceChip(
                          label: Text('${gram.round()}g'),
                          selected: (_grams - gram).abs() < 0.5,
                          selectedColor: scheme.primary.withValues(alpha: 0.2),
                          onSelected: (_) {
                            HapticFeedback.selectionClick();
                            setState(() {
                              _grams = gram;
                              _inputCtrl.text = _fmtNum(gram);
                            });
                          },
                        ),
                    ],
            ),
            const SizedBox(height: 12),

            TextField(
              controller: _inputCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: _byServing ? '自定义份数' : '自定义克数',
                suffixText: _byServing ? '份' : 'g',
                filled: true,
                fillColor: palette.surfaceMuted,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
              onChanged: (v) {
                final input = positiveQuantity(v) ?? 0.0;
                final n = (input * _gramsPerServing).isFinite ? input : 0.0;
                setState(() {
                  _servings = _byServing ? n : n / _gramsPerServing;
                  _grams = _byServing ? n * _gramsPerServing : n;
                });
              },
            ),
            const SizedBox(height: 16),

            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                onPressed: _saving || g <= 0 || !g.isFinite ? null : _submit,
                style: FilledButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: Text(
                  _byServing
                      ? '记入 ${_fmtNum(_servings)} 份（${kcal.round()} 千卡）'
                      : '记入 ${_fmtNum(g)}g（${kcal.round()} 千卡）',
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

class _MacroPill extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _MacroPill(this.label, this.value, this.color);

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      children: [
        Text(
          label,
          style: text.labelSmall?.copyWith(color: color, fontSize: 10.5),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: text.labelLarge?.copyWith(fontWeight: FontWeight.w700),
        ),
      ],
    );
  }
}
