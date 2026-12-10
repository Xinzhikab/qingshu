import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/domain/entity/body_weight_unit_entity.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/calc/unit_calc.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/body_weight_input.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// Outcome of [SetTargetWeightDialog].
class TargetWeightDialogResult {
  /// Weight in kilograms, or null when [clear] is true.
  final double? value;
  final bool clear;

  const TargetWeightDialogResult.value(this.value) : clear = false;
  const TargetWeightDialogResult.cleared()
      : value = null,
        clear = true;
}

/// 现代 MD3 × iOS 风格「目标体重」设置弹窗（与「记录体重」弹窗保持一致视觉）：
/// 大号数字直输 + 丝滑滑块 + `-1.0 / -0.5 / +0.5 / +1.0` 微调胶囊 + 可选清除目标。
class SetTargetWeightDialog extends StatefulWidget {
  final double initialKg;
  final bool hasExistingTarget;
  final BodyWeightUnit unit;

  const SetTargetWeightDialog({
    super.key,
    required this.initialKg,
    required this.hasExistingTarget,
    required this.unit,
  });

  @override
  State<SetTargetWeightDialog> createState() => _SetTargetWeightDialogState();
}

class _SetTargetWeightDialogState extends State<SetTargetWeightDialog> {
  late double _displayWeight;
  late TextEditingController _ctrl;
  double? _stKg;

  bool get _isLb => widget.unit == BodyWeightUnit.lb;
  bool get _isJin => widget.unit == BodyWeightUnit.jin;
  bool get _isSt => widget.unit == BodyWeightUnit.st;

  double get _minVal => _isJin ? 60.0 : (_isLb ? 65.0 : 30.0);
  double get _maxVal => _isJin ? 400.0 : (_isLb ? 440.0 : 200.0);

  @override
  void initState() {
    super.initState();
    _displayWeight = _toDisplay(widget.initialKg).clamp(_minVal, _maxVal);
    _stKg = widget.initialKg;
    _ctrl = TextEditingController(text: _displayWeight.toStringAsFixed(1));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  double _toDisplay(double kg) {
    if (_isJin) return UnitCalc.kgToJin(kg);
    if (_isLb) return UnitCalc.kgToLbs(kg);
    return kg;
  }

  double _toKg(double display) {
    if (_isJin) return UnitCalc.jinToKg(display);
    if (_isLb) return UnitCalc.lbsToKg(display);
    return display;
  }

  void _setWeight(double next) {
    final clamped = (next * 10).round() / 10.0;
    final safe = clamped.clamp(_minVal, _maxVal);
    setState(() {
      _displayWeight = safe;
      _ctrl.text = safe.toStringAsFixed(1);
    });
  }

  void _submit() {
    HapticFeedback.lightImpact();
    if (_isSt) {
      if (_stKg == null) {
        Navigator.of(context).pop();
        return;
      }
      Navigator.of(context).pop(TargetWeightDialogResult.value(_stKg!));
      return;
    }
    final parsed =
        double.tryParse(_ctrl.text.trim().replaceAll(',', '.')) ?? _displayWeight;
    final clamped = parsed.clamp(_minVal, _maxVal);
    Navigator.of(context).pop(TargetWeightDialogResult.value(_toKg(clamped)));
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final unitLabel = _isJin ? '斤' : (_isLb ? 'lb' : 'kg');

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(
        horizontal: Dimens.spacing24,
        vertical: Dimens.spacing24,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          Dimens.spacing20,
          Dimens.spacing20,
          Dimens.spacing20,
          Dimens.spacing20,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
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
                      size: 19,
                      color: scheme.primary,
                    ),
                  ),
                  const SizedBox(width: Dimens.spacing12),
                  Text(
                    '设置目标体重',
                    style: text.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const Spacer(),
                  if (widget.hasExistingTarget)
                    TextButton(
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        Navigator.of(context).pop(
                          const TargetWeightDialogResult.cleared(),
                        );
                      },
                      style: TextButton.styleFrom(
                        foregroundColor: scheme.error,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      child: Text(S.of(context).profileTargetWeightClearAction),
                    ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: palette.textMuted,
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              const SizedBox(height: Dimens.spacing16),
              if (_isSt)
                BodyWeightInput(
                  initialKg: widget.initialKg,
                  unit: BodyWeightUnit.st,
                  identifierPrefix: 'set-target-weight-dialog',
                  autofocus: true,
                  onChangedKg: (kg) => setState(() => _stKg = kg),
                )
              else ...[
                // 大号数字输入区
                AppCard(
                  color: scheme.surfaceContainer,
                  borderRadius: Dimens.radiusM,
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    vertical: Dimens.spacing16,
                    horizontal: Dimens.spacing16,
                  ),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          SizedBox(
                            width: 140,
                            child: TextField(
                              controller: _ctrl,
                              textAlign: TextAlign.center,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              inputFormatters: [
                                FilteringTextInputFormatter.allow(
                                  RegExp(r'^\d*([.,]\d?)?$'),
                                ),
                              ],
                              style: text.displayMedium?.copyWith(
                                fontSize: 42,
                                fontWeight: FontWeight.w800,
                                color: scheme.primary,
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
                                final n = double.tryParse(v.replaceAll(',', '.'));
                                if (n != null && n >= _minVal && n <= _maxVal) {
                                  setState(() => _displayWeight = n);
                                }
                              },
                            ),
                          ),
                          Text(
                            unitLabel,
                            style: text.titleMedium?.copyWith(
                              color: palette.textMuted,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: Dimens.spacing8),
                      Slider(
                        value: _displayWeight.clamp(_minVal, _maxVal),
                        min: _minVal,
                        max: _maxVal,
                        onChanged: (v) => _setWeight(v),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: Dimens.spacing12),
                // 微调胶囊
                Row(
                  children: [
                    for (final delta in const [-1.0, -0.5, 0.5, 1.0])
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: OutlinedButton(
                            onPressed: () {
                              HapticFeedback.selectionClick();
                              _setWeight(_displayWeight + delta);
                            },
                            style: OutlinedButton.styleFrom(
                              foregroundColor: delta > 0
                                  ? scheme.primary
                                  : palette.textStrong,
                              padding: EdgeInsets.zero,
                              minimumSize: const Size(0, 40),
                            ),
                            child: Text(
                              delta > 0
                                  ? '+${delta.toStringAsFixed(1)}'
                                  : delta.toStringAsFixed(1),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: Dimens.spacing16),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _submit,
                  child: const Text('保存目标体重'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
