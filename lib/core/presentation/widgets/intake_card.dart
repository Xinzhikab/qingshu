import 'dart:io';

import 'package:auto_size_text/auto_size_text.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:intl/intl.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/meal_value_unit_text.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/energy_display.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/user_image_storage.dart';
import 'package:opennutritracker/features/diary/presentation/widgets/diary_sort_type.dart';
import 'package:opennutritracker/features/food_library/data/food_visual_lookup.dart';
import 'package:opennutritracker/features/food_library/presentation/widgets/food_cover_avatar.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// A logged intake, rendered as a full-width row: a rounded thumbnail, the meal
/// name and amount, and the energy on the trailing edge. Replaces the old
/// 120x120 tile so a day's meals read as a clean scannable list.
class IntakeCard extends StatelessWidget {
  static const double thumbSize = 52;

  final IntakeEntity intake;
  final Function(BuildContext, IntakeEntity)? onItemLongPressed;
  final Function(BuildContext, IntakeEntity, bool)? onItemTapped;
  final VoidCallback? onShare;
  final bool firstListElement;
  final bool usesImperialUnits;
  final DiarySortType? sortType;
  final bool compact;

  const IntakeCard({
    required super.key,
    required this.intake,
    this.onItemLongPressed,
    this.onItemTapped,
    this.onShare,
    required this.firstListElement,
    required this.usesImperialUnits,
    this.sortType,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final textTheme = Theme.of(context).textTheme;
    final radius = BorderRadius.circular(Dimens.radiusM);
    final s = S.of(context);
    final macro = switch (sortType) {
      DiarySortType.protein => (intake.totalProteinsGram, s.proteinLabel),
      DiarySortType.carbs => (intake.totalCarbsGram, s.carbsLabel),
      DiarySortType.fat => (intake.totalFatsGram, s.fatLabel),
      _ => null,
    };
    final macroValue = macro == null
        ? null
        : NumberFormat.decimalPatternDigits(
            locale: Localizations.localeOf(context).toString(),
            decimalDigits: 1,
          ).format(macro.$1);
    if (compact) {
      return Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onItemTapped != null
              ? () => onTappedItem(context, usesImperialUnits)
              : null,
          onLongPress: onItemLongPressed != null
              ? () => onLongPressedItem(context)
              : null,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            child: Row(
              children: [
                _Thumbnail(intake: intake, size: 40, borderRadius: 10),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AutoSizeText(
                        intake.meal.name ?? "?",
                        style: textTheme.titleSmall?.copyWith(
                          color: palette.textStrong,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        minFontSize: 12,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      MealValueUnitText(
                        value: intake.amount,
                        meal: intake.meal,
                        usesImperialUnits: usesImperialUnits,
                        textStyle: textTheme.bodySmall?.copyWith(
                          color: palette.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (macro != null)
                      Text(
                        '$macroValue ${s.gramUnit} ${macro.$2}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelMedium?.copyWith(
                          color: palette.textStrong,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    Text(
                      EnergyDisplay.formatWithUnit(context, intake.totalKcal),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: macro == null
                          ? textTheme.titleSmall?.copyWith(
                              color: palette.textStrong,
                              fontWeight: FontWeight.w700,
                            )
                          : textTheme.bodySmall?.copyWith(
                              color: palette.textMuted,
                            ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: Dimens.spacing16,
        vertical: Dimens.spacing4,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: radius,
          onTap: onItemTapped != null
              ? () => onTappedItem(context, usesImperialUnits)
              : null,
          onLongPress: onItemLongPressed != null
              ? () => onLongPressedItem(context)
              : null,
          child: AppCard(
            borderRadius: Dimens.radiusM,
            padding: const EdgeInsets.all(Dimens.spacing12),
            child: Row(
              children: [
                _Thumbnail(
                  intake: intake,
                  size: IntakeCard.thumbSize,
                  borderRadius: Dimens.radiusS,
                ),
                const SizedBox(width: Dimens.spacing12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AutoSizeText(
                        intake.meal.name ?? "?",
                        style: textTheme.titleSmall?.copyWith(color: palette.textStrong),
                        maxLines: 1,
                        minFontSize: 11,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      MealValueUnitText(
                        value: intake.amount,
                        meal: intake.meal,
                        usesImperialUnits: usesImperialUnits,
                        textStyle: textTheme.bodySmall?.copyWith(color: palette.textMuted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: Dimens.spacing8),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * 0.4,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (macro != null)
                        Text(
                          '$macroValue ${s.gramUnit} ${macro.$2}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.labelMedium?.copyWith(
                            color: palette.textStrong,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      Text(
                        EnergyDisplay.formatWithUnit(context, intake.totalKcal),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: macro == null
                            ? textTheme.labelMedium?.copyWith(
                                color: palette.textStrong,
                                fontWeight: FontWeight.w700,
                              )
                            : textTheme.bodySmall?.copyWith(
                                color: palette.textMuted,
                              ),
                      ),
                    ],
                  ),
                ),
                if (onShare != null)
                  Semantics(
                    identifier: 'intake-item-menu',
                    container: true,
                    child: PopupMenuButton<void>(
                      icon: Icon(
                        Icons.more_vert_rounded,
                        color: palette.textMuted,
                      ),
                      shape: Dimens.shapeM,
                      itemBuilder: (_) => [
                        PopupMenuItem<void>(
                          onTap: onShare,
                          child: Semantics(
                            identifier: 'intake-share-food',
                            child: Text(s.shareFoodLabel),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void onLongPressedItem(BuildContext context) {
    onItemLongPressed?.call(context, intake);
  }

  void onTappedItem(BuildContext context, bool usesImperialUnits) {
    onItemTapped?.call(context, intake, usesImperialUnits);
  }
}

/// 左侧固定尺寸缩略图（与食物库实拍图及彩色分类图标保持实时同步）：
/// 仅本组件监听 `FoodVisualLookup` 版本号，避免整行重建；零新增 `BackdropFilter` 与 `FutureBuilder`。
class _Thumbnail extends StatelessWidget {
  static final Listenable _visualListenable = Listenable.merge([
    FoodVisualLookup.visualVersion,
    FoodVisualLookup.photoRevision,
  ]);

  final IntakeEntity intake;
  final double size;
  final double borderRadius;

  const _Thumbnail({
    required this.intake,
    this.size = IntakeCard.thumbSize,
    this.borderRadius = Dimens.radiusS,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _visualListenable,
      builder: (context, _) {
        final resolved = FoodVisualLookup.resolveForIntakeSync(
          code: intake.meal.code,
          name: intake.meal.name,
        );
        final category = resolved.meta?.category ?? '';
        final isSupplement = resolved.meta?.isSupplement ?? false;
        final absPhotoPath = resolved.absPhotoPath;

        if (absPhotoPath != null && absPhotoPath.isNotEmpty) {
          return FoodCoverAvatar(
            category: category,
            isSupplement: isSupplement,
            absPhotoPath: absPhotoPath,
            size: size,
            borderRadius: borderRadius,
            photoRevision: FoodVisualLookup.photoRevision.value,
          );
        }

        Widget buildCategoryFallback() => FoodCoverAvatar(
              category: category,
              isSupplement: isSupplement,
              absPhotoPath: null,
              size: size,
              borderRadius: borderRadius,
            );

        final localImagePath = intake.meal.localImagePath;
        if (localImagePath != null && localImagePath.isNotEmpty) {
          return _LocalMealImage(
            relativePath: localImagePath,
            size: size,
            borderRadius: borderRadius,
            fallback: buildCategoryFallback(),
          );
        }

        final mainImageUrl = intake.meal.mainImageUrl;
        if (mainImageUrl != null && mainImageUrl.isNotEmpty) {
          return ClipRRect(
            borderRadius: BorderRadius.circular(borderRadius),
            child: SizedBox(
              width: size,
              height: size,
              child: CachedNetworkImage(
                cacheManager: locator<CacheManager>(),
                imageUrl: mainImageUrl,
                fit: BoxFit.cover,
                errorWidget: (context, url, error) => buildCategoryFallback(),
                placeholder: (context, url) => buildCategoryFallback(),
              ),
            ),
          );
        }

        return buildCategoryFallback();
      },
    );
  }
}

class _LocalMealImage extends StatelessWidget {
  final String relativePath;
  final double size;
  final double borderRadius;
  final Widget fallback;

  const _LocalMealImage({
    required this.relativePath,
    required this.size,
    required this.borderRadius,
    required this.fallback,
  });

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String>(
      future: UserImageStorage.absolutePath(relativePath),
      builder: (context, snapshot) {
        if (!snapshot.hasData) return fallback;
        final file = File(snapshot.data!);
        if (!file.existsSync()) return fallback;
        return ClipRRect(
          borderRadius: BorderRadius.circular(borderRadius),
          child: SizedBox(
            width: size,
            height: size,
            child: Image.file(
              file,
              width: size,
              height: size,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => fallback,
            ),
          ),
        );
      },
    );
  }
}
