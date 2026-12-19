import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/water_goal_sheet.dart';
import 'package:opennutritracker/features/supplies/data/supplies_repository.dart';
import 'package:opennutritracker/features/supplies/data/water_supply_link_store.dart';

/// 对标「吃有数」的快速记录喝水底部面板：150/250/350/550ml 一键四格 + 自定义输入 + 撤回。
Future<void> showQuickWaterSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => const _QuickWaterSheet(),
  );
}

class _QuickWaterSheet extends StatefulWidget {
  const _QuickWaterSheet();

  @override
  State<_QuickWaterSheet> createState() => _QuickWaterSheetState();
}

class _QuickWaterSheetState extends State<_QuickWaterSheet> {
  static const _presets = [150, 250, 350, 550];
  final _customCtrl = TextEditingController();
  bool _saving = false;
  Map<int, String> _linkedNames = const {};

  @override
  void initState() {
    super.initState();
    _loadLinkedHints();
  }

  Future<void> _loadLinkedHints() async {
    final cfg = await WaterSupplyLinkStore.load();
    if (!cfg.enabled || cfg.tierToSupplyId.isEmpty) return;
    final supplies = await SuppliesRepository().loadAll();
    final byId = {for (final s in supplies) s.id: s.name};
    final map = <int, String>{};
    for (final e in cfg.tierToSupplyId.entries) {
      final name = byId[e.value];
      if (name != null) map[e.key] = name;
    }
    if (mounted) {
      setState(() => _linkedNames = map);
    }
  }

  @override
  void dispose() {
    _customCtrl.dispose();
    super.dispose();
  }

  Future<void> _logMl(int ml) async {
    if (ml <= 0 || _saving) return;
    _saving = true;
    HapticFeedback.lightImpact();
    try {
      await locator<HomeBloc>().addWaterIntake(ml);
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      _saving = false;
      rethrow;
    }
  }

  Future<void> _undoLast() async {
    if (_saving) return;
    _saving = true;
    HapticFeedback.lightImpact();
    try {
      final removed = await locator<HomeBloc>().undoLastWaterIntake();
      if (!removed) _saving = false;
      if (removed && mounted) Navigator.of(context).pop();
    } catch (_) {
      _saving = false;
      rethrow;
    }
  }

  String _nowFormatted() {
    final selected = locator<HomeBloc>().selectedDay;
    if (selected != null) {
      return '${selected.month}月${selected.day}日（补记）';
    }
    final now = DateTime.now();
    final today = locator<HomeBloc>().currentDay;
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    return '${today.month}月${today.day}日 $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final textTheme = Theme.of(context).textTheme;
    final waterColor = const Color(0xFF36C2F0);
    final selectedDay = locator<HomeBloc>().selectedDay;
    final sheetTitle = selectedDay != null
        ? '补记 ${selectedDay.month}月${selectedDay.day}日 喝水'
        : '快速记录喝水';

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        4,
        20,
        MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 标题栏
          Row(
            children: [
              Icon(Icons.water_drop_outlined, color: waterColor, size: 22),
              const SizedBox(width: 8),
              Text(sheetTitle, style: textTheme.titleMedium),
              const Spacer(),
              IconButton(
                tooltip: '饮水与日用联动设置',
                onPressed: () async {
                  HapticFeedback.lightImpact();
                  Navigator.of(context).pop();
                  await showWaterGoalSheet(context);
                },
                icon: Icon(Icons.tune_rounded, size: 19, color: palette.textMuted),
              ),
              TextButton.icon(
                onPressed: _undoLast,
                icon: Icon(Icons.undo_rounded, size: 16, color: palette.textMuted),
                label: Text(
                  '撤回上次',
                  style: textTheme.labelMedium?.copyWith(color: palette.textMuted),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // 四格快捷杯量
          Row(
            children: List.generate(_presets.length, (i) {
              final ml = _presets[i];
              return Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: i < _presets.length - 1 ? 10 : 0),
                  child: Material(
                    color: isDark
                        ? const Color(0xFF223034)
                        : waterColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => _logMl(ml),
                      child: Container(
                        height: _linkedNames.isNotEmpty ? 58 : 50,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        alignment: Alignment.center,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              '${ml}ml',
                              style: textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: isDark
                                    ? Colors.white
                                    : const Color(0xFF0A4B63),
                              ),
                            ),
                            if (_linkedNames[ml] case final linkedName?)
                              Text(
                                '扣$linkedName',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.labelSmall?.copyWith(
                                  fontSize: 9.5,
                                  color: waterColor,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
          const SizedBox(height: 14),

          // 自定义水量输入 + 亮蓝记录按钮
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _customCtrl,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(
                    hintText: '输入自定义水量',
                    suffixText: 'ml',
                    filled: true,
                    fillColor: palette.surfaceMuted,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton(
                onPressed: () {
                  final v = int.tryParse(_customCtrl.text.trim()) ?? 0;
                  if (v > 0) _logMl(v);
                },
                style: FilledButton.styleFrom(
                  backgroundColor: waterColor,
                  foregroundColor: const Color(0xFF04222D),
                  minimumSize: const Size(76, 50),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: const Text('记录', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // 当前时间条
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: palette.surfaceMuted,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Icon(Icons.access_time_rounded, size: 18, color: palette.textMuted),
                const Spacer(),
                Text(
                  _nowFormatted(),
                  style: textTheme.titleSmall?.copyWith(color: waterColor),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
