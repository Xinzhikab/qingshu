import 'package:opennutritracker/features/meal_detail/util/meal_quantity_converter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/utils/sheet_bottom_inset.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';

class IngredientQuantitySelection {
  final double amount;
  final String unit;
  const IngredientQuantitySelection({required this.amount, required this.unit});
}

/// 现代 MD3 × iOS 风格食谱配料份量面板：
/// - 自动匹配该食物的常用份量（如 1勺 30g / 1片 0.8g / 1根 120g）并默认预填，告别空白框手输
/// - 提供份数倍增或克数快捷胶囊，实时预览热量与蛋白质
Future<IngredientQuantitySelection?> showIngredientQuantityDialog(
  BuildContext context, {
  required MealEntity meal,
  double? initialAmount,
  String? initialUnit,
}) {
  return showModalBottomSheet<IngredientQuantitySelection>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => _IngredientQuantitySheet(
      meal: meal,
      initialAmount: initialAmount,
      initialUnit: initialUnit,
    ),
  );
}

class _IngredientQuantitySheet extends StatefulWidget {
  final MealEntity meal;
  final double? initialAmount;
  final String? initialUnit;

  const _IngredientQuantitySheet({
    required this.meal,
    this.initialAmount,
    this.initialUnit,
  });

  @override
  State<_IngredientQuantitySheet> createState() =>
      _IngredientQuantitySheetState();
}

class _IngredientQuantitySheetState extends State<_IngredientQuantitySheet> {
  late TextEditingController _amountController;
  late String _unit;
  FoodLibraryItem? _libraryItem;
  double _amount = 100.0;
  bool _edited = false;

  @override
  void initState() {
    super.initState();
    _unit = widget.initialUnit ?? _defaultUnit(widget.meal);
    _amount = widget.initialAmount ?? (_unit == 'serving' ? 1.0 : 100.0);
    _amountController = TextEditingController(text: _fmtNum(_amount));
    _resolveLibraryItem();
  }

  Future<void> _resolveLibraryItem() async {
    final code = widget.meal.code?.trim();
    final name = widget.meal.name?.trim();
    if ((code == null || code.isEmpty) && (name == null || name.isEmpty)) {
      return;
    }
    final customs = await CnFoodDataSource.instance.getCustomFoods();
    FoodLibraryItem? match;
    for (final list in [
      customs,
      CnFoodDataSource.builtInSupplements,
      CnFoodDataSource.builtInCommonFruits,
    ]) {
      for (final item in list) {
        if ((code != null && item.id == code) ||
            (name != null && item.name == name)) {
          match = item;
          break;
        }
      }
      if (match != null) break;
    }
    if (!mounted || match == null) return;
    setState(() {
      _libraryItem = match;
      if (!_edited && widget.initialAmount == null) {
        final primary = match!.primaryServing;
        if (primary != null && primary.grams > 0) {
          _unit = match.baseUnit;
          _amount = primary.grams;
          _amountController.text = _fmtNum(_amount);
        } else {
          _unit = match.baseUnit;
        }
      }
    });
  }

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  String _defaultUnit(MealEntity meal) {
    if (meal.scalableServingQuantity != null) return 'serving';
    if (meal.isLiquid) return 'ml';
    return 'g';
  }

  String _fmtNum(double v) {
    if ((v - v.roundToDouble()).abs() < 0.005) return v.round().toString();
    return v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  }

  double get _effectiveGrams =>
      convertQuantityToBaseUnit(_amount, _unit, widget.meal);

  void _selectAmount(double value, {String? unit}) {
    HapticFeedback.selectionClick();
    setState(() {
      _edited = true;
      if (unit != null) _unit = unit;
      _amount = value;
      _amountController.text = _fmtNum(value);
    });
  }

  void _confirm() {
    if (_amount <= 0 || !_effectiveGrams.isFinite) return;
    HapticFeedback.lightImpact();
    Navigator.of(
      context,
    ).pop(IngredientQuantitySelection(amount: _amount, unit: _unit));
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    final grams = _effectiveGrams;
    final kcal = (widget.meal.nutriments.energyKcal100 ?? 0) * grams / 100.0;
    final protein = (widget.meal.nutriments.proteins100 ?? 0) * grams / 100.0;
    final carbs =
        (widget.meal.nutriments.carbohydrates100 ?? 0) * grams / 100.0;
    final fat = (widget.meal.nutriments.fat100 ?? 0) * grams / 100.0;

    final baseUnit = _libraryItem?.baseUnit ?? (widget.meal.isLiquid ? 'ml' : 'g');
    final primaryServing = _libraryItem?.primaryServing;

    final unitOptions = <String>[
      if (widget.meal.scalableServingQuantity != null) 'serving',
      'g',
      'ml',
    ];
    if (!unitOptions.contains(_unit)) {
      unitOptions.add(_unit);
    }

    String unitDisplay(String u) => u == 'serving' ? '份' : u;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        sheetBottomInset(context) + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.meal.name ?? '配料',
                  style: text.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  '${kcal.round()} 千卡',
                  style: text.labelLarge?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '蛋 ${protein.toStringAsFixed(1)}g · 碳 ${carbs.toStringAsFixed(1)}g · 脂 ${fat.toStringAsFixed(1)}g',
            style: text.bodySmall?.copyWith(color: palette.textMuted),
          ),
          const SizedBox(height: 14),

          // 快捷份量胶囊（优先展示该食物的常用份量倍数，如 1片/2片、1勺/2勺、1根）
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (primaryServing != null && primaryServing.grams > 0) ...[
                for (final mult in const [0.5, 1.0, 1.5, 2.0, 3.0]) ...[
                  Builder(
                    builder: (_) {
                      final g = primaryServing.grams * mult;
                      final unitName = primaryServing.label
                          .replaceFirst(RegExp(r'^1(?:\.0)?'), '');
                      final mText = _fmtNum(mult);
                      final label = unitName.isNotEmpty
                          ? '$mText$unitName (${_fmtNum(g)}$baseUnit)'
                          : '$mText份 (${_fmtNum(g)}$baseUnit)';
                      final selected =
                          _unit == baseUnit && (_amount - g).abs() < 0.02;
                      return ChoiceChip(
                        label: Text(label),
                        selected: selected,
                        selectedColor: scheme.primary.withValues(alpha: 0.2),
                        onSelected: (_) => _selectAmount(g, unit: baseUnit),
                      );
                    },
                  ),
                ],
              ] else if (widget.meal.scalableServingQuantity != null) ...[
                for (final s in const [0.5, 1.0, 1.5, 2.0])
                  ChoiceChip(
                    label: Text('${_fmtNum(s)} 份'),
                    selected:
                        _unit == 'serving' && (_amount - s).abs() < 0.02,
                    selectedColor: scheme.primary.withValues(alpha: 0.2),
                    onSelected: (_) => _selectAmount(s, unit: 'serving'),
                  ),
              ],
              for (final g in const [50.0, 100.0, 150.0, 200.0])
                ChoiceChip(
                  label: Text('${g.round()}$baseUnit'),
                  selected: _unit == baseUnit && (_amount - g).abs() < 0.02,
                  selectedColor: scheme.primary.withValues(alpha: 0.2),
                  onSelected: (_) => _selectAmount(g, unit: baseUnit),
                ),
            ],
          ),
          const SizedBox(height: 14),

          // 数量输入 + 单位切换
          Row(
            children: [
              Expanded(
                flex: 6,
                child: TextField(
                  controller: _amountController,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(
                      RegExp(r'^\d*([.,]\d{0,2})?$'),
                    ),
                  ],
                  onChanged: (v) {
                    _edited = true;
                    setState(() => _amount = positiveQuantity(v) ?? 0);
                  },
                  onSubmitted: (_) => _confirm(),
                  decoration: InputDecoration(
                    labelText: '用量',
                    suffixText: unitDisplay(_unit),
                    filled: true,
                    fillColor: palette.surfaceMuted,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 4,
                child: SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: unitOptions
                      .map(
                        (u) => ButtonSegment<String>(
                          value: u,
                          label: Text(unitDisplay(u)),
                        ),
                      )
                      .toList(),
                  selected: {_unit},
                  onSelectionChanged: (sel) {
                    HapticFeedback.selectionClick();
                    final next = sel.first;
                    setState(() {
                      _edited = true;
                      final base = _effectiveGrams;
                      _unit = next;
                      _amount = quantityInUnit(base, next, widget.meal);
                      _amountController.text = _amount > 0
                          ? _fmtNum(_amount)
                          : '';
                    });
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton(
              onPressed: _amount > 0 && grams.isFinite ? _confirm : null,
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: Text(
                widget.initialAmount != null ? '更新配料用量' : '加入食谱',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
