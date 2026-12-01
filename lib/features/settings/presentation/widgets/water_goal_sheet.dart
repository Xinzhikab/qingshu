import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/domain/entity/config_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_usecase.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/reload_diary_and_trends.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/profile/presentation/bloc/profile_bloc.dart';
import 'package:opennutritracker/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:opennutritracker/features/supplies/data/supplies_repository.dart';
import 'package:opennutritracker/features/supplies/data/water_supply_link_store.dart';
import 'package:opennutritracker/features/supplies/domain/supply_item.dart';

/// 吃有数同款「饮水目标设置」面板：
/// 支持「按体重公式计算 (33ml/kg)」与「自定义目标」切换，并提供 -250/-100/+100/+250 快捷步进。
Future<void> showWaterGoalSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => const _WaterGoalSheet(),
  );
}

class _WaterGoalSheet extends StatefulWidget {
  const _WaterGoalSheet();

  @override
  State<_WaterGoalSheet> createState() => _WaterGoalSheetState();
}

class _WaterGoalSheetState extends State<_WaterGoalSheet> {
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
    final text = Theme.of(context).textTheme;
    const waterColor = Color(0xFF39B9EB);
    final displayMl = _customMode ? _goalMl : _formulaMl;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        4,
        20,
        MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: !_loaded
          ? const SizedBox(
              height: 180,
              child: Center(child: CircularProgressIndicator()),
            )
          : SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text('饮水目标设置', style: text.titleMedium),
                  ),
                  const SizedBox(height: 12),

                  // 顶部大目标卡
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    decoration: BoxDecoration(
                      color: palette.surfaceMuted,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Column(
                      children: [
                        const Icon(
                          Icons.water_drop_outlined,
                          size: 34,
                          color: waterColor,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '$displayMl ml',
                          style: text.headlineMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _customMode
                              ? '自定义每日饮水目标'
                              : '按体重 ${_weightKg.toStringAsFixed(1)}kg × 33ml 自动计算',
                          style: text.labelSmall?.copyWith(color: palette.textMuted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  // 目标模式切换
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: palette.surfaceMuted,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: _ModeTab(
                            label: '按公式计算',
                            selected: !_customMode,
                            accent: waterColor,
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
                            accent: waterColor,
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
                  const SizedBox(height: 14),

                  // 自定义输入 + 快捷步进
                  if (_customMode) ...[
                    TextField(
                      controller: _ctrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      onChanged: (v) {
                        final parsed = int.tryParse(v);
                        if (parsed != null && parsed >= _minMl && parsed <= _maxMl) {
                          setState(() => _goalMl = parsed);
                        }
                      },
                      decoration: InputDecoration(
                        labelText: '每日目标 (ml)',
                        suffixText: 'ml',
                        filled: true,
                        fillColor: palette.surfaceMuted,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: List.generate(_steps.length, (i) {
                        final delta = _steps[i];
                        return Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(right: i < _steps.length - 1 ? 8 : 0),
                            child: OutlinedButton(
                              onPressed: () => _stepBy(delta),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: waterColor,
                                side: BorderSide(
                                  color: waterColor.withValues(alpha: 0.35),
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                padding: const EdgeInsets.symmetric(vertical: 10),
                              ),
                              child: Text(
                                delta > 0 ? '+$delta' : '$delta',
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                    const SizedBox(height: 14),
                  ],

                  // 喝水联动日用扣减（如瓶装水 / 苏打水）
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(14, 6, 10, 10),
                    decoration: BoxDecoration(
                      color: palette.surfaceMuted,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            '喝水自动扣除日用物品',
                            style: text.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            '例如喝 550ml 瓶装水时，自动在「日用」扣减对应库存',
                            style: text.labelSmall
                                ?.copyWith(color: palette.textMuted),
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
                                style: text.bodySmall
                                    ?.copyWith(color: palette.textMuted),
                              ),
                            )
                          else ...[
                            const Divider(height: 12),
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
                                        borderRadius: BorderRadius.circular(10),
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
                  const SizedBox(height: 14),

                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: FilledButton(
                      onPressed: _save,
                      style: FilledButton.styleFrom(
                        backgroundColor: waterColor,
                        foregroundColor: const Color(0xFF04222D),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(
                        '保存 $displayMl ml 目标',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _ModeTab extends StatelessWidget {
  final String label;
  final bool selected;
  final Color accent;
  final AppPalette palette;
  final VoidCallback onTap;

  const _ModeTab({
    required this.label,
    required this.selected,
    required this.accent,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? accent.withValues(alpha: 0.18) : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
        ),
        child: Text(
          label,
          style: text.labelLarge?.copyWith(
            color: selected ? accent : palette.textMuted,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
