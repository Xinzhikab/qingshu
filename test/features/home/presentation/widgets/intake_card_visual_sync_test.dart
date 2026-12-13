import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/presentation/widgets/intake_card.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/energy_unit_provider.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_nutriments_entity.dart';
import 'package:opennutritracker/features/food_library/data/food_photo_store.dart';
import 'package:opennutritracker/features/food_library/data/food_visual_lookup.dart';
import 'package:opennutritracker/features/food_library/presentation/widgets/food_cover_avatar.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:provider/provider.dart';

// 1x1 合法 PNG 字节，供 Image.file 解码测试
final Uint8List _validPngBytes = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

IntakeEntity _makeIntake({
  required String code,
  required String name,
}) {
  return IntakeEntity(
    id: 'intake_$code',
    unit: 'g',
    amount: 150,
    type: IntakeTypeEntity.lunch,
    dateTime: DateTime(2026, 12, 13, 12, 0),
    meal: MealEntity(
      code: code,
      name: name,
      url: null,
      mealQuantity: '100',
      mealUnit: 'g',
      servingQuantity: null,
      servingUnit: 'g',
      servingSize: '100 g',
      nutriments: MealNutrimentsEntity(
        energyKcal100: 200,
        carbohydrates100: 10,
        fat100: 5,
        proteins100: 25,
        sugars100: null,
        saturatedFat100: null,
        fiber100: null,
      ),
      source: MealSourceEntity.custom,
    ),
  );
}

Widget _wrapCard(
  IntakeEntity intake, {
  bool compact = true,
  Locale locale = const Locale('zh'),
}) {
  return ChangeNotifierProvider<EnergyUnitProvider>(
    create: (_) => EnergyUnitProvider(usesKilojoules: false),
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: const [
        S.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: S.supportedLocales,
      home: Scaffold(
        body: SizedBox(
          width: 360,
          child: IntakeCard(
            key: ValueKey('card_${intake.id}_$compact'),
            intake: intake,
            firstListElement: true,
            usesImperialUnits: false,
            compact: compact,
          ),
        ),
      ),
    ),
  );
}

void main() {
  late Directory tempDir;
  late Directory docsDir;
  late Box<String> customBox;
  late Box<bool> favBox;
  late Box<String> photoBox;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = Directory.systemTemp.createTempSync('intake_card_visual_test_');
    docsDir = Directory('${tempDir.path}${Platform.pathSeparator}docs')
      ..createSync(recursive: true);
    Hive.init(tempDir.path);
    final suffix = DateTime.now().microsecondsSinceEpoch;
    customBox = await Hive.openBox<String>('custom_ic_$suffix');
    favBox = await Hive.openBox<bool>('fav_ic_$suffix');
    photoBox = await Hive.openBox<String>('photo_ic_$suffix');

    FoodPhotoStore.instance.resetForTest(
      box: photoBox,
      docsDirPath: docsDir.path,
      compressor: (_) async => _validPngBytes,
    );
    CnFoodDataSource.instance.resetForTest(
      customBox: customBox,
      favBox: favBox,
    );
  });

  tearDown(() async {
    await customBox.close();
    await favBox.close();
    await photoBox.close();
    CnFoodDataSource.instance.resetForTest();
    FoodPhotoStore.instance.resetForTest();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets('reuses FoodCoverAvatar category icon & syncs real photo live', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await CnFoodDataSource.instance.upsertCustomFood(
        const FoodLibraryItem(
          id: 'user_food_chicken_sync',
          name: '香煎鸡胸肉',
          category: '肉蛋奶',
          kcal100: 165,
          protein100: 31,
          carbs100: 0,
          fat100: 3.6,
          isUserCustom: true,
        ),
      );
      await FoodVisualLookup.prewarmVisualIndex();
    });

    final intake = _makeIntake(
      code: 'user_food_chicken_sync',
      name: '香煎鸡胸肉',
    );
    await tester.pumpWidget(_wrapCard(intake, compact: true));
    await tester.pump();

    // 1. 初始无实拍图时：展示 FoodCoverAvatar 分类占位（肉蛋奶 -> egg_alt_outlined），固定 40x40 圆角 10
    final avatarBefore = tester.widget<FoodCoverAvatar>(
      find.byType(FoodCoverAvatar),
    );
    expect(avatarBefore.category, equals('肉蛋奶'));
    expect(avatarBefore.isSupplement, isFalse);
    expect(avatarBefore.absPhotoPath, isNull);
    expect(avatarBefore.size, equals(40));
    expect(avatarBefore.borderRadius, equals(10));
    expect(find.byIcon(Icons.egg_alt_outlined), findsOneWidget);
    expect(find.byIcon(Icons.restaurant_rounded), findsNothing);

    // 2. 中文明细热量单位统一展示为「千卡」
    expect(find.text('300 千卡'), findsOneWidget);
    expect(find.textContaining('卡路里'), findsNothing);

    // 3. 食物库新增实拍封面图后，IntakeCard 仅通过 ListenableBuilder 自动同步亮图
    final srcFile = File('${tempDir.path}${Platform.pathSeparator}chicken.png')
      ..writeAsBytesSync(_validPngBytes);
    await tester.runAsync(() async {
      await FoodPhotoStore.instance.saveFromFile(
        foodId: 'user_food_chicken_sync',
        sourcePath: srcFile.path,
      );
    });
    await tester.pump();

    final avatarWithPhoto = tester.widget<FoodCoverAvatar>(
      find.byType(FoodCoverAvatar),
    );
    expect(avatarWithPhoto.absPhotoPath, isNotNull);
    expect(avatarWithPhoto.photoRevision, equals(FoodVisualLookup.photoRevision.value));
    expect(find.byType(Image), findsOneWidget);

    // 4. 移除封面图后自动回退到分类占位图标
    await tester.runAsync(() async {
      await FoodPhotoStore.instance.remove('user_food_chicken_sync');
    });
    await tester.pump();

    final avatarAfterRemove = tester.widget<FoodCoverAvatar>(
      find.byType(FoodCoverAvatar),
    );
    expect(avatarAfterRemove.absPhotoPath, isNull);
    expect(find.byIcon(Icons.egg_alt_outlined), findsOneWidget);
  });

  testWidgets('non-compact card uses 52x52 Dimens.radiusS and supplement icon', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await CnFoodDataSource.instance.upsertCustomFood(
        const FoodLibraryItem(
          id: 'user_food_whey_sync',
          name: '分离乳清蛋白粉',
          category: '补给品',
          kcal100: 380,
          protein100: 85,
          carbs100: 3,
          fat100: 2,
          isUserCustom: true,
          isSupplement: true,
        ),
      );
      await FoodVisualLookup.prewarmVisualIndex();
    });

    final intake = _makeIntake(
      code: '',
      name: '分离乳清蛋白粉',
    );
    await tester.pumpWidget(_wrapCard(intake, compact: false));
    await tester.pump();

    final avatar = tester.widget<FoodCoverAvatar>(find.byType(FoodCoverAvatar));
    expect(avatar.category, equals('补给品'));
    expect(avatar.isSupplement, isTrue);
    expect(avatar.size, equals(IntakeCard.thumbSize));
    expect(avatar.borderRadius, equals(Dimens.radiusS));
    expect(find.byIcon(Icons.medication_outlined), findsOneWidget);
    expect(find.text('300 千卡'), findsOneWidget);
  });
}
