import 'package:auto_size_text/auto_size_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/domain/entity/user_activity_entity.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/share_qr_dialog.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/features/home/domain/entity/shared_activity_payload.dart';
import 'package:opennutritracker/features/home/presentation/widgets/quick_activity_sheet.dart';
import 'package:opennutritracker/generated/l10n.dart';

enum _ActivityPopupMenuSelection { onCopy, onShare, onImport }

/// 吃有数同款一体化可折叠「运动」玻璃卡片：
/// 头部与所有运动子项融在同一张圆角卡片内，展示强度标签（高/中/低强度）、时长·公里、暖橙大号消耗与时间戳。
class ActivityVerticalList extends StatefulWidget {
  final DateTime day;
  final String title;
  final List<UserActivityEntity> userActivityList;
  final Function(BuildContext, UserActivityEntity) onItemLongPressedCallback;
  final Function(BuildContext, UserActivityEntity)? onItemTappedCallback;
  final Function(bool isDragging)? onItemDragCallback;
  final Function(UserActivityEntity)? onCopyActivityCallback;

  const ActivityVerticalList({
    super.key,
    required this.day,
    required this.title,
    required this.userActivityList,
    required this.onItemLongPressedCallback,
    this.onItemTappedCallback,
    this.onItemDragCallback,
    this.onCopyActivityCallback,
  });

  @override
  State<ActivityVerticalList> createState() => _ActivityVerticalListState();
}

class _ActivityVerticalListState extends State<ActivityVerticalList> {
  bool _expanded = false;

  double get _totalBurnedKcal => widget.userActivityList
      .fold(0.0, (sum, item) => sum + item.burnedKcal);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final textTheme = Theme.of(context).textTheme;
    final accent = palette.fatColor;
    final isEmpty = widget.userActivityList.isEmpty;

    return Padding(
      padding: const EdgeInsets.fromLTRB(Dimens.spacing16, 4, Dimens.spacing16, 10),
      child: AppCard(
        borderRadius: 20,
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 卡片头部
            InkWell(
              borderRadius: BorderRadius.vertical(
                top: const Radius.circular(20),
                bottom: Radius.circular(isEmpty || !_expanded ? 20 : 0),
              ),
              onTap: () {
                if (isEmpty) {
                  HapticFeedback.lightImpact();
                  _openQuickActivity(context);
                } else {
                  HapticFeedback.selectionClick();
                  setState(() => _expanded = !_expanded);
                }
              },
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Icon(
                        Icons.fitness_center_rounded,
                        size: 19,
                        color: accent,
                      ),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: AutoSizeText(
                                  widget.title,
                                  maxLines: 1,
                                  minFontSize: 14,
                                  overflow: TextOverflow.ellipsis,
                                  style: textTheme.titleMedium?.copyWith(
                                    color: palette.textStrong,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '(${widget.userActivityList.length})',
                                style: textTheme.labelMedium?.copyWith(
                                  color: palette.textMuted,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isEmpty
                                ? '暂无记录 · 点击快速记录今日运动'
                                : '已消耗 ${_totalBurnedKcal.round()} 千卡',
                            style: textTheme.bodySmall?.copyWith(
                              color: isEmpty ? palette.textMuted : accent,
                              fontWeight: isEmpty ? FontWeight.w500 : FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!isEmpty)
                      PopupMenuButton<_ActivityPopupMenuSelection>(
                        icon: Icon(
                          Icons.more_horiz_rounded,
                          color: palette.textMuted,
                          size: 20,
                        ),
                        shape: Dimens.shapeM,
                        onSelected: (_ActivityPopupMenuSelection selection) async {
                          switch (selection) {
                            case _ActivityPopupMenuSelection.onCopy:
                              for (final activity in widget.userActivityList) {
                                widget.onCopyActivityCallback!(activity);
                              }
                            case _ActivityPopupMenuSelection.onShare:
                              if (context.mounted) {
                                final code = SharedActivityPayload
                                        .fromUserActivityList(widget.userActivityList)
                                    .toJsonString();
                                await showDialog(
                                  context: context,
                                  builder: (_) => ShareQrDialog(
                                    title: S.of(context).shareActivityLabel,
                                    code: code,
                                    fileBaseName: 'workout_qr',
                                  ),
                                );
                              }
                            case _ActivityPopupMenuSelection.onImport:
                              if (context.mounted) {
                                Navigator.of(context).pushNamed(
                                  NavigationOptions.importActivityScannerRoute,
                                );
                              }
                          }
                        },
                        itemBuilder: (BuildContext context) =>
                            <PopupMenuEntry<_ActivityPopupMenuSelection>>[
                          if (widget.onCopyActivityCallback != null)
                            PopupMenuItem<_ActivityPopupMenuSelection>(
                              value: _ActivityPopupMenuSelection.onCopy,
                              child: Text(S.of(context).dialogCopyLabel),
                            ),
                          PopupMenuItem<_ActivityPopupMenuSelection>(
                            value: _ActivityPopupMenuSelection.onShare,
                            child: Text(S.of(context).shareActivityLabel),
                          ),
                          PopupMenuItem<_ActivityPopupMenuSelection>(
                            value: _ActivityPopupMenuSelection.onImport,
                            child: Text(S.of(context).importActivityLabel),
                          ),
                        ],
                      ),
                    IconButton.filledTonal(
                      onPressed: () {
                        HapticFeedback.lightImpact();
                        _openQuickActivity(context);
                      },
                      icon: const Icon(Icons.add_rounded, size: 19),
                      tooltip: S.of(context).addToSectionLabel(widget.title),
                      style: IconButton.styleFrom(
                        minimumSize: const Size(36, 36),
                        backgroundColor: accent.withValues(alpha: 0.14),
                        foregroundColor: accent,
                      ),
                    ),
                    if (!isEmpty)
                      Icon(
                        _expanded
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        size: 20,
                        color: palette.textMuted,
                      ),
                  ],
                ),
              ),
            ),

            // 内嵌运动子项列表（一体化卡片内，带 iOS 阻尼折叠动效）
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: (!isEmpty && _expanded)
                  ? Column(
                      children: [
                        Divider(
                          height: 1,
                          indent: 14,
                          endIndent: 14,
                          color: palette.border.withValues(alpha: 0.45),
                        ),
                        for (int i = 0; i < widget.userActivityList.length; i++) ...[
                          _UnifiedActivityRow(
                            activity: widget.userActivityList[i],
                            palette: palette,
                            isDark: isDark,
                            accent: accent,
                            onTap: widget.onItemTappedCallback != null
                                ? () => widget.onItemTappedCallback!(
                                      context,
                                      widget.userActivityList[i],
                                    )
                                : null,
                            onLongPress: () => widget.onItemLongPressedCallback(
                              context,
                              widget.userActivityList[i],
                            ),
                          ),
                          if (i < widget.userActivityList.length - 1)
                            Divider(
                              height: 1,
                              indent: 66,
                              endIndent: 14,
                              color: palette.border.withValues(alpha: 0.35),
                            ),
                        ],
                      ],
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }

  void _openQuickActivity(BuildContext context) {
    showQuickActivitySheet(context, day: widget.day);
  }
}

class _UnifiedActivityRow extends StatelessWidget {
  final UserActivityEntity activity;
  final AppPalette palette;
  final bool isDark;
  final Color accent;
  final VoidCallback? onTap;
  final VoidCallback onLongPress;

  const _UnifiedActivityRow({
    required this.activity,
    required this.palette,
    required this.isDark,
    required this.accent,
    this.onTap,
    required this.onLongPress,
  });

  /// 根据 MET 值自动分级：高强度 (>=7)、中强度 (>=4.5)、低强度 (<4.5)
  (String, Color) _intensityMeta(double mets) {
    if (mets >= 7.0) {
      return ('高强度', const Color(0xFFE05A5A));
    }
    if (mets >= 4.5) {
      return ('中强度', const Color(0xFFE5A93B));
    }
    return ('低强度', const Color(0xFF45B889));
  }

  /// 若名称形如「慢跑 5公里」，拆分成主标题「慢跑」与副标题「5公里」；不展示时长。
  (String, String?) _splitNameAndMeta(BuildContext context) {
    final raw = activity.physicalActivityEntity.getName(context);
    final match = RegExp(r'^(.+?)\s+(\d+(?:\.\d+)?公里)$').firstMatch(raw);
    if (match != null) {
      return (match.group(1)!, match.group(2)!);
    }
    return (raw, null);
  }

  String _formatTime(DateTime dt) {
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  IconData _resolveActivityIcon(String title) {
    if (title.contains('跑')) return Icons.directions_run_rounded;
    if (title.contains('走') || title.contains('步')) return Icons.directions_walk_rounded;
    if (title.contains('骑') || title.contains('车')) return Icons.directions_bike_rounded;
    if (title.contains('力量') || title.contains('举') || title.contains('健身')) {
      return Icons.fitness_center_rounded;
    }
    if (title.contains('跳绳')) return Icons.sports_gymnastics_rounded;
    if (title.contains('游') || title.contains('泳')) return Icons.pool_rounded;
    if (title.contains('球')) return Icons.sports_tennis_rounded;
    if (title.contains('瑜伽') || title.contains('拉伸')) {
      return Icons.self_improvement_rounded;
    }
    return activity.physicalActivityEntity.displayIcon;
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final mets = activity.physicalActivityEntity.mets;
    final (intensityLabel, intensityColor) = _intensityMeta(mets);
    final (title, subtitle) = _splitNameAndMeta(context);
    final iconData = _resolveActivityIcon(title);

    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: isDark ? 0.18 : 0.14),
                borderRadius: BorderRadius.circular(13),
                border: Border.all(
                  color: accent.withValues(alpha: isDark ? 0.28 : 0.22),
                  width: 0.8,
                ),
              ),
              child: Icon(
                iconData,
                color: accent,
                size: 22,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleSmall?.copyWith(
                            color: palette.textStrong,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (mets > 0) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: intensityColor.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            intensityLabel,
                            style: textTheme.labelSmall?.copyWith(
                              color: intensityColor,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: textTheme.bodySmall?.copyWith(
                        color: palette.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${activity.effectiveBurnedKcal.round()} 千卡',
                  style: textTheme.titleSmall?.copyWith(
                    color: accent,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _formatTime(activity.date),
                  style: textTheme.labelSmall?.copyWith(
                    color: palette.textMuted,
                    fontSize: 10.5,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
