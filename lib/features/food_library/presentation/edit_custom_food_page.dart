import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/utils/id_generator.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';
import 'package:opennutritracker/features/food_library/data/food_addon_option.dart';
import 'package:opennutritracker/features/food_library/data/food_meal_slot_store.dart';
import 'package:opennutritracker/features/food_library/data/food_photo_store.dart';
import 'package:opennutritracker/features/food_library/data/nutrition_label_ai_service.dart';
import 'package:opennutritracker/features/food_library/presentation/widgets/edit_food_addon_sheet.dart';
import 'package:opennutritracker/features/food_library/presentation/widgets/food_cover_avatar.dart';
import 'package:opennutritracker/features/supplies/data/supplies_repository.dart';

enum _DuplicateNameAction { overwriteExisting, saveWithSuggestedName, cancel }

/// 详细自定义食物 / 运动补给品录入页（一次配置，永久复用）：
/// - 支持「按每 100g/ml」与「按每份（如 1勺 30g）」双录入模式，自动折算
/// - 支持国产包装表「千焦 (kJ)」一键自动 ÷ 4.184 转千卡
/// - 支持扫码自动查营养表并回填微调、多组常用份量单位、进阶营养成分与补给品微量元素
class EditCustomFoodPage extends StatefulWidget {
  final FoodLibraryItem? editing;
  final bool defaultSupplement;
  final String? scanBanner;

  const EditCustomFoodPage({
    super.key,
    this.editing,
    this.defaultSupplement = false,
    this.scanBanner,
  });

  @override
  State<EditCustomFoodPage> createState() => _EditCustomFoodPageState();
}

class _EditCustomFoodPageState extends State<EditCustomFoodPage> {
  static const _categories = [
    '补给品',
    '快餐菜肴',
    '主食谷薯',
    '肉蛋奶',
    '蔬菜水果',
    '饮品零食',
    '调味酱料',
    '自定义',
  ];
  static const _timingTags = ['练前', '练中', '练后', '随餐', '睡前'];

  late final TextEditingController _nameCtrl;
  late final TextEditingController _brandCtrl;
  late final TextEditingController _barcodeCtrl;
  late final TextEditingController _notesCtrl;

  // 营养素输入（根据 _inputByServing 决定代表「每份」还是「每100g/ml」）
  late final TextEditingController _servingSizeForInputCtrl;
  late final TextEditingController _servingLabelForInputCtrl;
  late final TextEditingController _energyCtrl;
  late final TextEditingController _proteinCtrl;
  late final TextEditingController _carbsCtrl;
  late final TextEditingController _fatCtrl;

  // 进阶营养素（选填）
  late final TextEditingController _fiberCtrl;
  late final TextEditingController _sugarsCtrl;
  late final TextEditingController _satFatCtrl;
  late final TextEditingController _sodiumCtrl;

  late String _category;
  String _baseUnit = 'g';
  bool _inputByServing = false;
  bool _energyInKj = false;
  bool _showAdvanced = false;
  bool _pinFavorite = false;
  String? _timingTag;
  final Set<IntakeTypeEntity> _mealSlots = <IntakeTypeEntity>{};
  String? _existingPhotoAbsPath;
  String? _pendingPhotoSourcePath;
  bool _removeExistingPhoto = false;
  bool _savedSuccessfully = false;
  int _photoRevision = 0;
  final List<FoodServingOption> _servings = [];
  final List<FoodAddonOption> _addons = [];
  final Map<String, String> _micronutrients = {};
  double _microBaseGrams = 100.0;
  String? _bannerText;
  bool _saving = false;

  static const _microPresets = [
    ('维D', '2000 IU'),
    ('维C', '500 mg'),
    ('维B族', '1 粒'),
    ('钙', '300 mg'),
    ('铁', '15 mg'),
    ('锌', '15 mg'),
    ('镁', '200 mg'),
    ('钾', '200 mg'),
    ('Omega-3', '1000 mg'),
    ('肌酸', '5 g'),
    ('咖啡因', '200 mg'),
  ];

  bool get _isSupplement => _category == '补给品';

  @override
  void initState() {
    super.initState();
    _bannerText = widget.scanBanner;
    final e = widget.editing;
    _category = e != null
        ? (_categories.contains(e.category) ? e.category : '自定义')
        : (widget.defaultSupplement ? '补给品' : '快餐菜肴');
    _baseUnit = e?.baseUnit ?? 'g';
    _timingTag = e?.timingTag;
    _inputByServing = e == null && widget.defaultSupplement;

    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _brandCtrl = TextEditingController(text: e?.brand ?? '');
    _barcodeCtrl = TextEditingController(text: e?.barcode ?? '');
    _notesCtrl = TextEditingController(text: e?.notes ?? '');

    _servingLabelForInputCtrl = TextEditingController(
      text: e?.primaryServing?.label ?? (widget.defaultSupplement ? '1勺' : '1份'),
    );
    _servingSizeForInputCtrl = TextEditingController(
      text: e?.primaryServing != null
          ? _fmtNum(e!.primaryServing!.grams)
          : (widget.defaultSupplement ? '30' : '100'),
    );

    _energyCtrl = TextEditingController(
      text: e != null ? e.kcal100.toStringAsFixed(0) : '',
    );
    _proteinCtrl = TextEditingController(
      text: e != null ? _fmtNum(e.protein100) : '',
    );
    _carbsCtrl = TextEditingController(
      text: e != null ? _fmtNum(e.carbs100) : '',
    );
    _fatCtrl = TextEditingController(
      text: e != null ? _fmtNum(e.fat100) : '',
    );

    _fiberCtrl = TextEditingController(
      text: e?.fiber100 != null ? _fmtNum(e!.fiber100!) : '',
    );
    _sugarsCtrl = TextEditingController(
      text: e?.sugars100 != null ? _fmtNum(e!.sugars100!) : '',
    );
    _satFatCtrl = TextEditingController(
      text: e?.saturatedFat100 != null ? _fmtNum(e!.saturatedFat100!) : '',
    );
    _sodiumCtrl = TextEditingController(
      text: e?.sodiumMg100 != null ? _fmtNum(e!.sodiumMg100!) : '',
    );

    if (e != null) {
      _servings.addAll(e.servings);
      _addons.addAll(e.addons);
      _micronutrients.addAll(e.micronutrients);
      _microBaseGrams = e.effectiveMicroBaseGrams;
      if (e.fiber100 != null ||
          e.sugars100 != null ||
          e.saturatedFat100 != null ||
          e.sodiumMg100 != null) {
        _showAdvanced = true;
      }
    } else if (widget.defaultSupplement) {
      _microBaseGrams = 30.0;
    }

    if (e != null && e.id.isNotEmpty) {
      _loadExistingExtras(e.id);
    }
  }

  Future<void> _loadExistingExtras(String foodId) async {
    final results = await Future.wait([
      FoodPhotoStore.instance.getRelativePath(foodId),
      FoodPhotoStore.instance.getDocsDirPath(),
      FoodMealSlotStore.instance.getSlots(foodId),
    ]);
    if (!mounted) return;
    final rel = results[0] as String?;
    final docsDir = results[1] as String;
    final slots = results[2] as Set<IntakeTypeEntity>;
    final abs = FoodPhotoStore.resolveAbsolutePath(docsDir, rel);
    setState(() {
      _existingPhotoAbsPath = abs;
      _mealSlots
        ..clear()
        ..addAll(slots);
    });
  }

  String? get _effectivePreviewPhotoPath {
    if (_pendingPhotoSourcePath != null) return _pendingPhotoSourcePath;
    if (_removeExistingPhoto) return null;
    return _existingPhotoAbsPath;
  }

  Future<void> _deleteTempPendingPhoto(String? path) async {
    if (path == null || path.isEmpty) return;
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  Future<void> _pickCoverPhoto() async {
    final hasPhoto = _effectivePreviewPhotoPath != null;
    final title =
        _nameCtrl.text.trim().isNotEmpty ? _nameCtrl.text.trim() : '该食物';
    final action = await FoodPhotoActions.showPickSheet(
      context,
      title: title,
      hasPhoto: hasPhoto,
    );
    if (action == null || !mounted) return;
    if (action == FoodPhotoSheetAction.remove) {
      final oldPending = _pendingPhotoSourcePath;
      setState(() {
        _pendingPhotoSourcePath = null;
        _removeExistingPhoto = true;
        _photoRevision++;
      });
      await _deleteTempPendingPhoto(oldPending);
      return;
    }
    final source = action == FoodPhotoSheetAction.camera
        ? ImageSource.camera
        : ImageSource.gallery;
    final picked = await FoodPhotoActions.pickImage(source);
    if (picked == null || !mounted) return;
    final oldPending = _pendingPhotoSourcePath;
    setState(() {
      _pendingPhotoSourcePath = picked.path;
      _removeExistingPhoto = false;
      _photoRevision++;
    });
    if (oldPending != null && oldPending != picked.path) {
      await _deleteTempPendingPhoto(oldPending);
    }
  }

  static String _mealSlotLabel(IntakeTypeEntity t) => switch (t) {
        IntakeTypeEntity.breakfast => '早餐',
        IntakeTypeEntity.lunch => '午餐',
        IntakeTypeEntity.dinner => '晚餐',
        IntakeTypeEntity.snack => '加餐',
      };

  @override
  void dispose() {
    _nameCtrl.dispose();
    _brandCtrl.dispose();
    _barcodeCtrl.dispose();
    _notesCtrl.dispose();
    _servingSizeForInputCtrl.dispose();
    _servingLabelForInputCtrl.dispose();
    _energyCtrl.dispose();
    _proteinCtrl.dispose();
    _carbsCtrl.dispose();
    _fatCtrl.dispose();
    _fiberCtrl.dispose();
    _sugarsCtrl.dispose();
    _satFatCtrl.dispose();
    _sodiumCtrl.dispose();
    if (!_savedSuccessfully && _pendingPhotoSourcePath != null) {
      _deleteTempPendingPhoto(_pendingPhotoSourcePath);
    }
    super.dispose();
  }

  String _fmtNum(double v) {
    if ((v - v.roundToDouble()).abs() < 0.005) return v.round().toString();
    return v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  }

  /// 将当前微量元素按比例放缩到目标基准克数/毫升数。
  void _rescaleMicronutrientsTo(double targetBase) {
    if (targetBase <= 0) return;
    if (_micronutrients.isNotEmpty &&
        _microBaseGrams > 0 &&
        (targetBase - _microBaseGrams).abs() > 0.001) {
      final factor = targetBase / _microBaseGrams;
      for (final key in _micronutrients.keys.toList()) {
        _micronutrients[key] =
            MicroDoseParser.scale(_micronutrients[key]!, factor);
      }
    }
    _microBaseGrams = targetBase;
  }

  /// 切换「按每 100g」与「按每份」录入时，同步按比例换算营养表输入框数值。
  void _rescaleMacroField(TextEditingController ctrl, double factor) {
    final v = _parseOpt(ctrl);
    if (v == null || v <= 0) return;
    ctrl.text = _fmtNum(v * factor);
  }

  /// 构建微量元素可选基准列表（100g + 所有常用份量，自动去重）。
  List<({String label, double grams})> _buildMicroBaseOptions() {
    final options = <({String label, double grams})>[
      (label: '每 100$_baseUnit', grams: 100.0),
    ];
    void addOpt(String label, double grams) {
      if (grams <= 0) return;
      if (options.any((o) => (o.grams - grams).abs() < 0.005)) return;
      options.add((label: '每 $label (${_fmtNum(grams)}$_baseUnit)', grams: grams));
    }

    for (final s in _servings) {
      addOpt(s.label, s.grams);
    }
    if (_inputByServing) {
      final sg = _parse(_servingSizeForInputCtrl);
      final sl = _servingLabelForInputCtrl.text.trim();
      if (sg > 0) {
        addOpt(sl.isNotEmpty ? sl : '1份', sg);
      }
    }
    return options;
  }

  String _currentMicroBaseLabel() {
    if ((_microBaseGrams - 100.0).abs() < 0.005) {
      return '每 100$_baseUnit';
    }
    for (final s in _servings) {
      if ((s.grams - _microBaseGrams).abs() < 0.005) {
        return '每 ${s.label} (${_fmtNum(s.grams)}$_baseUnit)';
      }
    }
    final sg = _parse(_servingSizeForInputCtrl);
    final sl = _servingLabelForInputCtrl.text.trim();
    if (sg > 0 && (sg - _microBaseGrams).abs() < 0.005 && sl.isNotEmpty) {
      return '每 $sl (${_fmtNum(sg)}$_baseUnit)';
    }
    return '每 ${_fmtNum(_microBaseGrams)}$_baseUnit';
  }

  double _parse(TextEditingController c) =>
      double.tryParse(c.text.trim().replaceAll(',', '.')) ?? 0.0;

  double? _parseOpt(TextEditingController c) {
    final t = c.text.trim();
    if (t.isEmpty) return null;
    return double.tryParse(t.replaceAll(',', '.'));
  }

  Future<void> _addServingDialog() async {
    final labelCtrl = TextEditingController(
      text: _isSupplement ? '1勺' : '1碗',
    );
    final gramsCtrl = TextEditingController(
      text: _isSupplement ? '30' : '200',
    );
    final result = await showDialog<FoodServingOption>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('添加常用份量'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: labelCtrl,
              decoration: const InputDecoration(
                labelText: '份量名称',
                hintText: '如 1勺 / 1袋 / 1碗 / 1个 / 1瓶',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: gramsCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: '对应重量/体积',
                suffixText: _baseUnit,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final l = labelCtrl.text.trim();
              final g = double.tryParse(gramsCtrl.text.trim()) ?? 0;
              if (l.isNotEmpty && g > 0) {
                Navigator.of(ctx).pop(FoodServingOption(label: l, grams: g));
              }
            },
            child: const Text('添加'),
          ),
        ],
      ),
    );
    labelCtrl.dispose();
    gramsCtrl.dispose();
    if (result != null) {
      setState(() {
        final wasEmpty = _servings.isEmpty;
        _servings.add(result);
        // 添加首个常用份量时，同步到上方「按每份」输入框；若当前微量元素以 100g 为基准，自动按该份量放缩
        if (wasEmpty || !_inputByServing) {
          _servingLabelForInputCtrl.text = result.label;
          _servingSizeForInputCtrl.text = _fmtNum(result.grams);
        }
        if ((_microBaseGrams - 100.0).abs() < 0.005 &&
            (result.grams - 100.0).abs() > 0.005) {
          _rescaleMicronutrientsTo(result.grams);
        }
      });
    }
  }

  FoodLibraryItem _draftBaseItemForAddon() {
    final scale = _inputByServing
        ? (100.0 / (_parse(_servingSizeForInputCtrl).clamp(0.1, 10000.0)))
        : 1.0;
    final p100 = _parse(_proteinCtrl) * scale;
    final c100 = _parse(_carbsCtrl) * scale;
    final f100 = _parse(_fatCtrl) * scale;
    var rawE = _parse(_energyCtrl);
    if (_energyInKj && rawE > 0) rawE = rawE / 4.184;
    var k100 = rawE * scale;
    if (k100 <= 0 && (p100 > 0 || c100 > 0 || f100 > 0)) {
      k100 = (p100 * 4 + c100 * 4 + f100 * 9).roundToDouble();
    }
    final fiberOpt = _parseOpt(_fiberCtrl);
    final sugarsOpt = _parseOpt(_sugarsCtrl);
    final satFatOpt = _parseOpt(_satFatCtrl);
    final sodiumOpt = _parseOpt(_sodiumCtrl);
    return FoodLibraryItem(
      id: widget.editing?.id ?? 'draft_base',
      name: _nameCtrl.text.trim().isNotEmpty ? _nameCtrl.text.trim() : '基底食物',
      category: _category,
      baseUnit: _baseUnit,
      kcal100: k100,
      protein100: p100,
      carbs100: c100,
      fat100: f100,
      fiber100: fiberOpt != null ? fiberOpt * scale : null,
      sugars100: sugarsOpt != null ? sugarsOpt * scale : null,
      saturatedFat100: satFatOpt != null ? satFatOpt * scale : null,
      sodiumMg100: sodiumOpt != null ? sodiumOpt * scale : null,
    );
  }

  double _defaultBaseGramsForAddon() {
    if (_inputByServing) {
      final sg = _parse(_servingSizeForInputCtrl);
      if (sg > 0) return sg;
    }
    if (_servings.isNotEmpty && _servings.first.grams > 0) {
      return _servings.first.grams;
    }
    return 100.0;
  }

  Future<void> _openAddonEditor({int? editIndex}) async {
    HapticFeedback.lightImpact();
    final editing = editIndex != null ? _addons[editIndex] : null;
    final result = await showModalBottomSheet<FoodAddonOption>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => EditFoodAddonSheet(
        baseItem: _draftBaseItemForAddon(),
        defaultBaseGrams: _defaultBaseGramsForAddon(),
        editing: editing,
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      if (editIndex != null) {
        _addons[editIndex] = result;
      } else {
        _addons.add(result);
      }
    });
  }

  Future<void> _addMicroDialog({String? initialName, String? initialDose}) async {
    final nameCtrl = TextEditingController(text: initialName ?? '');
    final doseCtrl = TextEditingController(text: initialDose ?? '');
    final res = await showDialog<(String, String)>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('添加微量元素 / 核心成分'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(
                labelText: '成分名称',
                hintText: '如 维D / Omega-3 / 镁 / 辅酶Q10',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: doseCtrl,
              decoration: InputDecoration(
                labelText: '${_currentMicroBaseLabel()}含量与单位',
                hintText: '如 2000 IU / 1000 mg / 5 g',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final k = nameCtrl.text.trim();
              final v = doseCtrl.text.trim();
              if (k.isNotEmpty && v.isNotEmpty) {
                Navigator.of(ctx).pop((k, v));
              }
            },
            child: const Text('添加'),
          ),
        ],
      ),
    );
    nameCtrl.dispose();
    doseCtrl.dispose();
    if (res != null) {
      setState(() => _micronutrients[res.$1] = res.$2);
    }
  }

  Future<void> _scanAndFill() async {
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
              title: const Text('拍摄包装营养成分表'),
              subtitle: const Text('AI 自动识别热量、三大营养素与微量元素'),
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
      Navigator.of(context).pop(); // 关闭 loading
      setState(() {
        if (d.name.isNotEmpty) _nameCtrl.text = d.name;
        if (d.brand != null && d.brand!.isNotEmpty) _brandCtrl.text = d.brand!;
        if (_categories.contains(d.category)) _category = d.category;
        _baseUnit = d.baseUnit;
        _inputByServing = false;
        _energyInKj = false;
        _energyCtrl.text = d.kcal100.toStringAsFixed(0);
        _proteinCtrl.text = _fmtNum(d.protein100);
        _carbsCtrl.text = _fmtNum(d.carbs100);
        _fatCtrl.text = _fmtNum(d.fat100);
        if (d.fiber100 != null) _fiberCtrl.text = _fmtNum(d.fiber100!);
        if (d.sugars100 != null) _sugarsCtrl.text = _fmtNum(d.sugars100!);
        if (d.saturatedFat100 != null) _satFatCtrl.text = _fmtNum(d.saturatedFat100!);
        if (d.sodiumMg100 != null) _sodiumCtrl.text = _fmtNum(d.sodiumMg100!);
        if (d.fiber100 != null ||
            d.sugars100 != null ||
            d.saturatedFat100 != null ||
            d.sodiumMg100 != null) {
          _showAdvanced = true;
        }
        if (d.servings.isNotEmpty) {
          _servings
            ..clear()
            ..addAll(d.servings);
          _servingLabelForInputCtrl.text = d.servings.first.label;
          _servingSizeForInputCtrl.text = _fmtNum(d.servings.first.grams);
        }
        if (d.micronutrients.isNotEmpty) {
          _micronutrients
            ..clear()
            ..addAll(d.micronutrients);
          _microBaseGrams = d.effectiveMicroBaseGrams;
        }
        if (d.timingTag != null && _timingTags.contains(d.timingTag)) {
          _timingTag = d.timingTag;
        }
        _bannerText = 'AI 已自动识别并回填营养表，核对微调后点「保存」即可';
      });
    } catch (e) {
      if (!mounted) return;
      Navigator.of(context).pop(); // 关闭 loading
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
    }
  }

  String _briefSummaryOf(FoodLibraryItem item) {
    final parts = <String>[];
    if (item.brand != null && item.brand!.trim().isNotEmpty) {
      parts.add(item.brand!.trim());
    }
    final primary = item.primaryServing;
    if (primary != null && primary.grams > 0) {
      final kcal = (item.kcal100 * primary.grams / 100.0).round();
      parts.add('$kcal千卡/${primary.label}(${_fmtNum(primary.grams)}${item.baseUnit})');
    } else {
      parts.add('${item.kcal100.round()}千卡/100${item.baseUnit}');
    }
    if (item.micronutrients.isNotEmpty) {
      parts.add(
        item.micronutrients.entries
            .take(2)
            .map((e) => '${e.key} ${e.value}')
            .join(' · '),
      );
    }
    return parts.join(' · ');
  }

  Future<_DuplicateNameAction?> _showDuplicateNameDialog({
    required String name,
    required List<FoodLibraryItem> duplicates,
    required String suggestedName,
  }) {
    final primaryExisting = duplicates.first;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    return showDialog<_DuplicateNameAction>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('已有同名自建条目'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '你的自建食物库里已有${duplicates.length > 1 ? ' ${duplicates.length} 条' : ''}「$name」：',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 8),
              for (final dup in duplicates.take(3))
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: palette.surfaceMuted,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        dup.name,
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _briefSummaryOf(dup),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: palette.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 4),
              Text(
                '为避免同名混淆，建议覆盖更新原条目（保留收藏与日用绑定），或加上品牌/规格区分：',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: palette.textMuted,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () =>
                Navigator.of(ctx).pop(_DuplicateNameAction.cancel),
            child: const Text('返回改名'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx)
                .pop(_DuplicateNameAction.saveWithSuggestedName),
            child: Text('存为「$suggestedName」'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(ctx).pop(_DuplicateNameAction.overwriteExisting),
            child: Text(
              duplicates.length == 1
                  ? '覆盖原条目'
                  : '覆盖「${primaryExisting.brand?.trim().isNotEmpty == true ? primaryExisting.brand!.trim() : '最近那条'}」',
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty || _saving) return;

    setState(() => _saving = true);
    HapticFeedback.lightImpact();

    final scale = _inputByServing
        ? (100.0 / (_parse(_servingSizeForInputCtrl).clamp(0.1, 10000.0)))
        : 1.0;

    final protein100 = _parse(_proteinCtrl) * scale;
    final carbs100 = _parse(_carbsCtrl) * scale;
    final fat100 = _parse(_fatCtrl) * scale;

    var rawEnergy = _parse(_energyCtrl);
    if (_energyInKj && rawEnergy > 0) {
      rawEnergy = rawEnergy / 4.184;
    }
    var kcal100 = rawEnergy * scale;
    if (kcal100 <= 0 && (protein100 > 0 || carbs100 > 0 || fat100 > 0)) {
      kcal100 = (protein100 * 4 + carbs100 * 4 + fat100 * 9).roundToDouble();
    }

    final fiberOpt = _parseOpt(_fiberCtrl);
    final sugarsOpt = _parseOpt(_sugarsCtrl);
    final satFatOpt = _parseOpt(_satFatCtrl);
    final sodiumOpt = _parseOpt(_sodiumCtrl);

    // 若选择了按份录入，自动把该份量加入常用份量首位（避免重复）
    final finalServings = List<FoodServingOption>.from(_servings);
    if (_inputByServing) {
      final sg = _parse(_servingSizeForInputCtrl);
      final sl = _servingLabelForInputCtrl.text.trim().isNotEmpty
          ? _servingLabelForInputCtrl.text.trim()
          : '1份';
      if (sg > 0 && !finalServings.any((s) => s.label == sl && (s.grams - sg).abs() < 0.1)) {
        finalServings.insert(0, FoodServingOption(label: sl, grams: sg));
      }
    }

    final brand =
        _brandCtrl.text.trim().isNotEmpty ? _brandCtrl.text.trim() : null;
    var finalName = name;
    var id = widget.editing?.id ?? 'user_food_${IdGenerator.getUniqueID()}';
    String? oldEditingIdToRemove;

    // 入口防重：保存前检测是否存在同名自建食物，支持一键覆盖原条目或自动带品牌/规格区分另存
    final duplicates = await CnFoodDataSource.instance.findCustomFoodsByName(
      name,
      excludeId: widget.editing?.id,
    );
    if (duplicates.isNotEmpty) {
      if (!mounted) return;
      final suggestedName =
          await CnFoodDataSource.instance.suggestUniqueCustomName(
        name,
        brand: brand,
        servingLabel:
            finalServings.isNotEmpty ? finalServings.first.label : null,
        excludeId: widget.editing?.id,
      );
      if (!mounted) return;
      final action = await _showDuplicateNameDialog(
        name: name,
        duplicates: duplicates,
        suggestedName: suggestedName,
      );
      if (!mounted) return;
      if (action == null || action == _DuplicateNameAction.cancel) {
        setState(() => _saving = false);
        return;
      }
      if (action == _DuplicateNameAction.overwriteExisting) {
        final target = duplicates.first;
        if (widget.editing != null && widget.editing!.id != target.id) {
          oldEditingIdToRemove = widget.editing!.id;
        }
        id = target.id;
      } else if (action == _DuplicateNameAction.saveWithSuggestedName) {
        finalName = suggestedName;
        _nameCtrl.text = suggestedName;
      }
    }

    final item = FoodLibraryItem(
      id: id,
      name: finalName,
      category: _category,
      brand: brand,
      barcode: _barcodeCtrl.text.trim().isNotEmpty ? _barcodeCtrl.text.trim() : null,
      baseUnit: _baseUnit,
      kcal100: double.parse(kcal100.toStringAsFixed(1)),
      protein100: double.parse(protein100.toStringAsFixed(1)),
      carbs100: double.parse(carbs100.toStringAsFixed(1)),
      fat100: double.parse(fat100.toStringAsFixed(1)),
      fiber100: fiberOpt != null ? double.parse((fiberOpt * scale).toStringAsFixed(1)) : null,
      sugars100: sugarsOpt != null ? double.parse((sugarsOpt * scale).toStringAsFixed(1)) : null,
      saturatedFat100:
          satFatOpt != null ? double.parse((satFatOpt * scale).toStringAsFixed(1)) : null,
      sodiumMg100:
          sodiumOpt != null ? double.parse((sodiumOpt * scale).toStringAsFixed(1)) : null,
      servings: finalServings,
      addons: List<FoodAddonOption>.from(_addons),
      micronutrients: {
        for (final entry in _micronutrients.entries)
          entry.key: MicroDoseParser.normalize(entry.value),
      },
      microBaseGrams: _microBaseGrams,
      timingTag: _isSupplement ? _timingTag : null,
      notes: _notesCtrl.text.trim().isNotEmpty ? _notesCtrl.text.trim() : null,
      isUserCustom: true,
      isSupplement: _isSupplement,
    );

    await CnFoodDataSource.instance.upsertCustomFood(item);
    if (_pendingPhotoSourcePath != null) {
      await FoodPhotoStore.instance.saveFromFile(
        foodId: id,
        sourcePath: _pendingPhotoSourcePath!,
        deleteSource: true,
      );
      _pendingPhotoSourcePath = null;
      FoodPhotoActions.evictImageCache();
    } else if (_removeExistingPhoto) {
      await FoodPhotoStore.instance.remove(id);
      FoodPhotoActions.evictImageCache();
    }
    await FoodMealSlotStore.instance.setSlots(id, _mealSlots);

    if (oldEditingIdToRemove != null) {
      await SuppliesRepository().remapLinkedFoodId(
        fromFoodIds: [oldEditingIdToRemove],
        toFoodId: id,
      );
      await CnFoodDataSource.instance.mergeDuplicateCustomFood(
        keepId: id,
        removeIds: [oldEditingIdToRemove],
      );
    }
    if (_pinFavorite) {
      final favs = await CnFoodDataSource.instance.getFavoriteIds();
      if (!favs.contains(id)) {
        await CnFoodDataSource.instance.toggleFavorite(id);
      }
    }
    _savedSuccessfully = true;
    if (!mounted) return;
    Navigator.of(context).pop(item);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    InputDecoration dec(String label, {String? suffix, String? hint}) => InputDecoration(
          labelText: label,
          hintText: hint,
          suffixText: suffix,
          filled: true,
          fillColor: palette.surfaceMuted,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide.none,
          ),
        );

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.editing == null ? '添加到食物库' : '编辑自建食物'),
        actions: [
          IconButton(
            tooltip: '拍营养成分表 AI 自动填表',
            onPressed: _scanAndFill,
            icon: const Icon(Icons.document_scanner_outlined, size: 22),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              onPressed: _saving ? null : _save,
              style: FilledButton.styleFrom(
                minimumSize: const Size(68, 36),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text('保存', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        children: [
          if (_bannerText != null) ...[
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: isDark ? 0.18 : 0.12),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  Icon(Icons.qr_code_scanner_rounded, size: 17, color: scheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _bannerText!,
                      style: text.labelMedium?.copyWith(color: scheme.primary),
                    ),
                  ),
                ],
              ),
            ),
          ],
          // 1. 基础信息卡
          AppCard(
            borderRadius: 20,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('基础信息', style: text.titleSmall),
                const SizedBox(height: 12),
                // 紧凑封面实拍图选择器（拍照 / 相册 / 移除）
                Row(
                  children: [
                    Semantics(
                      identifier: 'food-library-edit-photo',
                      button: true,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: _pickCoverPhoto,
                        child: FoodCoverAvatar(
                          category: _category,
                          isSupplement: _isSupplement,
                          absPhotoPath: _effectivePreviewPhotoPath,
                          size: 64,
                          borderRadius: 14,
                          showEmptyCameraBadge: true,
                          photoRevision: _photoRevision,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _effectivePreviewPhotoPath != null
                                ? '已添加食物实拍图'
                                : '添加食物实拍图（选填）',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.labelLarge?.copyWith(
                              color: palette.textStrong,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '拍照或从相册选一张，在食物库一眼就能认出',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: text.labelSmall?.copyWith(
                              color: palette.textMuted,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              OutlinedButton.icon(
                                onPressed: _pickCoverPhoto,
                                style: OutlinedButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.photo_camera_outlined,
                                  size: 15,
                                ),
                                label: Text(
                                  _effectivePreviewPhotoPath != null
                                      ? '更换图片'
                                      : '拍照 / 相册',
                                ),
                              ),
                              if (_effectivePreviewPhotoPath != null)
                                TextButton(
                                  onPressed: () async {
                                    final oldPending = _pendingPhotoSourcePath;
                                    setState(() {
                                      _pendingPhotoSourcePath = null;
                                      _removeExistingPhoto = true;
                                      _photoRevision++;
                                    });
                                    await _deleteTempPendingPhoto(oldPending);
                                  },
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    foregroundColor: scheme.error,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                  ),
                                  child: const Text('移除'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _nameCtrl,
                  decoration: dec('食物 / 补给品名称 *', hint: '例如：ON乳清蛋白粉 / 山姆烤鸡腿'),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      flex: 6,
                      child: TextField(
                        controller: _brandCtrl,
                        decoration: dec('品牌 / 店铺（选填）', hint: '如 瑞幸 / 食堂'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 4,
                      child: SegmentedButton<String>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(value: 'g', label: Text('克 g')),
                          ButtonSegment(value: 'ml', label: Text('毫升 ml')),
                        ],
                        selected: {_baseUnit},
                        onSelectionChanged: (s) {
                          HapticFeedback.selectionClick();
                          setState(() => _baseUnit = s.first);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text('分类', style: text.labelSmall?.copyWith(color: palette.textMuted)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: _categories.map((cat) {
                    final selected = _category == cat;
                    return ChoiceChip(
                      label: Text(cat),
                      selected: selected,
                      onSelected: (_) {
                        HapticFeedback.selectionClick();
                        setState(() {
                          _category = cat;
                          if (cat == '补给品' && widget.editing == null) {
                            _inputByServing = true;
                            _servingLabelForInputCtrl.text = '1勺';
                            _servingSizeForInputCtrl.text = '30';
                            if (_micronutrients.isEmpty) {
                              _microBaseGrams = 30.0;
                            }
                          }
                        });
                      },
                      selectedColor: scheme.primary.withValues(alpha: 0.22),
                    );
                  }).toList(),
                ),
                if (_isSupplement) ...[
                  const SizedBox(height: 12),
                  Text('服用时机（补给品选填）',
                      style: text.labelSmall?.copyWith(color: palette.textMuted)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: _timingTags.map((tag) {
                      final selected = _timingTag == tag;
                      return ChoiceChip(
                        label: Text(tag),
                        selected: selected,
                        onSelected: (_) {
                          HapticFeedback.selectionClick();
                          setState(() => _timingTag = selected ? null : tag);
                        },
                        selectedColor: palette.fatColor.withValues(alpha: 0.22),
                      );
                    }).toList(),
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  '常吃时段（多选，打开食物库对应餐次优先展示）',
                  style: text.labelSmall?.copyWith(color: palette.textMuted),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: IntakeTypeEntity.values.map((slot) {
                    final selected = _mealSlots.contains(slot);
                    return Semantics(
                      identifier:
                          'food-library-edit-slot-${FoodMealSlotStore.encodeSlot(slot)}',
                      child: FilterChip(
                        label: Text(_mealSlotLabel(slot)),
                        selected: selected,
                        onSelected: (v) {
                          HapticFeedback.selectionClick();
                          setState(() {
                            if (v) {
                              _mealSlots.add(slot);
                            } else {
                              _mealSlots.remove(slot);
                            }
                          });
                        },
                        selectedColor: scheme.primary.withValues(alpha: 0.22),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 2. 营养成分表录入卡（支持每100g/ml vs 每份 + kcal/kJ 切换）
          AppCard(
            borderRadius: 20,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text('营养成分表', style: text.titleSmall),
                    const Spacer(),
                    // 千卡 / 千焦 切换（直接抄中国包装表 kJ）
                    SegmentedButton<bool>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: false, label: Text('千卡')),
                        ButtonSegment(value: true, label: Text('千焦 kJ')),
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
                // 录入基准切换：每100g/ml vs 每份（1勺/1袋/1粒），切换时自动同步换算微量元素
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(value: false, label: Text('按每 100$_baseUnit 录入')),
                    const ButtonSegment(value: true, label: Text('按每份（勺/袋/粒）录入')),
                  ],
                  selected: {_inputByServing},
                  onSelectionChanged: (s) {
                    HapticFeedback.selectionClick();
                    final toServing = s.first;
                    if (toServing == _inputByServing) return;
                    final servingG = _parse(_servingSizeForInputCtrl);
                    final oldMacroBase =
                        (_inputByServing && servingG > 0) ? servingG : 100.0;
                    final targetBase =
                        (toServing && servingG > 0) ? servingG : 100.0;
                    final macroFactor = targetBase / oldMacroBase;
                    setState(() {
                      _rescaleMacroField(_energyCtrl, macroFactor);
                      _rescaleMacroField(_proteinCtrl, macroFactor);
                      _rescaleMacroField(_carbsCtrl, macroFactor);
                      _rescaleMacroField(_fatCtrl, macroFactor);
                      _rescaleMacroField(_fiberCtrl, macroFactor);
                      _rescaleMacroField(_sugarsCtrl, macroFactor);
                      _rescaleMacroField(_satFatCtrl, macroFactor);
                      _rescaleMacroField(_sodiumCtrl, macroFactor);
                      _rescaleMicronutrientsTo(targetBase);
                      _inputByServing = toServing;
                    });
                  },
                ),
                if (_inputByServing) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _servingLabelForInputCtrl,
                          onChanged: (_) => setState(() {}),
                          decoration: dec('份量单位', hint: '如 1勺 / 1袋 / 1粒'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _servingSizeForInputCtrl,
                          keyboardType:
                              const TextInputType.numberWithOptions(decimal: true),
                          onChanged: (_) {
                            final g = _parse(_servingSizeForInputCtrl);
                            setState(() {
                              if (_micronutrients.isEmpty && g > 0) {
                                _microBaseGrams = g;
                              }
                            });
                          },
                          onEditingComplete: () {
                            final g = _parse(_servingSizeForInputCtrl);
                            if (g > 0) {
                              setState(() => _rescaleMicronutrientsTo(g));
                            }
                            FocusScope.of(context).unfocus();
                          },
                          decoration: dec('每份净重', suffix: _baseUnit),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 10),
                TextField(
                  controller: _energyCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: dec(
                    _energyInKj ? '能量（包装表千焦 kJ，自动转千卡）' : '热量（留空按三大营养素自动算）',
                    suffix: _energyInKj ? 'kJ' : '千卡',
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _proteinCtrl,
                        keyboardType:
                            const TextInputType.numberWithOptions(decimal: true),
                        decoration: dec('蛋白质', suffix: 'g'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _carbsCtrl,
                        keyboardType:
                            const TextInputType.numberWithOptions(decimal: true),
                        decoration: dec('碳水', suffix: 'g'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _fatCtrl,
                        keyboardType:
                            const TextInputType.numberWithOptions(decimal: true),
                        decoration: dec('脂肪', suffix: 'g'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                // 进阶营养成分折叠区
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => setState(() => _showAdvanced = !_showAdvanced),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Text(
                          '进阶营养成分（纤维 / 糖 / 饱和脂肪 / 钠）',
                          style: text.labelMedium?.copyWith(color: scheme.primary),
                        ),
                        const Spacer(),
                        Icon(
                          _showAdvanced
                              ? Icons.keyboard_arrow_up_rounded
                              : Icons.keyboard_arrow_down_rounded,
                          size: 18,
                          color: scheme.primary,
                        ),
                      ],
                    ),
                  ),
                ),
                if (_showAdvanced) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _fiberCtrl,
                          keyboardType:
                              const TextInputType.numberWithOptions(decimal: true),
                          decoration: dec('膳食纤维', suffix: 'g'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _sugarsCtrl,
                          keyboardType:
                              const TextInputType.numberWithOptions(decimal: true),
                          decoration: dec('糖', suffix: 'g'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _satFatCtrl,
                          keyboardType:
                              const TextInputType.numberWithOptions(decimal: true),
                          decoration: dec('饱和脂肪', suffix: 'g'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _sodiumCtrl,
                          keyboardType:
                              const TextInputType.numberWithOptions(decimal: true),
                          decoration: dec('钠', suffix: 'mg'),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 3. 多组常用份量配置卡
          AppCard(
            borderRadius: 20,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text('常用份量单位', style: text.titleSmall),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: _addServingDialog,
                      icon: const Icon(Icons.add_rounded, size: 16),
                      label: const Text('添加份量'),
                    ),
                  ],
                ),
                if (_servings.isEmpty)
                  Text(
                    '可配置如「1勺 = 30g」「1碗 = 200g」「1根 = 60g」，以后记餐点一下就行',
                    style: text.bodySmall?.copyWith(color: palette.textMuted),
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (int i = 0; i < _servings.length; i++)
                        InputChip(
                          label: Text(
                            '${_servings[i].label} = ${_fmtNum(_servings[i].grams)}$_baseUnit',
                          ),
                          onDeleted: () => setState(() => _servings.removeAt(i)),
                        ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 3.2 口味 / 调料包（可选）
          AppCard(
            borderRadius: 20,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '口味 / 调料包（可选）',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleSmall,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Semantics(
                      identifier: 'food-library-add-addon',
                      child: TextButton.icon(
                        onPressed: () => _openAddonEditor(),
                        icon: const Icon(Icons.add_rounded, size: 16),
                        label: const Text('添加口味'),
                      ),
                    ),
                  ],
                ),
                if (_addons.isEmpty)
                  Text(
                    '基底相同、料包不同（如泡面/荞麦面/鸡胸肉）可挂载多款口味，记餐时勾选自动合算热量与钠',
                    style: text.bodySmall?.copyWith(color: palette.textMuted),
                  )
                else
                  Column(
                    children: [
                      for (int i = 0; i < _addons.length; i++) ...[
                        if (i > 0) const SizedBox(height: 6),
                        Material(
                          color: palette.surfaceMuted,
                          borderRadius: BorderRadius.circular(12),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => _openAddonEditor(editIndex: i),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          _addons[i].name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: text.labelLarge?.copyWith(
                                            color: palette.textStrong,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${_addons[i].grams > 0 ? '${_fmtNum(_addons[i].grams)}$_baseUnit · ' : ''}'
                                          '${_addons[i].kcal.round()}千卡 · 蛋${_fmtNum(_addons[i].protein)} 碳${_fmtNum(_addons[i].carbs)} 脂${_fmtNum(_addons[i].fat)}'
                                          '${_addons[i].sodiumMg != null ? ' · 钠${_addons[i].sodiumMg!.round()}mg' : ''}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: text.labelSmall?.copyWith(
                                            color: palette.textMuted,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: '删除口味',
                                    visualDensity: VisualDensity.compact,
                                    onPressed: () =>
                                        setState(() => _addons.removeAt(i)),
                                    icon: Icon(
                                      Icons.close_rounded,
                                      size: 17,
                                      color: palette.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 3.5 补给品微量元素与核心成分卡
          if (_isSupplement || _micronutrients.isNotEmpty) ...[
            AppCard(
              borderRadius: 20,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('微量元素与核心成分', style: text.titleSmall),
                            const SizedBox(height: 2),
                            Text(
                              '当前换算基准：${_currentMicroBaseLabel()}（点下方基准自动放缩）',
                              style: text.labelSmall?.copyWith(color: scheme.primary),
                            ),
                          ],
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => _addMicroDialog(),
                        icon: const Icon(Icons.add_rounded, size: 16),
                        label: const Text('自定义'),
                      ),
                    ],
                  ),
                  if (_buildMicroBaseOptions().length > 1) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: _buildMicroBaseOptions().map((opt) {
                        final selected =
                            (_microBaseGrams - opt.grams).abs() < 0.005;
                        return ChoiceChip(
                          label: Text(opt.label),
                          selected: selected,
                          onSelected: (_) {
                            HapticFeedback.selectionClick();
                            setState(() => _rescaleMicronutrientsTo(opt.grams));
                          },
                          selectedColor: scheme.primary.withValues(alpha: 0.2),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (_micronutrients.isNotEmpty) ...[
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _micronutrients.entries.map((e) {
                        return InputChip(
                          label: Text('${e.key} ${e.value}'),
                          onPressed: () => _addMicroDialog(
                            initialName: e.key,
                            initialDose: e.value,
                          ),
                          onDeleted: () =>
                              setState(() => _micronutrients.remove(e.key)),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 10),
                  ],
                  Text(
                    '点击快速添加常见微量元素：',
                    style: text.labelSmall?.copyWith(color: palette.textMuted),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: _microPresets.map((p) {
                      return ActionChip(
                        label: Text('+ ${p.$1}'),
                        onPressed: () => _addMicroDialog(
                          initialName: p.$1,
                          initialDose: p.$2,
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],

          // 4. 备注与常用置顶
          AppCard(
            borderRadius: 20,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _notesCtrl,
                  decoration: dec('备注（选填）', hint: '如 生重/熟重、去皮、无糖等'),
                ),
                const SizedBox(height: 6),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('加入常用收藏（在食物库置顶显示）'),
                  value: _pinFavorite,
                  onChanged: (v) => setState(() => _pinFavorite = v),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
