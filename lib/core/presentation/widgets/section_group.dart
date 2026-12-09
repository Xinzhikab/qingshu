import 'package:flutter/material.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/wallpaper_provider.dart';
import 'package:provider/provider.dart';

/// The label above a run of related settings rows. Quiet, wide-tracked and
/// bolder than body text, so a section reads as a heading and not as another
/// row of content.
///
/// When a wallpaper is active, renders inside a static frosted high-contrast
/// pill so the label remains crisp over busy photos without per-item blur cost.
class SectionHeader extends StatelessWidget {
  final String label;

  /// Defaults to the palette for the active brightness; pass one only when
  /// the caller has already resolved it.
  final AppPalette? palette;

  const SectionHeader({super.key, required this.label, this.palette});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final resolved = palette ?? (isDark ? AppPalette.dark : AppPalette.light);
    final wallpaper = context.watch<WallpaperProvider?>();
    final hasWallpaper = wallpaper != null && wallpaper.hasWallpaper;

    if (!hasWallpaper) {
      return Padding(
        padding: const EdgeInsets.only(left: Dimens.spacing4),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
            color: resolved.textMuted,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.3,
          ),
        ),
      );
    }

    final scheme = Theme.of(context).colorScheme;
    final pillBg = (isDark ? const Color(0xFF151B1B) : Colors.white)
        .withValues(alpha: isDark ? 0.72 : 0.80);
    final pillBorder = isDark
        ? Colors.white.withValues(alpha: 0.16)
        : Colors.white.withValues(alpha: 0.72);

    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
        decoration: BoxDecoration(
          color: pillBg,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: pillBorder, width: 0.85),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 5,
              height: 5,
              decoration: BoxDecoration(
                color: scheme.primary,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: resolved.textStrong,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.25,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Wraps a run of related rows inside one [AppCard] so they read as a single
/// surface, with a hairline divider between rows rather than between cards.
class SectionGroup extends StatelessWidget {
  final List<Widget> tiles;
  final AppPalette? palette;
  final double borderRadius;

  const SectionGroup({
    super.key,
    required this.tiles,
    this.palette,
    this.borderRadius = 22,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final resolved = palette ?? (isDark ? AppPalette.dark : AppPalette.light);
    final wallpaper = context.watch<WallpaperProvider?>();
    final hasWallpaper = wallpaper != null && wallpaper.hasWallpaper;
    final dividerColor = hasWallpaper
        ? (isDark ? Colors.white : Colors.black).withValues(
            alpha: isDark ? 0.08 : 0.06,
          )
        : resolved.border.withValues(alpha: 0.55);

    final rows = <Widget>[];
    for (var i = 0; i < tiles.length; i++) {
      if (i > 0) {
        rows.add(
          Divider(
            height: Dimens.hairline,
            thickness: 0.8,
            indent: 60,
            endIndent: 16,
            color: dividerColor,
          ),
        );
      }
      rows.add(tiles[i]);
    }
    return AppCard(
      borderRadius: borderRadius,
      padding: const EdgeInsets.symmetric(vertical: Dimens.spacing4),
      child: Column(mainAxisSize: MainAxisSize.min, children: rows),
    );
  }
}
