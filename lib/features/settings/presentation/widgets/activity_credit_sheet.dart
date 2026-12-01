import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/reload_diary_and_trends.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/settings/presentation/bloc/settings_bloc.dart';

/// MD3 × iOS 风格「运动消耗补偿设置」底部面板：
/// 控制运动消耗按多少比例（默认 50%）补偿到当日可吃额度，附实时举例与双模式说明。
Future<void> showActivityCreditSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => const _ActivityCreditSheet(),
  );
}

class _ActivityCreditSheet extends StatefulWidget {
  const _ActivityCreditSheet();

  @override
  State<_ActivityCreditSheet> createState() => _ActivityCreditSheetState();
}

class _ActivityCreditSheetState extends State<_ActivityCreditSheet> {
  bool _loaded = false;
  bool _enabled = true;
  int _percent = 50;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final config = await locator<GetConfigUsecase>().getConfig();
    final mult = config.healthWorkoutKcalMultiplier ?? 0.5;
    if (!mounted) return;
    setState(() {
      _enabled = mult > 0;
      _percent = (mult * 100).round().clamp(0, 100);
      _loaded = true;
    });
  }

  Future<void> _save() async {
    HapticFeedback.lightImpact();
    final value = _enabled ? (_percent / 100.0) : 0.0;
    final settingsBloc = locator<SettingsBloc>();
    await settingsBloc.setHealthWorkoutKcalMultiplier(value);
    final day = await settingsBloc.getCurrentLogicalDay();
    await settingsBloc.updateTrackedDay(day);
    locator<HomeBloc>().add(const LoadItemsEvent());
    reloadDiaryAndTrends();
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final effectivePct = _enabled ? _percent : 0;
    final sampleCredit = (300 * effectivePct / 100).round();

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        4,
        20,
        MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: !_loaded
          ? const SizedBox(
              height: 200,
              child: Center(child: CircularProgressIndicator()),
            )
          : SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('运动消耗补偿设置', style: text.titleMedium),
                  const SizedBox(height: 12),

                  // 开关卡
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: palette.surfaceMuted,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '将运动消耗加回每日目标',
                                style: text.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _enabled
                                    ? '已启用：运动消耗的 $_percent% 会补偿到可吃额度'
                                    : '已关闭：运动只扩大热量缺口，不增加可吃额度',
                                style: text.labelSmall?.copyWith(
                                  color: palette.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Switch.adaptive(
                          value: _enabled,
                          onChanged: (v) {
                            HapticFeedback.selectionClick();
                            setState(() {
                              _enabled = v;
                              if (v && _percent == 0) _percent = 50;
                            });
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // 比例滑块卡
                  AnimatedOpacity(
                    duration: const Duration(milliseconds: 180),
                    opacity: _enabled ? 1.0 : 0.45,
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: palette.surfaceMuted,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text('补偿比例', style: text.titleSmall),
                              const Spacer(),
                              Text(
                                '$effectivePct%',
                                style: text.titleMedium?.copyWith(
                                  color: scheme.primary,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                          Slider(
                            value: _percent.toDouble(),
                            min: 0,
                            max: 100,
                            divisions: 20,
                            onChanged: _enabled
                                ? (v) => setState(() => _percent = v.round())
                                : null,
                          ),
                          Text(
                            '示例：目标 2000 千卡、运动消耗 300 千卡时，补偿 $sampleCredit 千卡，可吃额度 ${2000 + sampleCredit} 千卡。',
                            style: text.bodySmall?.copyWith(
                              color: palette.textMuted,
                              height: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // 科学说明卡
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: isDark ? 0.12 : 0.08),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(
                      '为什么推荐 50%？手环与 MET 估算通常会略高于实际净消耗，只加回一半既能避免运动后过度饥饿，又能稳妥保住减脂缺口。',
                      style: text.bodySmall?.copyWith(
                        color: palette.textMuted,
                        height: 1.45,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: FilledButton(
                      onPressed: _save,
                      style: FilledButton.styleFrom(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(
                        _enabled ? '保存（运动补偿 $_percent%）' : '保存（严格控卡模式）',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
