import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/section_group.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/reload_diary_and_trends.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/settings/presentation/bloc/settings_bloc.dart';

/// 打开「运动消耗补偿设置」全屏二级页（与「工具与记录」保持统一页面规范与转场）。
Future<void> showActivityCreditSheet(BuildContext context) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(builder: (_) => const ActivityCreditPage()),
  );
}

/// 运动消耗补偿设置全屏二级页：
/// - 顶部汇总大卡（当前模式状态、实时补偿举例与保存主按钮）
/// - 分组卡片：补偿规则与比例滑块 / 科学说明
class ActivityCreditPage extends StatefulWidget {
  const ActivityCreditPage({super.key});

  @override
  State<ActivityCreditPage> createState() => _ActivityCreditPageState();
}

class _ActivityCreditPageState extends State<ActivityCreditPage> {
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
    final mutedFill =
        Theme.of(context).inputDecorationTheme.fillColor ?? palette.surfaceMuted;
    final dividerColor = Theme.of(context).dividerColor;
    final effectivePct = _enabled ? _percent : 0;
    final sampleCredit = (300 * effectivePct / 100).round();

    return Scaffold(
      appBar: AppBar(
        title: const Text('运动消耗补偿设置'),
        actions: [
          if (_loaded)
            Padding(
              padding: const EdgeInsets.only(right: Dimens.spacing8),
              child: TextButton(
                onPressed: _save,
                child: const Text('保存'),
              ),
            ),
        ],
      ),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(
                Dimens.spacing16,
                Dimens.spacing12,
                Dimens.spacing16,
                40,
              ),
              children: [
                // 1. 顶部汇总大卡（与工具与记录页顶部 Hero 卡片同构）
                AppCard(
                  borderRadius: Dimens.radiusL,
                  padding: const EdgeInsets.all(Dimens.spacing16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: palette.fatColor.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(11),
                            ),
                            child: Icon(
                              Icons.local_fire_department_rounded,
                              color: palette.fatColor,
                              size: 19,
                            ),
                          ),
                          const SizedBox(width: Dimens.spacing12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '运动消耗补偿',
                                  style: text.titleMedium?.copyWith(
                                    color: palette.textStrong,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _enabled
                                      ? '已启用：运动消耗的 $_percent% 补偿到当日可吃额度'
                                      : '严格控卡：运动只扩大热量缺口，不增加额度',
                                  style: text.bodySmall?.copyWith(
                                    color: palette.textMuted,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: (_enabled
                                      ? palette.fatColor
                                      : palette.textMuted)
                                  .withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              _enabled ? '$effectivePct%' : '已关闭',
                              style: text.labelSmall?.copyWith(
                                color: _enabled
                                    ? palette.fatColor
                                    : palette.textMuted,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: Dimens.spacing12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: Dimens.spacing12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: mutedFill,
                          borderRadius: Dimens.borderRadiusS,
                          border: Border.all(
                            color: dividerColor,
                            width: Dimens.hairline,
                          ),
                        ),
                        child: Text(
                          '示例：目标 2000 千卡、运动消耗 300 千卡时，补偿 $sampleCredit 千卡，可吃额度 ${2000 + sampleCredit} 千卡。',
                          style: text.bodySmall?.copyWith(
                            color: palette.textStrong,
                            height: 1.4,
                          ),
                        ),
                      ),
                      const SizedBox(height: Dimens.spacing16),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: _save,
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(46),
                          ),
                          child: Text(
                            _enabled
                                ? '保存（运动补偿 $_percent%）'
                                : '保存（严格控卡模式）',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: Dimens.spacing20),

                // 2. 补偿开关与比例调节
                SectionHeader(label: '补偿规则', palette: palette),
                const SizedBox(height: Dimens.spacing8),
                AppCard(
                  borderRadius: Dimens.radiusL,
                  padding: const EdgeInsets.all(Dimens.spacing16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '将运动消耗加回每日目标',
                                  style: text.titleSmall?.copyWith(
                                    color: palette.textStrong,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _enabled
                                      ? '按下方比例自动累加至今日可吃热量'
                                      : '关闭后运动消耗仅做记录，不额外增加可吃额度',
                                  style: text.bodySmall?.copyWith(
                                    color: palette.textMuted,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: Dimens.spacing8),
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
                      Divider(
                        height: Dimens.spacing24,
                        thickness: Dimens.hairline,
                        color: dividerColor,
                      ),
                      AnimatedOpacity(
                        duration: const Duration(milliseconds: 180),
                        opacity: _enabled ? 1.0 : 0.45,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  '补偿比例',
                                  style: text.titleSmall?.copyWith(
                                    color: palette.textStrong,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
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
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: Dimens.spacing20),

                // 3. 科学建议说明
                SectionHeader(label: '为什么推荐 50%', palette: palette),
                const SizedBox(height: Dimens.spacing8),
                AppCard(
                  borderRadius: Dimens.radiusL,
                  padding: const EdgeInsets.all(Dimens.spacing16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.tips_and_updates_outlined,
                        size: 20,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: Dimens.spacing12),
                      Expanded(
                        child: Text(
                          '手环与 MET 估算通常会略高于实际净消耗，只加回一半既能避免运动后过度饥饿，又能稳妥保住减脂缺口。',
                          style: text.bodySmall?.copyWith(
                            color: palette.textMuted,
                            height: 1.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
