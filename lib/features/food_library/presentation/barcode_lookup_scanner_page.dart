import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:opennutritracker/core/utils/id_generator.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';
import 'package:opennutritracker/features/add_meal/data/repository/products_repository.dart';

/// 扫码查询结果：带回预填好的 [FoodLibraryItem]（无论是本地已存、Open Food Facts 查到，还是仅填好条码的草稿）。
class BarcodeScanDraftResult {
  final FoodLibraryItem draft;
  final bool foundNutrition;
  final bool alreadyInLibrary;

  const BarcodeScanDraftResult({
    required this.draft,
    required this.foundNutrition,
    this.alreadyInLibrary = false,
  });
}

/// 食物库专属扫码查营养表页面：
/// 扫商品条码 -> 自动查本地食物库 & Open Food Facts -> 带回完整营养数据跳转到「编辑食物」页微调保存。
class BarcodeLookupScannerPage extends StatefulWidget {
  const BarcodeLookupScannerPage({super.key});

  @override
  State<BarcodeLookupScannerPage> createState() =>
      _BarcodeLookupScannerPageState();
}

class _BarcodeLookupScannerPageState extends State<BarcodeLookupScannerPage> {
  late final MobileScannerController _controller;
  bool _processing = false;
  bool _torchOn = false;
  String? _statusText;

  @override
  void initState() {
    super.initState();
    _controller = MobileScannerController();
  }

  @override
  void dispose() {
    unawaited(_controller.dispose());
    super.dispose();
  }

  Future<void> _handleBarcode(String code) async {
    final trimmed = code.trim();
    if (_processing || trimmed.isEmpty) return;
    setState(() {
      _processing = true;
      _statusText = '正在查询条码 $trimmed ...';
    });
    HapticFeedback.mediumImpact();

    // 1. 先查本地自建食物库里是否已有该条码
    final customs = await CnFoodDataSource.instance.getCustomFoods();
    for (final c in customs) {
      if (c.barcode == trimmed) {
        if (!mounted) return;
        Navigator.of(context).pop(
          BarcodeScanDraftResult(
            draft: c,
            foundNutrition: true,
            alreadyInLibrary: true,
          ),
        );
        return;
      }
    }

    // 2. 查询 Open Food Facts 营养数据
    try {
      final meal = await locator<ProductsRepository>()
          .getOFFProductByBarcode(trimmed)
          .timeout(const Duration(seconds: 8));

      final n = meal.nutriments;
      final unit = (meal.mealUnit?.toLowerCase().contains('ml') ?? false)
          ? 'ml'
          : 'g';
      final servings = <FoodServingOption>[];
      if (meal.servingQuantity != null && meal.servingQuantity! > 0) {
        servings.add(
          FoodServingOption(
            label: '1份',
            grams: meal.servingQuantity!,
          ),
        );
      }

      final draft = FoodLibraryItem(
        id: 'user_food_${IdGenerator.getUniqueID()}',
        name: (meal.name?.trim().isNotEmpty == true) ? meal.name!.trim() : '',
        category: '饮品零食',
        brand: meal.brands?.trim().isNotEmpty == true ? meal.brands!.trim() : null,
        barcode: trimmed,
        baseUnit: unit,
        kcal100: n.energyKcal100 ?? 0,
        protein100: n.proteins100 ?? 0,
        carbs100: n.carbohydrates100 ?? 0,
        fat100: n.fat100 ?? 0,
        fiber100: n.fiber100,
        sugars100: n.sugars100,
        saturatedFat100: n.saturatedFat100,
        sodiumMg100: n.sodium100 != null ? n.sodium100! * 1000.0 : null,
        servings: servings,
        isUserCustom: true,
      );

      if (!mounted) return;
      Navigator.of(context).pop(
        BarcodeScanDraftResult(draft: draft, foundNutrition: true),
      );
      return;
    } catch (_) {
      // 未查到或离线：带回条码草稿让用户直接补充
      final draft = FoodLibraryItem(
        id: 'user_food_${IdGenerator.getUniqueID()}',
        name: '',
        category: '饮品零食',
        barcode: trimmed,
        kcal100: 0,
        protein100: 0,
        carbs100: 0,
        fat100: 0,
        isUserCustom: true,
      );
      if (!mounted) return;
      Navigator.of(context).pop(
        BarcodeScanDraftResult(draft: draft, foundNutrition: false),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('扫码获取营养数据'),
        actions: [
          IconButton(
            onPressed: () {
              _controller.toggleTorch();
              setState(() => _torchOn = !_torchOn);
            },
            icon: Icon(
              _torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded,
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: (capture) {
              if (_processing) return;
              for (final b in capture.barcodes) {
                final raw = b.rawValue;
                if (raw != null && raw.trim().isNotEmpty) {
                  _handleBarcode(raw);
                  break;
                }
              }
            },
          ),
          // 居中对焦框
          Center(
            child: Container(
              width: 260,
              height: 150,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: scheme.primary,
                  width: 2.5,
                ),
              ),
            ),
          ),
          // 底部提示条
          Positioned(
            left: 24,
            right: 24,
            bottom: 48,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (_processing) ...[
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Flexible(
                    child: Text(
                      _statusText ?? '将商品条形码对准取景框，自动查询营养表并支持微调',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
