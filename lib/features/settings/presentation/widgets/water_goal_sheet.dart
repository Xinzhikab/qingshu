import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/domain/entity/config_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/section_group.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/reload_diary_and_trends.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/profile/presentation/bloc/profile_bloc.dart';
import 'package:opennutritracker/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:opennutritracker/features/supplies/data/supplies_repository.dart';
import 'package:opennutritracker/features/supplies/data/water_supply_link_store.dart';
import 'package:opennutritracker/features/supplies/domain/supply_item.dart';

/// 打开「饮水目标设置」全屏二级页（与「工具与记录」保持统一页面规范与转场）。
Future<void> showWaterGoalSheet(BuildContext context) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(builder: (_) => const WaterGoalPage()),
  );
}

/// 饮水目标设置全屏二级页：
/// - 顶部汇总大卡（当前每日饮水目标 ml、模式说明与保存主按钮）
/// - 分组卡片：目标计算方式（公式 / 自定义 + 快捷步进）/ 喝水自动扣减日用物品
class WaterGoalPage extends StatefulWidget {
  const WaterGoalPage({super.key});

  @override
  State<WaterGoalPage> createState() => _WaterGoalPageState();
}

class _WaterGoalPageState extends State<WaterGoalPage> {
  static const int _minMl = 500;
  static const int _maxMl = 6000;
  static const _steps = [-250, -100, 100, 250];
  static const _waterTiers = [150, 250, 350, 550];

  bool _loaded = false;
  bool _customMode = true;
  int _goalMl = ConfigEntity.defaultDailyWaterGoalMl;
  int _formulaMl = ConfigEntity.defaultDailyWaterGoalMl;
  double _weightKg = 65.0;
  final _ctrl = TextEditingController();

  bool _linkSupplyEnabled = false;
  Map<int, String> _tierToSupplyId = {};
  List<SupplyItem> _supplies = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final settingsBloc = locator<SettingsBloc>();
    final stored = await settingsBloc.getDailyWaterGoalMl();
    final user = await locator<GetUserUsecase>().getUserData();
    final linkCfg = await WaterSupplyLinkStore.load();
    final supplies = await SuppliesRepository().loadAll();
    final w = user.weightKG > 0 ? user.weightKG : 65.0;
    // 经典补水推荐公式：约 33ml / kg，取整到 50ml
    final recommended = (((w * 33.0) / 50.0).round() * 50).clamp(1500, 4000);
    if (!mounted) return;
    setState(() {
      _weightKg = w;
      _formulaMl = recommended;
      _customMode = stored != null;
      _goalMl = stored ?? recommended;
      _ctrl.text = '$_goalMl';
      _linkSupplyEnabled = linkCfg.enabled;
      _tierToSupplyId = Map<int, String>.from(linkCfg.tierToSupplyId);
      _supplies = supplies;
      _loaded = true;
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _stepBy(int delta) {
    HapticFeedback.selectionClick();
    final next = (_goalMl + delta).clamp(_minMl, _maxMl);
    setState(() {
      _customMode = true;
      _goalMl = next;
      _ctrl.text = '$next';
    });
  }

  Future<void> _save() async {
    HapticFeedback.lightImpact();
    final settingsBloc = locator<SettingsBloc>();
    final target = _customMode ? _goalMl.clamp(_minMl, _maxMl) : _formulaMl;
    await settingsBloc.setDailyWaterGoalMl(target);
    await WaterSupplyLinkStore.save(
      WaterSupplyLinkConfig(
        enabled: _linkSupplyEnabled,
        tierToSupplyId: _tierToSupplyId,
      ),
    );
    locator<HomeBloc>().add(const LoadItemsEvent());
    locator<ProfileBloc>().add(LoadProfileEvent());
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
    final waterColor = palette.carbsColor;
    final trackFill =
        Theme.of(context).inputDecorationTheme.fillColor ?? palette.surfaceMuted;
    final dividerColor = Theme.of(context).dividerColor;
    final displayMl = _customMode ? _goalMl : _formulaMl;

    return Scaffold(
      appBar: AppBar(
        title: const Text('饮水目标设置'),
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
                              color: waterColor.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(11),
                            ),
                            child: Icon(
                              Icons.water_drop_rounded,
                              color: waterColor,
                              size: 19,
                            ),
                          ),
                          const SizedBox(width: Dimens.spacing12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '每日饮水目标',
                                  style: text.titleMedium?.copyWith(
                                    color: palette.textStrong,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _customMode
                                      ? '自定义目标 · 支持快捷步进与日用联动'
                                      : '按体重 ${_weightKg.toStringAsFixed(1)}kg × 33ml 自动推算',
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
                              color: waterColor.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              '$displayMl ml',
                              style: text.labelSmall?.copyWith(
                                color: waterColor,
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
                          vertical: Dimens.spacing16,
                          horizontal: Dimens.spacing16,
                        ),
                        decoration: BoxDecoration(
                          color: trackFill,
                          borderRadius: Dimens.borderRadiusS,
                          border: Border.all(
                            color: dividerColor,
                            width: Dimens.hairline,
                          ),
                        ),
                        child: Column(
                          children: [
                            Text(
                              '$displayMl ml',
                              style: text.headlineMedium?.copyWith(
                                color: palette.textStrong,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: Dimens.spacing4),
                            Text(
                              '约 ${(displayMl / 250.0).toStringAsFixed(1)} 杯（按每杯 250 ml 折算）',
                              style: text.labelSmall?.copyWith(
                                color: palette.textMuted,
                              ),
                            ),
                          ],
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
                          child: Text('保存 $displayMl ml 目标'),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: Dimens.spacing20),

                // 2. 目标模式与自定义调节
                SectionHeader(label: '目标设置方式', palette: palette),
                const SizedBox(height: Dimens.spacing8),
                AppCard(
                  borderRadius: Dimens.radiusL,
                  padding: const EdgeInsets.all(Dimens.spacing16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: trackFill,
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: dividerColor,
                            width: Dimens.hairline,
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: _ModeTab(
                                label: '按公式计算',
                                selected: !_customMode,
                                scheme: scheme,
                                palette: palette,
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  setState(() => _customMode = false);
                                },
                              ),
                            ),
                            Expanded(
                              child: _ModeTab(
                                label: '自定义目标',
                                selected: _customMode,
                                scheme: scheme,
                                palette: palette,
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  setState(() => _customMode = true);
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!_customMode) ...[
                        const SizedBox(height: Dimens.spacing12),
                        Text(
                          '推荐公式：当前体重 ${_weightKg.toStringAsFixed(1)} kg × 33 ml ≈ $_formulaMl ml（取整至 50 ml）。',
                          style: text.bodySmall?.copyWith(
                            color: palette.textMuted,
                            height: 1.45,
                          ),
                        ),
                      ] else ...[
                        const SizedBox(height: Dimens.spacing16),
                        TextField(
                          controller: _ctrl,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          onChanged: (v) {
                            final parsed = int.tryParse(v);
                            if (parsed != null &&
                                parsed >= _minMl &&
                                parsed <= _maxMl) {
                              setState(() => _goalMl = parsed);
                            }
                          },
                          decoration: const InputDecoration(
                            labelText: '每日目标 (ml)',
                            suffixText: 'ml',
                          ),
                        ),
                        const SizedBox(height: Dimens.spacing12),
                        Row(
                          children: List.generate(_steps.length, (i) {
                            final delta = _steps[i];
                            return Expanded(
                              child: Padding(
                                padding: EdgeInsets.only(
                                  right: i < _steps.length - 1
                                      ? Dimens.spacing8
                                      : 0,
                                ),
                                child: OutlinedButton(
                                  onPressed: () => _stepBy(delta),
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(0, 40),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 8,
                                    ),
                                  ),
                                  child: Text(delta > 0 ? '+$delta' : '$delta'),
                                ),
                              ),
                            );
                          }),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: Dimens.spacing20),

                // 3. 喝水联动日用扣减
                SectionHeader(label: '日用库存联动', palette: palette),
                const SizedBox(height: Dimens.spacing8),
                AppCard(
                  borderRadius: Dimens.radiusL,
                  padding: const EdgeInsets.fromLTRB(16, 6, 12, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          '喝水自动扣除日用物品',
                          style: text.titleSmall?.copyWith(
                            color: palette.textStrong,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        subtitle: Text(
                          '例如喝 550ml 瓶装水时，自动在「日用」扣减对应库存',
                          style: text.bodySmall?.copyWith(
                            color: palette.textMuted,
                            fontSize: 12,
                          ),
                        ),
                        value: _linkSupplyEnabled,
                        onChanged: (v) {
                          HapticFeedback.selectionClick();
                          setState(() => _linkSupplyEnabled = v);
                        },
                      ),
                      if (_linkSupplyEnabled) ...[
                        if (_supplies.isEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4, bottom: 4),
                            child: Text(
                              '「日用」里暂无物品，请先在日用页添加瓶装水或饮品',
                              style: text.bodySmall?.copyWith(
                                color: palette.textMuted,
                              ),
                            ),
                          )
                        else ...[
                          Divider(
                            height: Dimens.spacing12,
                            thickness: Dimens.hairline,
                            color: dividerColor,
                          ),
                          for (final ml in _waterTiers)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                children: [
                                  Container(
                                    width: 64,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: waterColor.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(99),
                                    ),
                                    alignment: Alignment.center,
                                    child: Text(
                                      '${ml}ml',
                                      style: text.labelMedium?.copyWith(
                                        color: waterColor,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: DropdownButtonHideUnderline(
                                      child: DropdownButton<String>(
                                        isExpanded: true,
                                        isDense: true,
                                        value: _supplies.any(
                                          (s) => s.id == _tierToSupplyId[ml],
                                        )
                                            ? _tierToSupplyId[ml]!
                                            : '',
                                        items: [
                                          DropdownMenuItem<String>(
                                            value: '',
                                            child: Text(
                                              '不扣减日用',
                                              style: text.bodySmall?.copyWith(
                                                color: palette.textMuted,
                                              ),
                                            ),
                                          ),
                                          for (final s in _supplies)
                                            DropdownMenuItem<String>(
                                              value: s.id,
                                              child: Text(
                                                '${s.name}（-${SupplyItem.formatQty(s.consumePerUse)}${s.unit}）',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: text.bodySmall,
                                              ),
                                            ),
                                        ],
                                        onChanged: (val) {
                                          HapticFeedback.selectionClick();
                                          setState(() {
                                            if (val == null || val.isEmpty) {
                                              _tierToSupplyId.remove(ml);
                                            } else {
                                              _tierToSupplyId[ml] = val;
                                            }
                                          });
                                        },
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ],
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

class _ModeTab extends StatelessWidget {
  final String label;
  final bool selected;
  final ColorScheme scheme;
  final AppPalette palette;
  final VoidCallback onTap;

  const _ModeTab({
    required this.label,
    required this.selected,
    required this.scheme,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        height: 38,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? scheme.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(
          label,
          style: text.labelLarge?.copyWith(
            fontSize: 13.5,
            color: selected ? scheme.onPrimary : palette.textMuted,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
