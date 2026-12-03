import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/domain/entity/body_weight_unit_entity.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/utils/calc/unit_calc.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// MD3 × iOS 精致体重输入弹窗：
/// - 顶部矿石青渐变徽标 + 居中大号数字直输 + 丝滑细调滑块
/// - `-0.5 / -0.1 / +0.1 / +0.5` 一键微调胶囊 + 可选日期条 + 底部全宽主按钮
class SetWeightDialog extends StatefulWidget {
  final double initialKg;
  final BodyWeightUnit unit;
  final bool allowDateSelection;

  const SetWeightDialog({
    super.key,
    required this.initialKg,
    required this.unit,
    this.allowDateSelection = false,
  });

  @override
  State<SetWeightDialog> createState() => _SetWeightDialogState();
}

class _SetWeightDialogState extends State<SetWeightDialog> {
  static const _deltas = [-0.5, -0.1, 0.1, 0.5];

  late double _displayValue;
  late double _sliderMin;
  late double _sliderMax;
  late DateTime _selectedDate;
  late final TextEditingController _ctrl;

  bool get _isLb => widget.unit == BodyWeightUnit.lb;
  bool get _isJin => widget.unit == BodyWeightUnit.jin;
  String get _unitStr => _isJin ? '斤' : (_isLb ? 'lb' : 'kg');
  double get _minVal => _isJin ? 40.0 : (_isLb ? 44.0 : 20.0);
  double get _maxVal => _isJin ? 600.0 : (_isLb ? 660.0 : 300.0);
  double get _sliderSpan => (_isJin || _isLb) ? 20.0 : 10.0;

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

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedDate = DateTime(now.year, now.month, now.day);
    final raw = _toDisplay(widget.initialKg);
    _displayValue =
        double.parse(raw.clamp(_minVal, _maxVal).toStringAsFixed(1));
    _sliderMin = (_displayValue - _sliderSpan).clamp(_minVal, _maxVal - 20.0);
    _sliderMax = (_displayValue + _sliderSpan).clamp(_minVal + 20.0, _maxVal);
    _ctrl = TextEditingController(text: _displayValue.toStringAsFixed(1));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _setValue(double v, {bool updateText = true}) {
    final clamped =
        double.parse(v.clamp(_minVal, _maxVal).toStringAsFixed(1));
    setState(() {
      _displayValue = clamped;
      if (clamped < _sliderMin) {
        _sliderMin = (clamped - _sliderSpan * 0.5).clamp(_minVal, _maxVal - 20.0);
      }
      if (clamped > _sliderMax) {
        _sliderMax = (clamped + _sliderSpan * 0.5).clamp(_minVal + 20.0, _maxVal);
      }
      if (updateText) {
        _ctrl.text = clamped.toStringAsFixed(1);
        _ctrl.selection = TextSelection.collapsed(offset: _ctrl.text.length);
      }
    });
  }

  void _stepBy(double delta) {
    HapticFeedback.selectionClick();
    _setValue(_displayValue + delta);
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year, now.month, now.day),
    );
    if (picked != null && mounted) {
      setState(() => _selectedDate = picked);
    }
  }

  void _confirm() {
    final parsed = double.tryParse(_ctrl.text.trim().replaceAll(',', '.'));
    final val = (parsed != null && parsed >= _minVal && parsed <= _maxVal)
        ? parsed
        : _displayValue;
    final kg = _toKg(val);
    HapticFeedback.lightImpact();
    if (widget.allowDateSelection) {
      Navigator.of(context).pop((weight: kg, date: _selectedDate));
    } else {
      Navigator.of(context).pop(kg);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final dateStr =
        '${_selectedDate.year}年${_selectedDate.month}月${_selectedDate.day}日';

    return Dialog(
      backgroundColor: isDark ? const Color(0xFF1A201F) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(28),
        side: BorderSide(
          color: isDark
              ? Colors.white.withValues(alpha: 0.10)
              : palette.border,
          width: 0.8,
        ),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 顶部图标与标题
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Icon(
                    Icons.monitor_weight_rounded,
                    color: scheme.primary,
                    size: 21,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '记录体重',
                        style: text.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      Text(
                        '支持直输数字、拖动滑块或按键微调',
                        style: text.labelSmall?.copyWith(color: palette.textMuted),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: Icon(Icons.close_rounded, size: 20, color: palette.textMuted),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 16),

            // 核心数字显示与直输卡
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    scheme.primary.withValues(alpha: isDark ? 0.16 : 0.10),
                    palette.surfaceMuted,
                  ],
                ),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: scheme.primary.withValues(alpha: 0.30),
                  width: 1.0,
                ),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      SizedBox(
                        width: 132,
                        child: TextField(
                          controller: _ctrl,
                          textAlign: TextAlign.center,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          inputFormatters: [
                            FilteringTextInputFormatter.allow(
                                RegExp(r'^\d*\.?\d{0,1}')),
                          ],
                          onChanged: (v) {
                            final p = double.tryParse(v);
                            if (p != null && p >= _minVal && p <= _maxVal) {
                              _setValue(p, updateText: false);
                            }
                          },
                          onSubmitted: (_) => _confirm(),
                          style: text.displayMedium?.copyWith(
                            fontSize: 42,
                            height: 1.05,
                            color: scheme.primary,
                            fontWeight: FontWeight.w800,
                          ),
                          decoration: const InputDecoration(
                            border: InputBorder.none,
                            isDense: true,
                            contentPadding: EdgeInsets.zero,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        _unitStr,
                        style: text.titleMedium?.copyWith(
                          color: palette.textMuted,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 4,
                      thumbShape:
                          const RoundSliderThumbShape(enabledThumbRadius: 8),
                      overlayShape:
                          const RoundSliderOverlayShape(overlayRadius: 16),
                    ),
                    child: Slider(
                      value: _displayValue.clamp(_sliderMin, _sliderMax),
                      min: _sliderMin,
                      max: _sliderMax,
                      onChanged: (v) => _setValue(v),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // 4 枚快捷微调胶囊
            Row(
              children: List.generate(_deltas.length, (i) {
                final d = _deltas[i];
                final isPlus = d > 0;
                return Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(right: i < _deltas.length - 1 ? 8 : 0),
                    child: Material(
                      color: isPlus
                          ? scheme.primary.withValues(alpha: 0.14)
                          : palette.surfaceMuted,
                      borderRadius: BorderRadius.circular(13),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(13),
                        onTap: () => _stepBy(d),
                        child: Container(
                          height: 40,
                          alignment: Alignment.center,
                          child: Text(
                            isPlus ? '+$d' : '$d',
                            style: text.labelLarge?.copyWith(
                              color: isPlus ? scheme.primary : palette.textStrong,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ),

            if (widget.allowDateSelection) ...[
              const SizedBox(height: 12),
              InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: _pickDate,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                  decoration: BoxDecoration(
                    color: palette.surfaceMuted,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.calendar_today_rounded,
                          size: 16, color: palette.textMuted),
                      const SizedBox(width: 8),
                      Text('记录日期',
                          style: text.labelMedium
                              ?.copyWith(color: palette.textMuted)),
                      const Spacer(),
                      Text(
                        dateStr,
                        style: text.labelLarge?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(Icons.chevron_right_rounded,
                          size: 18, color: palette.textMuted),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 16),

            // 底部全宽保存按钮
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                onPressed: _confirm,
                style: FilledButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: Text(
                  '${S.of(context).dialogOKLabel} · ${_displayValue.toStringAsFixed(1)} $_unitStr',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
