import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/domain/entity/physical_activity_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_activity_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_gender_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/log_user_activity_usecase.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/utils/id_generator.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/features/add_activity/presentation/add_activity_screen.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';

/// 快速记录运动底部面板：
/// - 8 种高频中文运动（慢跑/快走/骑行支持「按公里」与「按分钟」切换，慢跑默认按公里）
/// - 读取用户真实身体数据（体重、身高、年龄、性别 -> 个体 BMR），用个体化代谢率估算热量消耗
Future<void> showQuickActivitySheet(
  BuildContext context, {
  required DateTime day,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _QuickActivitySheet(day: day),
  );
}

class _ActivityPreset {
  final String name;
  final double mets;
  final IconData icon;
  final PhysicalActivityTypeEntity type;
  final bool supportsDistance;
  final bool defaultDistanceMode;
  final List<double> kmPresets;
  final double defaultKm;
  final double typicalSpeedKmh;
  final bool isRunning;

  const _ActivityPreset({
    required this.name,
    required this.mets,
    required this.icon,
    required this.type,
    this.supportsDistance = false,
    this.defaultDistanceMode = false,
    this.kmPresets = const [],
    this.defaultKm = 3.0,
    this.typicalSpeedKmh = 6.0,
    this.isRunning = false,
  });
}

class _QuickActivitySheet extends StatefulWidget {
  final DateTime day;

  const _QuickActivitySheet({required this.day});

  @override
  State<_QuickActivitySheet> createState() => _QuickActivitySheetState();
}

class _QuickActivitySheetState extends State<_QuickActivitySheet> {
  static const _presets = [
    _ActivityPreset(
      name: '慢跑',
      mets: 8.3,
      icon: Icons.directions_run_rounded,
      type: PhysicalActivityTypeEntity.running,
      supportsDistance: true,
      defaultDistanceMode: true,
      kmPresets: [3, 5, 8, 10],
      defaultKm: 5.0,
      typicalSpeedKmh: 8.5,
      isRunning: true,
    ),
    _ActivityPreset(
      name: '快走',
      mets: 4.3,
      icon: Icons.directions_walk_rounded,
      type: PhysicalActivityTypeEntity.running,
      supportsDistance: true,
      defaultDistanceMode: false,
      kmPresets: [2, 3, 5, 8],
      defaultKm: 3.0,
      typicalSpeedKmh: 5.5,
    ),
    _ActivityPreset(
      name: '骑行',
      mets: 6.8,
      icon: Icons.directions_bike_rounded,
      type: PhysicalActivityTypeEntity.bicycling,
      supportsDistance: true,
      defaultDistanceMode: false,
      kmPresets: [5, 10, 15, 20],
      defaultKm: 10.0,
      typicalSpeedKmh: 16.0,
    ),
    _ActivityPreset(
      name: '力量训练',
      mets: 5.0,
      icon: Icons.fitness_center_rounded,
      type: PhysicalActivityTypeEntity.conditioningExercise,
    ),
    _ActivityPreset(
      name: '跳绳',
      mets: 10.0,
      icon: Icons.sports_gymnastics_rounded,
      type: PhysicalActivityTypeEntity.conditioningExercise,
    ),
    _ActivityPreset(
      name: '游泳',
      mets: 7.0,
      icon: Icons.pool_rounded,
      type: PhysicalActivityTypeEntity.waterActivities,
    ),
    _ActivityPreset(
      name: '羽毛球',
      mets: 5.5,
      icon: Icons.sports_tennis_rounded,
      type: PhysicalActivityTypeEntity.sport,
    ),
    _ActivityPreset(
      name: '瑜伽',
      mets: 3.0,
      icon: Icons.self_improvement_rounded,
      type: PhysicalActivityTypeEntity.conditioningExercise,
    ),
  ];

  static const _durationPresets = [15, 30, 45, 60];

  int _selectedIdx = 0;
  bool _useDistance = true; // 慢跑默认按公里
  int _minutes = 30;
  double _distanceKm = 5.0;
  double _creditMultiplier = 1.0;
  UserEntity? _user;
  bool _submitting = false;
  final _customCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadUserProfile();
  }

  Future<void> _loadUserProfile() async {
    try {
      final user = await locator<GetUserUsecase>().getUserData();
      final config = await locator<GetConfigUsecase>().getConfig();
      if (mounted) {
        setState(() {
          _user = user;
          _creditMultiplier = config.healthWorkoutKcalMultiplier ?? 0.5;
        });
      }
    } catch (_) {
      // 无法读取时使用默认估算
    }
  }

  @override
  void dispose() {
    _customCtrl.dispose();
    super.dispose();
  }

  _ActivityPreset get _current => _presets[_selectedIdx];

  double get _weightKg => (_user != null && _user!.weightKG > 0) ? _user!.weightKG : 65.0;
  double get _heightCm => (_user != null && _user!.heightCM > 0) ? _user!.heightCM : 170.0;
  int get _age => (_user != null && _user!.age > 5 && _user!.age < 120) ? _user!.age : 26;

  /// 按 Mifflin-St Jeor 计算个人基础代谢率（千卡/天），用于个体化修正运动消耗。
  double get _bmr {
    final base = 10.0 * _weightKg + 6.25 * _heightCm - 5.0 * _age;
    return switch (_user?.gender) {
      UserGenderEntity.male => base + 5.0,
      UserGenderEntity.female => base - 161.0,
      _ => base - 78.0,
    }.clamp(900.0, 3500.0);
  }

  String get _genderLabel => switch (_user?.gender) {
        UserGenderEntity.male => '男',
        UserGenderEntity.female => '女',
        _ => '中性',
      };

  /// 当前输入对应的有效运动时长（分钟）。
  int get _effectiveMinutes {
    if (_current.supportsDistance && _useDistance) {
      return ((_distanceKm / _current.typicalSpeedKmh) * 60.0).round().clamp(1, 600);
    }
    return _minutes.clamp(1, 600);
  }

  /// 结合个人体重、身高、年龄与性别（BMR 修正系数）估算热量消耗（千卡）。
  double get _estimatedKcal {
    final hourlyRmr = _bmr / 24.0;
    if (_current.supportsDistance && _useDistance) {
      if (_current.isRunning) {
        // 跑步按距离消耗：经典生物力学公式 1.036 * 体重(kg) * 距离(km)，再结合个体 BMR 代谢率微调
        final bmrFactor = (hourlyRmr / _weightKg).clamp(0.85, 1.20);
        return (1.036 * _weightKg * _distanceKm * bmrFactor).roundToDouble();
      }
      // 快走/骑行：按距离换算时长后乘以个体化 MET 代谢率
      final hours = _distanceKm / _current.typicalSpeedKmh;
      return (_current.mets * hourlyRmr * hours).roundToDouble();
    }
    // 按时长：个体化 Corrected MET = MET * (BMR / 24) * hours
    return (_current.mets * hourlyRmr * (_minutes / 60.0)).roundToDouble();
  }

  String _formatKm(double km) {
    if (km == km.roundToDouble()) return km.round().toString();
    return km.toStringAsFixed(1);
  }

  void _selectPreset(int index) {
    HapticFeedback.selectionClick();
    final next = _presets[index];
    _customCtrl.clear();
    setState(() {
      _selectedIdx = index;
      if (next.supportsDistance) {
        _useDistance = next.defaultDistanceMode;
        _distanceKm = next.defaultKm;
      } else {
        _useDistance = false;
      }
    });
  }

  Future<void> _submit() async {
    if (_submitting) return;
    if (_current.supportsDistance && _useDistance && _distanceKm <= 0) return;
    if (!_useDistance && _minutes <= 0) return;

    setState(() => _submitting = true);
    HapticFeedback.lightImpact();

    final rawKcal = _estimatedKcal;
    final mins = _effectiveMinutes;
    final displayName = (_current.supportsDistance && _useDistance)
        ? '${_current.name} ${_formatKm(_distanceKm)}公里'
        : _current.name;

    final physical = PhysicalActivityEntity(
      PhysicalActivityEntity.customCode,
      displayName,
      '$displayName (${_current.mets} MET · 按体征测算)',
      _current.mets,
      const <String>[],
      _current.type,
    );
    // 运动记录本身保存真实消耗（不被补偿比例清零），补偿比例在每日可吃预算中动态乘算
    final activity = UserActivityEntity(
      IdGenerator.getUniqueID(),
      mins.toDouble(),
      rawKcal,
      widget.day,
      physical,
      userKcal: rawKcal,
      sourceReportedKcal: rawKcal,
    );

    await locator<LogUserActivityUsecase>().logActivity(
      activity,
      day: widget.day,
    );
    locator<HomeBloc>().add(const LoadItemsEvent());

    if (!mounted) return;
    Navigator.of(context).pop();
  }

  void _openFullLibrary() {
    HapticFeedback.lightImpact();
    Navigator.of(context).pop();
    Navigator.of(context).pushNamed(
      NavigationOptions.addActivityRoute,
      arguments: AddActivityScreenArguments(day: widget.day),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final textTheme = Theme.of(context).textTheme;
    final accent = palette.fatColor;
    final isDistMode = _current.supportsDistance && _useDistance;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        4,
        20,
        MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 标题栏 + 更多运动库入口
            Row(
              children: [
                Icon(Icons.local_fire_department_rounded, color: accent, size: 22),
                const SizedBox(width: 8),
                Text('快速记录运动', style: textTheme.titleMedium),
                const Spacer(),
                TextButton(
                  onPressed: _openFullLibrary,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 36),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '更多运动库',
                        style: textTheme.labelMedium?.copyWith(color: palette.textMuted),
                      ),
                      Icon(Icons.chevron_right_rounded, size: 16, color: palette.textMuted),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),

            // 个人身体数据测算依据条
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: palette.surfaceMuted,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(Icons.monitor_heart_outlined, size: 14, color: accent),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '按你的体征测算：${_weightKg.toStringAsFixed(1)}kg · ${_heightCm.round()}cm · $_age岁 · $_genderLabel（BMR ${_bmr.round()}）',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelSmall?.copyWith(
                        color: palette.textMuted,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // 8 项常见运动 4×2 网格
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _presets.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 4,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: 1.08,
              ),
              itemBuilder: (context, index) {
                final item = _presets[index];
                final selected = index == _selectedIdx;
                return Material(
                  color: selected
                      ? accent.withValues(alpha: isDark ? 0.24 : 0.16)
                      : palette.surfaceMuted,
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => _selectPreset(index),
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: selected
                              ? accent.withValues(alpha: 0.75)
                              : Colors.transparent,
                          width: 1.2,
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            item.icon,
                            size: 22,
                            color: selected ? accent : palette.textMuted,
                          ),
                          const SizedBox(height: 5),
                          Text(
                            item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.labelSmall?.copyWith(
                              color: selected ? palette.textStrong : palette.textMuted,
                              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 12),

            // 距离/时长模式切换（仅跑步/快走/骑行显示）
            if (_current.supportsDistance) ...[
              Row(
                children: [
                  Text(
                    '计量方式',
                    style: textTheme.labelMedium?.copyWith(color: palette.textMuted),
                  ),
                  const Spacer(),
                  _ModeSegment(
                    useDistance: _useDistance,
                    accent: accent,
                    palette: palette,
                    isDark: isDark,
                    onChanged: (dist) {
                      HapticFeedback.selectionClick();
                      _customCtrl.clear();
                      setState(() => _useDistance = dist);
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),
            ],

            // 快捷选项（公里 or 分钟）
            if (isDistMode)
              Row(
                children: List.generate(_current.kmPresets.length, (i) {
                  final km = _current.kmPresets[i];
                  final selected = _distanceKm == km && _customCtrl.text.isEmpty;
                  return Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(
                        right: i < _current.kmPresets.length - 1 ? 8 : 0,
                      ),
                      child: Material(
                        color: selected
                            ? accent.withValues(alpha: isDark ? 0.24 : 0.16)
                            : palette.surfaceMuted,
                        borderRadius: BorderRadius.circular(12),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            HapticFeedback.selectionClick();
                            _customCtrl.clear();
                            setState(() => _distanceKm = km);
                          },
                          child: Container(
                            height: 42,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: selected
                                    ? accent.withValues(alpha: 0.75)
                                    : Colors.transparent,
                                width: 1.1,
                              ),
                            ),
                            child: Text(
                              '${_formatKm(km)} 公里',
                              style: textTheme.labelLarge?.copyWith(
                                color: selected ? palette.textStrong : palette.textMuted,
                                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              )
            else
              Row(
                children: List.generate(_durationPresets.length, (i) {
                  final m = _durationPresets[i];
                  final selected = _minutes == m && _customCtrl.text.isEmpty;
                  return Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(
                        right: i < _durationPresets.length - 1 ? 8 : 0,
                      ),
                      child: Material(
                        color: selected
                            ? accent.withValues(alpha: isDark ? 0.24 : 0.16)
                            : palette.surfaceMuted,
                        borderRadius: BorderRadius.circular(12),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            HapticFeedback.selectionClick();
                            _customCtrl.clear();
                            setState(() => _minutes = m);
                          },
                          child: Container(
                            height: 42,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: selected
                                    ? accent.withValues(alpha: 0.75)
                                    : Colors.transparent,
                                width: 1.1,
                              ),
                            ),
                            child: Text(
                              '$m 分',
                              style: textTheme.labelLarge?.copyWith(
                                color: selected ? palette.textStrong : palette.textMuted,
                                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ),
            const SizedBox(height: 12),

            // 自定义输入 + 实时消耗估算
            Row(
              children: [
                Expanded(
                  flex: 5,
                  child: TextField(
                    controller: _customCtrl,
                    keyboardType: isDistMode
                        ? const TextInputType.numberWithOptions(decimal: true)
                        : TextInputType.number,
                    inputFormatters: [
                      if (isDistMode)
                        FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))
                      else
                        FilteringTextInputFormatter.digitsOnly,
                    ],
                    onChanged: (v) {
                      if (isDistMode) {
                        final parsed = double.tryParse(v);
                        if (parsed != null && parsed > 0 && parsed <= 200) {
                          setState(() => _distanceKm = parsed);
                        }
                      } else {
                        final parsed = int.tryParse(v);
                        if (parsed != null && parsed > 0 && parsed <= 600) {
                          setState(() => _minutes = parsed);
                        }
                      }
                    },
                    decoration: InputDecoration(
                      hintText: isDistMode ? '自定义公里' : '自定义时长',
                      suffixText: isDistMode ? '公里' : '分钟',
                      filled: true,
                      fillColor: palette.surfaceMuted,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 6,
                  child: Container(
                    height: 48,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: isDark ? 0.16 : 0.12),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '预计消耗',
                              style: textTheme.labelSmall?.copyWith(
                                color: palette.textMuted,
                              ),
                            ),
                            Text(
                              isDistMode
                                  ? '约 $_effectiveMinutes分 · 补偿${(_creditMultiplier * 100).round()}%'
                                  : '计入额度 +${(_estimatedKcal * _creditMultiplier).round()}',
                              style: textTheme.labelSmall?.copyWith(
                                color: palette.textMuted.withValues(alpha: 0.85),
                                fontSize: 10,
                              ),
                            ),
                          ],
                        ),
                        Text(
                          '${_estimatedKcal.round()} 千卡',
                          style: textTheme.titleSmall?.copyWith(
                            color: accent,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // 确认记录按钮
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                onPressed: _submitting ? null : _submit,
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: const Color(0xFF1D1300),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: Text(
                  isDistMode
                      ? '记录 ${_current.name} · ${_formatKm(_distanceKm)} 公里'
                      : '记录 ${_current.name} · $_minutes 分钟',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModeSegment extends StatelessWidget {
  final bool useDistance;
  final Color accent;
  final AppPalette palette;
  final bool isDark;
  final ValueChanged<bool> onChanged;

  const _ModeSegment({
    required this.useDistance,
    required this.accent,
    required this.palette,
    required this.isDark,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildChip('按公里', true, textTheme),
          _buildChip('按分钟', false, textTheme),
        ],
      ),
    );
  }

  Widget _buildChip(String label, bool dist, TextTheme textTheme) {
    final selected = useDistance == dist;
    return GestureDetector(
      onTap: () => onChanged(dist),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? accent.withValues(alpha: isDark ? 0.26 : 0.18) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: textTheme.labelSmall?.copyWith(
            color: selected ? accent : palette.textMuted,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
