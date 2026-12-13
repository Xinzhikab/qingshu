import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/utils/id_generator.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';
import 'package:opennutritracker/features/food_library/data/food_addon_option.dart';
import 'package:opennutritracker/features/food_library/data/nutrition_label_ai_service.dart';

enum _AddonInputMode { standalone, wholePackDiff }

/// 添加/编辑食物「口味 / 调料包」静态玻璃底部弹窗：
/// - 模式 1「单独料包」：支持按每包直填，或按每 100g + 单包克重自动折算
/// - 模式 2「整包扣基底」：填整包营养表（每 100g 或整包总量），实时扣除基底 1 份营养算差值
/// - 两种模式均支持复用「AI 拍照识营养表」自动回填
class EditFoodAddonSheet extends StatefulWidget {
  final FoodLibraryItem baseItem;
  final double defaultBaseGrams;
  final FoodAddonOption? editing;

  const EditFoodAddonSheet({
    super.key,
    required this.baseItem,
    required this.defaultBaseGrams,
    this.editing,
  });

  @override
  State<EditFoodAddonSheet> createState() => _EditFoodAddonSheetState();
}

class _EditFoodAddonSheetState extends State<EditFoodAddonSheet> {
  _AddonInputMode _mode = _AddonInputMode.standalone;
  bool _inputPer100 = false;
  bool _energyInKj = false;
  bool _showMore = false;

  late final TextEditingController _nameCtrl;
  late final TextEditingController _gramsCtrl;
  late final TextEditingController _baseGramsCtrl;
  late final TextEditingController _energyCtrl;
  late final TextEditingController _proteinCtrl;
  late final TextEditingController _carbsCtrl;
  late final TextEditingController _fatCtrl;
  late final TextEditingController _sodiumCtrl;
  late final TextEditingController _fiberCtrl;
  late final TextEditingController _sugarsCtrl;
  late final TextEditingController _satFatCtrl;

  String? _bannerText;

  String get _unit => widget.baseItem.baseUnit;

  static String _fmt(double v) {
    if ((v - v.roundToDouble()).abs() < 0.005) return v.round().toString();
    return v.toStringAsFixed(1).replaceFirst(RegExp(r'\.?0+$'), '');
  }

  @override
  void initState() {
    super.initState();
    final e = widget.editing;
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _gramsCtrl = TextEditingController(
      text: (e != null && e.grams > 0) ? _fmt(e.grams) : '',
    );
    _baseGramsCtrl = TextEditingController(
      text: _fmt(widget.defaultBaseGrams > 0 ? widget.defaultBaseGrams : 100),
    );
    _energyCtrl = TextEditingController(text: e != null ? _fmt(e.kcal) : '');
    _proteinCtrl =
        TextEditingController(text: e != null ? _fmt(e.protein) : '');
    _carbsCtrl = TextEditingController(text: e != null ? _fmt(e.carbs) : '');
    _fatCtrl = TextEditingController(text: e != null ? _fmt(e.fat) : '');
    _sodiumCtrl = TextEditingController(
      text: e?.sodiumMg != null ? _fmt(e!.sodiumMg!) : '',
    );
    _fiberCtrl = TextEditingController(
      text: e?.fiber != null ? _fmt(e!.fiber!) : '',
    );
    _sugarsCtrl = TextEditingController(
      text: e?.sugars != null ? _fmt(e!.sugars!) : '',
    );
    _satFatCtrl = TextEditingController(
      text: e?.saturatedFat != null ? _fmt(e!.saturatedFat!) : '',
    );
    if (e?.fiber != null || e?.sugars != null || e?.saturatedFat != null) {
      _showMore = true;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _gramsCtrl.dispose();
    _baseGramsCtrl.dispose();
    _energyCtrl.dispose();
    _proteinCtrl.dispose();
    _carbsCtrl.dispose();
    _fatCtrl.dispose();
    _sodiumCtrl.dispose();
    _fiberCtrl.dispose();
    _sugarsCtrl.dispose();
    _satFatCtrl.dispose();
    super.dispose();
  }

  double _parse(TextEditingController c) =>
      double.tryParse(c.text.trim().replaceAll(',', '.')) ?? 0.0;

  double? _parseOpt(TextEditingController c) {
    final t = c.text.trim();
    if (t.isEmpty) return null;
    return double.tryParse(t.replaceAll(',', '.'));
  }

  double _resolvedKcalInput(double p, double c, double f) {
    var raw = _parse(_energyCtrl);
    if (_energyInKj && raw > 0) raw = raw / 4.184;
    if (raw <= 0 && (p > 0 || c > 0 || f > 0)) {
      raw = (p * 4 + c * 4 + f * 9).roundToDouble();
    }
    return raw;
  }

  /// 实时预览或提交时按当前模式构建单包 [FoodAddonOption]。
  FoodAddonOption? _buildAddon({required bool allowEmptyName}) {
    final name = _nameCtrl.text.trim();
    if (!allowEmptyName && name.isEmpty) return null;

    final id = widget.editing?.id ?? 'ad_${IdGenerator.getUniqueID()}';
    final p = _parse(_proteinCtrl);
    final c = _parse(_carbsCtrl);
    final f = _parse(_fatCtrl);
    final kcal = _resolvedKcalInput(p, c, f);
    final sodium = _parseOpt(_sodiumCtrl);
    final fiber = _parseOpt(_fiberCtrl);
    final sugars = _parseOpt(_sugarsCtrl);
    final satFat = _parseOpt(_satFatCtrl);

    if (_mode == _AddonInputMode.standalone) {
      final packGrams = _parse(_gramsCtrl);
      if (_inputPer100) {
        if (packGrams <= 0) return null;
        return FoodAddonOption.fromPer100(
          id: id,
          name: name.isEmpty ? '预览' : name,
          grams: packGrams,
          kcal100: kcal,
          protein100: p,
          carbs100: c,
          fat100: f,
          sodiumMg100: sodium,
          fiber100: fiber,
          sugars100: sugars,
          saturatedFat100: satFat,
        );
      }
      return FoodAddonOption(
        id: id,
        name: name.isEmpty ? '预览' : name,
        grams: packGrams > 0 ? packGrams : 0.0,
        kcal: double.parse(kcal.toStringAsFixed(1)),
        protein: double.parse(p.toStringAsFixed(1)),
        carbs: double.parse(c.toStringAsFixed(1)),
        fat: double.parse(f.toStringAsFixed(1)),
        sodiumMg: sodium != null ? double.parse(sodium.toStringAsFixed(1)) : null,
        fiber: fiber != null ? double.parse(fiber.toStringAsFixed(1)) : null,
        sugars: sugars != null ? double.parse(sugars.toStringAsFixed(1)) : null,
        saturatedFat:
            satFat != null ? double.parse(satFat.toStringAsFixed(1)) : null,
      );
    }

    // 整包扣基底模式
    final wholeGrams = _parse(_gramsCtrl);
    final baseGrams = _parse(_baseGramsCtrl);
    if (wholeGrams <= 0) return null;
    final scale = _inputPer100 ? (wholeGrams / 100.0) : 1.0;

    return FoodAddonOption.fromWholePackDiff(
      baseItem: widget.baseItem,
      baseGrams: baseGrams > 0 ? baseGrams : widget.defaultBaseGrams,
      id: id,
      name: name.isEmpty ? '预览' : name,
      wholePackGrams: wholeGrams,
      wholeKcal: kcal * scale,
      wholeProtein: p * scale,
      wholeCarbs: c * scale,
      wholeFat: f * scale,
      wholeSodiumMg: sodium != null ? sodium * scale : null,
      wholeFiber: fiber != null ? fiber * scale : null,
      wholeSugars: sugars != null ? sugars * scale : null,
      wholeSaturatedFat: satFat != null ? satFat * scale : null,
    );
  }

  Future<void> _scanWithAi() async {
    HapticFeedback.lightImpact();
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('拍摄调料包 / 整包营养成分表'),
              subtitle: const Text('AI 自动识别热量、脂肪、钠等数值并回填'),
              onTap: () => Navigator.of(ctx).pop(ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('从相册选择营养成分表'),
              onTap: () => Navigator.of(ctx).pop(ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    final picked = await ImagePicker().pickImage(source: source);
    if (picked == null || !mounted) return;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        content: Row(
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            SizedBox(width: 16),
            Expanded(child: Text('AI 正在识别营养成分表...')),
          ],
        ),
      ),
    );

    try {
      final d = await NutritionLabelAiService.analyzePhoto(File(picked.path));
      if (!mounted) return;
      Navigator.of(context).pop();
      setState(() {
        if (_nameCtrl.text.trim().isEmpty && d.name.isNotEmpty) {
          _nameCtrl.text = d.name;
        }
        _inputPer100 = true;
        _energyInKj = false;
        _energyCtrl.text = d.kcal100.toStringAsFixed(0);
        _proteinCtrl.text = _fmt(d.protein100);
        _carbsCtrl.text = _fmt(d.carbs100);
        _fatCtrl.text = _fmt(d.fat100);
        if (d.sodiumMg100 != null) _sodiumCtrl.text = _fmt(d.sodiumMg100!);
        if (d.fiber100 != null) _fiberCtrl.text = _fmt(d.fiber100!);
        if (d.sugars100 != null) _sugarsCtrl.text = _fmt(d.sugars100!);
        if (d.saturatedFat100 != null) _satFatCtrl.text = _fmt(d.saturatedFat100!);
        if (d.fiber100 != null ||
            d.sugars100 != null ||
            d.saturatedFat100 != null) {
          _showMore = true;
        }
        if (d.servingGrams != null && d.servingGrams! > 0) {
          _gramsCtrl.text = _fmt(d.servingGrams!);
        }
        _bannerText = _mode == _AddonInputMode.wholePackDiff
            ? 'AI 已按每 100$_unit 回填整包表，核对「整包净含量」即可自动扣减基底'
            : 'AI 已按每 100$_unit 回填，填入「单包克重」后自动折算每包营养';
      });
    } catch (e) {
      if (!mounted) return;
      Navigator.of(context).pop();
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('AI 识表未完成'),
          content: Text(e.toString()),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
    } finally {
      try {
        final f = File(picked.path);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  void _submit() {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('请先填写口味 / 调料包名称'),
        ),
      );
      return;
    }
    if ((_mode == _AddonInputMode.wholePackDiff || _inputPer100) &&
        _parse(_gramsCtrl) <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            _mode == _AddonInputMode.wholePackDiff
                ? '请填写整包净含量（$_unit）以便自动扣除基底'
                : '按每 100$_unit 填写时请输入单包克重（$_unit）',
          ),
        ),
      );
      return;
    }
    final built = _buildAddon(allowEmptyName: false);
    if (built == null) return;
    HapticFeedback.lightImpact();
    Navigator.of(context).pop(built);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final preview = _buildAddon(allowEmptyName: true);

    InputDecoration dec(String label, {String? suffix, String? hint}) =>
        InputDecoration(
          labelText: label,
          hintText: hint,
          suffixText: suffix,
          filled: true,
          fillColor: palette.surfaceMuted,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(13),
            borderSide: BorderSide.none,
          ),
        );

    final isWholeMode = _mode == _AddonInputMode.wholePackDiff;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        18,
        2,
        18,
        MediaQuery.of(context).viewInsets.bottom + 22,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.editing == null ? '添加口味 / 调料包' : '编辑口味 / 调料包',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Semantics(
                  identifier: 'food-library-addon-ai-scan',
                  child: OutlinedButton.icon(
                    onPressed: _scanWithAi,
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    icon: const Icon(Icons.document_scanner_outlined, size: 16),
                    label: const Text('AI 识表'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),

            if (_bannerText != null) ...[
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 10),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: isDark ? 0.18 : 0.11),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _bannerText!,
                  style: text.labelSmall?.copyWith(color: scheme.primary),
                ),
              ),
            ],

            // 模式切换：单独料包 vs 整包自动扣减面饼
            Semantics(
              identifier: 'food-library-addon-mode',
              child: SizedBox(
                width: double.infinity,
                child: SegmentedButton<_AddonInputMode>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: _AddonInputMode.standalone,
                      label: Text('单独料包'),
                    ),
                    ButtonSegment(
                      value: _AddonInputMode.wholePackDiff,
                      label: Text('整包扣基底'),
                    ),
                  ],
                  selected: {_mode},
                  onSelectionChanged: (s) {
                    HapticFeedback.selectionClick();
                    setState(() => _mode = s.first);
                  },
                ),
              ),
            ),
            const SizedBox(height: 10),

            TextField(
              controller: _nameCtrl,
              onChanged: (_) => setState(() {}),
              decoration: dec(
                '口味 / 调料包名称 *',
                hint: '如 红烧牛肉 / 藤椒味 / 香辣拌面酱',
              ),
            ),
            const SizedBox(height: 10),

            // 基准 + 单位切换
            Row(
              children: [
                Expanded(
                  child: SegmentedButton<bool>(
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                    ),
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(
                        value: false,
                        label: Text(isWholeMode ? '按整包总量' : '按每包填'),
                      ),
                      ButtonSegment(
                        value: true,
                        label: Text('按每100$_unit'),
                      ),
                    ],
                    selected: {_inputPer100},
                    onSelectionChanged: (s) {
                      HapticFeedback.selectionClick();
                      setState(() => _inputPer100 = s.first);
                    },
                  ),
                ),
                const SizedBox(width: 8),
                SegmentedButton<bool>(
                  style: const ButtonStyle(
                    visualDensity: VisualDensity.compact,
                  ),
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: false, label: Text('千卡')),
                    ButtonSegment(value: true, label: Text('kJ')),
                  ],
                  selected: {_energyInKj},
                  onSelectionChanged: (s) {
                    HapticFeedback.selectionClick();
                    setState(() => _energyInKj = s.first);
                  },
                ),
              ],
            ),
            const SizedBox(height: 10),

            // 克重行
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _gramsCtrl,
                    onChanged: (_) => setState(() {}),
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: dec(
                      isWholeMode
                          ? '整包净含量 *'
                          : (_inputPer100 ? '单包克重 *' : '单包克重（选填）'),
                      suffix: _unit,
                      hint: isWholeMode ? '如 110' : '如 25',
                    ),
                  ),
                ),
                if (isWholeMode) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _baseGramsCtrl,
                      onChanged: (_) => setState(() {}),
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: dec(
                        '其中基底重',
                        suffix: _unit,
                        hint: '如 85',
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),

            // 热量 + 钠
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _energyCtrl,
                    onChanged: (_) => setState(() {}),
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: dec(
                      _energyInKj ? '能量（kJ）' : '热量（留空自动算）',
                      suffix: _energyInKj ? 'kJ' : '千卡',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _sodiumCtrl,
                    onChanged: (_) => setState(() {}),
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: dec('钠（选填）', suffix: 'mg'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),

            // 三大营养素
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _proteinCtrl,
                    onChanged: (_) => setState(() {}),
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: dec('蛋白', suffix: 'g'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _carbsCtrl,
                    onChanged: (_) => setState(() {}),
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: dec('碳水', suffix: 'g'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _fatCtrl,
                    onChanged: (_) => setState(() {}),
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: dec('脂肪', suffix: 'g'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),

            // 选填进阶（纤维/糖/饱和脂肪）
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => setState(() => _showMore = !_showMore),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Text(
                      '更多成分（纤维 / 糖 / 饱和脂肪）',
                      style: text.labelSmall?.copyWith(color: scheme.primary),
                    ),
                    const Spacer(),
                    Icon(
                      _showMore
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 16,
                      color: scheme.primary,
                    ),
                  ],
                ),
              ),
            ),
            if (_showMore) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _fiberCtrl,
                      onChanged: (_) => setState(() {}),
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: dec('纤维', suffix: 'g'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _sugarsCtrl,
                      onChanged: (_) => setState(() {}),
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: dec('糖', suffix: 'g'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _satFatCtrl,
                      onChanged: (_) => setState(() {}),
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: dec('饱和脂肪', suffix: 'g'),
                    ),
                  ),
                ],
              ),
            ],

            // 实时预览（整包扣基底 或 按100g折算时清晰展示最终单包数值）
            if (preview != null && (isWholeMode || _inputPer100)) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: isDark ? 0.16 : 0.09),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isWholeMode
                          ? '扣除基底后单包料包约（${preview.grams > 0 ? '${_fmt(preview.grams)}$_unit' : '克重待定'}）'
                          : '折算单包净值（${_fmt(preview.grams)}$_unit）',
                      style: text.labelSmall?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${preview.kcal.round()} 千卡 · 蛋 ${_fmt(preview.protein)}g · 碳 ${_fmt(preview.carbs)}g · 脂 ${_fmt(preview.fat)}g'
                      '${preview.sodiumMg != null ? ' · 钠 ${preview.sodiumMg!.round()}mg' : ''}',
                      style: text.bodySmall?.copyWith(
                        color: palette.textStrong,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),

            SizedBox(
              width: double.infinity,
              height: 46,
              child: Semantics(
                identifier: 'food-library-addon-save',
                child: FilledButton(
                  onPressed: _submit,
                  style: FilledButton.styleFrom(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(13),
                    ),
                  ),
                  child: const Text(
                    '保存口味 / 调料包',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
