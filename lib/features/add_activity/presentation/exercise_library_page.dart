import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/domain/entity/physical_activity_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_activity_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_user_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/log_user_activity_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/utils/id_generator.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/reload_diary_and_trends.dart';
import 'package:opennutritracker/features/add_activity/data/exercise_library_data_source.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';

/// 开源中文动作库（1,324 个动作，MIT 协议，纯中文文字要领）：
/// - 上次练过的动作自动置顶并带「上次练过」记忆徽章
/// - 按 10 大部位配色徽章分类浏览 + 中英文双语搜索
/// - 支持「按组数（组×次×负重）」与「按时长」双模式记录到目标日期
class ExerciseLibraryPage extends StatefulWidget {
  final DateTime day;

  const ExerciseLibraryPage({super.key, required this.day});

  @override
  State<ExerciseLibraryPage> createState() => _ExerciseLibraryPageState();
}

class _ExerciseLibraryPageState extends State<ExerciseLibraryPage> {
  static const _baseFilters = <(String, String)>[
    ('all', '全部'),
    ('recent', '最近练过'),
    ('chest', '胸部'),
    ('back', '背部'),
    ('upper legs', '大腿'),
    ('shoulders', '肩部'),
    ('upper arms', '上臂'),
    ('waist', '腰腹核心'),
    ('cardio', '有氧'),
    ('lower legs', '小腿'),
    ('lower arms', '前臂'),
    ('neck', '颈部'),
  ];

  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  String _bodyPart = 'all';
  List<ExerciseLibraryItem> _items = const [];
  Map<String, RecentExerciseLog> _recentMap = const {};
  int _totalCount = 0;
  bool _loading = true;
  double _userWeightKg = 65.0;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _searchFocus.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    final all = await ExerciseLibraryDataSource.instance.loadAll();
    final recent = await RecentExerciseStore.loadMap();
    try {
      final user = await locator<GetUserUsecase>().getUserData();
      _userWeightKg = user.weightKG;
    } catch (_) {}
    if (!mounted) return;
    _totalCount = all.length;
    _recentMap = recent;
    await _reload();
  }

  Future<void> _reload() async {
    final filterCode = _bodyPart == 'recent' ? 'all' : _bodyPart;
    final raw = await ExerciseLibraryDataSource.instance.search(
      query: _searchCtrl.text,
      bodyPartCode: filterCode,
      limit: _bodyPart == 'recent' ? 1400 : 180,
    );

    List<ExerciseLibraryItem> list;
    if (_bodyPart == 'recent') {
      list = raw.where((e) => _recentMap.containsKey(e.id)).toList()
        ..sort(
          (a, b) => (_recentMap[b.id]?.updatedAtMs ?? 0)
              .compareTo(_recentMap[a.id]?.updatedAtMs ?? 0),
        );
    } else if (_recentMap.isNotEmpty) {
      final recentMatched = <ExerciseLibraryItem>[];
      final rest = <ExerciseLibraryItem>[];
      final all = await ExerciseLibraryDataSource.instance.loadAll();
      final q = _searchCtrl.text.trim().toLowerCase();
      // 先把符合当前筛选/搜索条件的最近练过动作全部捞出并置顶
      final recentIds = <String>{};
      for (final item in all) {
        if (!_recentMap.containsKey(item.id)) continue;
        if (filterCode != 'all' && item.bodyPartCode != filterCode) continue;
        if (q.isNotEmpty) {
          final hit = item.nameZh.toLowerCase().contains(q) ||
              item.name.toLowerCase().contains(q) ||
              item.bodyPartZh.contains(q) ||
              item.targetZh.contains(q) ||
              item.equipmentZh.contains(q);
          if (!hit) continue;
        }
        recentMatched.add(item);
        recentIds.add(item.id);
      }
      recentMatched.sort(
        (a, b) => (_recentMap[b.id]?.updatedAtMs ?? 0)
            .compareTo(_recentMap[a.id]?.updatedAtMs ?? 0),
      );
      for (final item in raw) {
        if (!recentIds.contains(item.id)) rest.add(item);
      }
      list = [...recentMatched, ...rest];
    } else {
      list = raw;
    }

    if (!mounted) return;
    setState(() {
      _items = list;
      _loading = false;
    });
  }

  static (IconData, Color) _bodyPartVisual(String code) => switch (code) {
        'chest' => (Icons.fitness_center_rounded, const Color(0xFFF59E0B)),
        'back' => (Icons.accessibility_new_rounded, const Color(0xFF10B981)),
        'upper legs' => (Icons.directions_walk_rounded, const Color(0xFF6366F1)),
        'lower legs' => (Icons.hiking_rounded, const Color(0xFF8B5CF6)),
        'shoulders' => (Icons.sports_gymnastics_rounded, const Color(0xFFEC4899)),
        'upper arms' => (Icons.sports_martial_arts_rounded, const Color(0xFF0EA5E9)),
        'lower arms' => (Icons.front_hand_rounded, const Color(0xFF14B8A6)),
        'waist' => (Icons.self_improvement_rounded, const Color(0xFFFB923C)),
        'cardio' => (Icons.directions_run_rounded, const Color(0xFFF43F5E)),
        _ => (Icons.sports_rounded, const Color(0xFF64748B)),
      };

  bool get _isToday {
    final now = DateTime.now();
    return widget.day.year == now.year &&
        widget.day.month == now.month &&
        widget.day.day == now.day;
  }

  Future<void> _openExerciseDetail(ExerciseLibraryItem item) async {
    HapticFeedback.lightImpact();
    _searchFocus.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
    final logged = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _ExerciseDetailLogSheet(
        item: item,
        day: widget.day,
        userWeightKg: _userWeightKg,
        lastLog: _recentMap[item.id],
      ),
    );
    if (logged == true && mounted) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final filters = _recentMap.isEmpty
        ? _baseFilters.where((f) => f.$1 != 'recent').toList()
        : _baseFilters;

    return Scaffold(
      backgroundColor: palette.canvas,
      appBar: AppBar(
        backgroundColor: palette.canvas,
        surfaceTintColor: Colors.transparent,
        title: Row(
          children: [
            Text(
              _totalCount > 0 ? '动作库（$_totalCount）' : '动作库',
              style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700),
            ),
            if (!_isToday) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  '${widget.day.month}/${widget.day.day}',
                  style: text.labelSmall?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: TextField(
              controller: _searchCtrl,
              focusNode: _searchFocus,
              onChanged: (_) => _reload(),
              decoration: InputDecoration(
                hintText: '搜索动作、肌群或器械（如 卧推、深蹲、哑铃、腹肌）',
                prefixIcon: Icon(Icons.search_rounded, color: palette.textMuted),
                suffixIcon: _searchCtrl.text.isNotEmpty
                    ? IconButton(
                        icon: Icon(
                          Icons.close_rounded,
                          size: 18,
                          color: palette.textMuted,
                        ),
                        onPressed: () {
                          _searchCtrl.clear();
                          _reload();
                        },
                      )
                    : null,
                filled: true,
                fillColor: palette.surface,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide(
                    color: palette.border.withValues(alpha: 0.6),
                    width: 0.8,
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide(color: scheme.primary, width: 1.3),
                ),
              ),
            ),
          ),
          SizedBox(
            height: 36,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              itemCount: filters.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final (code, label) = filters[index];
                final selected = _bodyPart == code;
                return ChoiceChip(
                  showCheckmark: false,
                  label: Text(
                    code == 'recent' ? '$label (${_recentMap.length})' : label,
                  ),
                  selected: selected,
                  onSelected: (_) {
                    HapticFeedback.selectionClick();
                    setState(() => _bodyPart = code);
                    _reload();
                  },
                  selectedColor: scheme.primary.withValues(alpha: 0.18),
                  backgroundColor: palette.surface,
                  labelStyle: text.labelMedium?.copyWith(
                    color: selected ? scheme.primary : palette.textStrong,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  side: BorderSide(
                    color: selected
                        ? scheme.primary.withValues(alpha: 0.55)
                        : palette.border.withValues(alpha: 0.5),
                    width: 0.8,
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _items.isEmpty
                    ? Center(
                        child: Text(
                          '没有找到匹配的动作',
                          style: text.bodyMedium?.copyWith(
                            color: palette.textMuted,
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
                        itemCount: _items.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 9),
                        itemBuilder: (context, index) {
                          final item = _items[index];
                          final recentLog = _recentMap[item.id];
                          final (icon, tint) = _bodyPartVisual(item.bodyPartCode);
                          return AppCard(
                            borderRadius: 20,
                            padding: EdgeInsets.zero,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(20),
                              onTap: () => _openExerciseDetail(item),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  13,
                                  12,
                                  12,
                                  12,
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      width: 42,
                                      height: 42,
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(
                                          begin: Alignment.topLeft,
                                          end: Alignment.bottomRight,
                                          colors: [
                                            tint.withValues(
                                              alpha: isDark ? 0.28 : 0.18,
                                            ),
                                            tint.withValues(
                                              alpha: isDark ? 0.14 : 0.08,
                                            ),
                                          ],
                                        ),
                                        borderRadius: BorderRadius.circular(13),
                                        border: Border.all(
                                          color: tint.withValues(alpha: 0.28),
                                          width: 0.8,
                                        ),
                                      ),
                                      child: Icon(icon, size: 20, color: tint),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Expanded(
                                                child: Text(
                                                  item.displayName,
                                                  maxLines: 2,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: text.titleSmall
                                                      ?.copyWith(
                                                    color: palette.textStrong,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 6),
                                              Icon(
                                                Icons.chevron_right_rounded,
                                                size: 19,
                                                color: palette.textMuted,
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 6),
                                          Wrap(
                                            spacing: 6,
                                            runSpacing: 4,
                                            children: [
                                              if (recentLog != null)
                                                _TagPill(
                                                  label:
                                                      '上次 ${recentLog.shortSummary}',
                                                  color: scheme.primary,
                                                  filled: true,
                                                ),
                                              _TagPill(
                                                label: item.bodyPartZh,
                                                color: tint,
                                              ),
                                              _TagPill(
                                                label: item.targetZh,
                                                color: palette.fatColor,
                                              ),
                                              _TagPill(
                                                label: item.equipmentZh,
                                                color: palette.textMuted,
                                              ),
                                            ],
                                          ),
                                          if (item.stepsZh.isNotEmpty) ...[
                                            const SizedBox(height: 6),
                                            Text(
                                              item.stepsZh.first,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: text.bodySmall?.copyWith(
                                                color: palette.textMuted,
                                                fontSize: 11.5,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

class _TagPill extends StatelessWidget {
  final String label;
  final Color color;
  final bool filled;

  const _TagPill({
    required this.label,
    required this.color,
    this.filled = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: filled ? 0.16 : 0.11),
        borderRadius: BorderRadius.circular(7),
        border: filled
            ? Border.all(color: color.withValues(alpha: 0.35), width: 0.7)
            : null,
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: filled ? FontWeight.w700 : FontWeight.w600,
              fontSize: 10.5,
            ),
      ),
    );
  }
}

class _ExerciseDetailLogSheet extends StatefulWidget {
  final ExerciseLibraryItem item;
  final DateTime day;
  final double userWeightKg;
  final RecentExerciseLog? lastLog;

  const _ExerciseDetailLogSheet({
    required this.item,
    required this.day,
    required this.userWeightKg,
    this.lastLog,
  });

  @override
  State<_ExerciseDetailLogSheet> createState() =>
      _ExerciseDetailLogSheetState();
}

class _ExerciseDetailLogSheetState extends State<_ExerciseDetailLogSheet> {
  static const _durations = [10, 15, 20, 30, 45, 60];
  static const _setPresets = [3, 4, 5, 6];
  static const _repPresets = [8, 10, 12, 15, 20];
  static const _weightPresets = [0.0, 10.0, 20.0, 40.0, 60.0];

  late bool _bySets;
  late int _sets;
  late int _reps;
  late double _weightKg;
  late final TextEditingController _weightCtrl;
  late int _minutes;
  bool _showSteps = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final prev = widget.lastLog;
    _bySets = prev?.bySets ?? (widget.item.bodyPartCode != 'cardio');
    _sets = prev?.sets ?? 4;
    _reps = prev?.reps ?? 12;
    _weightKg = prev?.weightKg ?? 0.0;
    _minutes = prev?.minutes ?? 20;
    _weightCtrl = TextEditingController(
      text: _weightKg > 0 ? _formatWeight(_weightKg) : '',
    );
  }

  @override
  void dispose() {
    _weightCtrl.dispose();
    super.dispose();
  }

  bool get _isToday {
    final now = DateTime.now();
    return widget.day.year == now.year &&
        widget.day.month == now.month &&
        widget.day.day == now.day;
  }

  double get _effectiveMinutes {
    if (!_bySets) return _minutes.toDouble();
    final secPerSet = _reps * 3.5 + 60.0;
    return ((_sets * secPerSet) / 60.0).clamp(1.0, 180.0);
  }

  double get _effectiveMets {
    final base = widget.item.estimatedMets;
    if (!_bySets || _weightKg <= 0) return base;
    final loadFactor =
        (_weightKg / (widget.userWeightKg > 0 ? widget.userWeightKg : 65.0))
            .clamp(0.0, 1.5);
    return base * (1.0 + loadFactor * 0.25);
  }

  double get _burnedKcal =>
      (_effectiveMets * 3.5 * widget.userWeightKg / 200.0) * _effectiveMinutes;

  String _formatWeight(double w) =>
      w == w.roundToDouble() ? w.round().toString() : w.toStringAsFixed(1);

  String get _loggedTitle {
    if (!_bySets) return widget.item.displayName;
    final weightSuffix = _weightKg > 0 ? ' ${_formatWeight(_weightKg)}kg' : '';
    return '${widget.item.displayName} $_sets组×$_reps次$weightSuffix';
  }

  Future<void> _submit() async {
    if (_saving) return;
    setState(() => _saving = true);
    HapticFeedback.lightImpact();

    final burned = _burnedKcal.roundToDouble();
    final activity = UserActivityEntity(
      IdGenerator.getUniqueID(),
      _effectiveMinutes.roundToDouble(),
      burned,
      widget.day,
      PhysicalActivityEntity(
        PhysicalActivityEntity.customCode,
        _loggedTitle,
        '$_loggedTitle（${widget.item.bodyPartZh} · ${widget.item.targetZh}）',
        _effectiveMets,
        const [],
        widget.item.bodyPartCode == 'cardio'
            ? PhysicalActivityTypeEntity.running
            : PhysicalActivityTypeEntity.conditioningExercise,
      ),
      userKcal: burned,
      sourceReportedKcal: burned,
    );
    await locator<LogUserActivityUsecase>().logActivity(
      activity,
      day: widget.day,
    );
    await RecentExerciseStore.record(
      RecentExerciseLog(
        exerciseId: widget.item.id,
        bySets: _bySets,
        sets: _sets,
        reps: _reps,
        weightKg: _weightKg,
        minutes: _minutes,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    locator<HomeBloc>().add(const LoadItemsEvent());
    reloadDiaryAndTrends();
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  Widget _stepper({
    required String label,
    required int value,
    required String unit,
    required VoidCallback onDec,
    required VoidCallback onInc,
    required AppPalette palette,
    required ColorScheme scheme,
  }) {
    final text = Theme.of(context).textTheme;
    Widget circleBtn(IconData icon, VoidCallback onTap) {
      return Material(
        color: palette.surface,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 30,
            height: 30,
            child: Icon(icon, size: 18, color: scheme.primary),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      decoration: BoxDecoration(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Text(
            label,
            style: text.labelSmall?.copyWith(
              color: palette.textMuted,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              circleBtn(Icons.remove_rounded, onDec),
              Flexible(
                child: Text(
                  '$value$unit',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleMedium?.copyWith(
                    color: palette.textStrong,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              circleBtn(Icons.add_rounded, onInc),
            ],
          ),
        ],
      ),
    );
  }

  Widget _presetRow<T>({
    required List<(T, String)> items,
    required bool Function(T) isSelected,
    required ValueChanged<T> onSelect,
    required AppPalette palette,
    required ColorScheme scheme,
  }) {
    final text = Theme.of(context).textTheme;
    return Row(
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          Expanded(
            child: Builder(
              builder: (context) {
                final (val, label) = items[i];
                final selected = isSelected(val);
                return GestureDetector(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    onSelect(val);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: selected
                          ? scheme.primary.withValues(alpha: 0.14)
                          : palette.surfaceMuted,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: selected
                            ? scheme.primary
                            : Colors.transparent,
                        width: 1.1,
                      ),
                    ),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.labelMedium?.copyWith(
                        color: selected ? scheme.primary : palette.textStrong,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                        fontSize: 12,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final (icon, tint) =
        _ExerciseLibraryPageState._bodyPartVisual(widget.item.bodyPartCode);

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.84,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: tint.withValues(alpha: isDark ? 0.24 : 0.14),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(icon, size: 22, color: tint),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.item.displayName,
                        style: text.titleMedium?.copyWith(
                          color: palette.textStrong,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (!_isToday)
                            _TagPill(
                              label: '记入 ${widget.day.month}/${widget.day.day}',
                              color: scheme.primary,
                              filled: true,
                            ),
                          _TagPill(label: widget.item.bodyPartZh, color: tint),
                          _TagPill(
                            label: widget.item.targetZh,
                            color: palette.fatColor,
                          ),
                          _TagPill(
                            label: widget.item.equipmentZh,
                            color: palette.textMuted,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 记录方式切换
                    Row(
                      children: [
                        Text(
                          '训练量',
                          style: text.titleSmall?.copyWith(
                            color: palette.textStrong,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (widget.lastLog != null) ...[
                          const SizedBox(width: 8),
                          Text(
                            '已预填上次配置',
                            style: text.labelSmall?.copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: palette.surfaceMuted,
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final (isSets, label) in [
                                (true, '按组数'),
                                (false, '按时长'),
                              ])
                                GestureDetector(
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    setState(() => _bySets = isSets);
                                  },
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 150),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: _bySets == isSets
                                          ? palette.surface
                                          : Colors.transparent,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      label,
                                      style: text.labelMedium?.copyWith(
                                        color: _bySets == isSets
                                            ? scheme.primary
                                            : palette.textMuted,
                                        fontWeight: _bySets == isSets
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (_bySets) ...[
                      Row(
                        children: [
                          Expanded(
                            child: _stepper(
                              label: '组数',
                              value: _sets,
                              unit: '组',
                              onDec: () {
                                if (_sets > 1) {
                                  HapticFeedback.selectionClick();
                                  setState(() => _sets--);
                                }
                              },
                              onInc: () {
                                if (_sets < 30) {
                                  HapticFeedback.selectionClick();
                                  setState(() => _sets++);
                                }
                              },
                              palette: palette,
                              scheme: scheme,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _stepper(
                              label: '每组',
                              value: _reps,
                              unit: '次',
                              onDec: () {
                                if (_reps > 1) {
                                  HapticFeedback.selectionClick();
                                  setState(() => _reps--);
                                }
                              },
                              onInc: () {
                                if (_reps < 100) {
                                  HapticFeedback.selectionClick();
                                  setState(() => _reps++);
                                }
                              },
                              palette: palette,
                              scheme: scheme,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      _presetRow<int>(
                        items: [for (final s in _setPresets) (s, '$s组')],
                        isSelected: (s) => _sets == s,
                        onSelect: (s) => setState(() => _sets = s),
                        palette: palette,
                        scheme: scheme,
                      ),
                      const SizedBox(height: 6),
                      _presetRow<int>(
                        items: [for (final r in _repPresets) (r, '$r次')],
                        isSelected: (r) => _reps == r,
                        onSelect: (r) => setState(() => _reps = r),
                        palette: palette,
                        scheme: scheme,
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _weightCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(
                            RegExp(r'^\d*\.?\d{0,1}'),
                          ),
                        ],
                        onChanged: (v) {
                          setState(() {
                            _weightKg = double.tryParse(v.trim()) ?? 0.0;
                          });
                        },
                        decoration: InputDecoration(
                          labelText: '负重（可选，自重留空）',
                          suffixText: 'kg',
                          filled: true,
                          fillColor: palette.surfaceMuted,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 11,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      _presetRow<double>(
                        items: [
                          for (final w in _weightPresets)
                            (w, w == 0 ? '自重' : '${_formatWeight(w)}kg'),
                        ],
                        isSelected: (w) => (_weightKg - w).abs() < 0.05,
                        onSelect: (w) => setState(() {
                          _weightKg = w;
                          _weightCtrl.text = w == 0 ? '' : _formatWeight(w);
                        }),
                        palette: palette,
                        scheme: scheme,
                      ),
                    ] else ...[
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final m in _durations)
                            ChoiceChip(
                              showCheckmark: false,
                              label: Text('$m 分钟'),
                              selected: _minutes == m,
                              onSelected: (_) {
                                HapticFeedback.selectionClick();
                                setState(() => _minutes = m);
                              },
                            ),
                        ],
                      ),
                    ],
                    if (widget.item.stepsZh.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Container(
                        decoration: BoxDecoration(
                          color: palette.surfaceMuted.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          children: [
                            InkWell(
                              borderRadius: BorderRadius.circular(16),
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() => _showSteps = !_showSteps);
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 11,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.menu_book_outlined,
                                      size: 17,
                                      color: scheme.primary,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      '动作要领（${widget.item.stepsZh.length} 步）',
                                      style: text.titleSmall?.copyWith(
                                        color: palette.textStrong,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const Spacer(),
                                    Icon(
                                      _showSteps
                                          ? Icons.keyboard_arrow_up_rounded
                                          : Icons.keyboard_arrow_down_rounded,
                                      size: 20,
                                      color: palette.textMuted,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            AnimatedSize(
                              alignment: Alignment.topCenter,
                              duration: const Duration(milliseconds: 200),
                              curve: Curves.easeOutCubic,
                              child: _showSteps
                                  ? Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        14,
                                        0,
                                        14,
                                        12,
                                      ),
                                      child: Column(
                                        children: [
                                          for (var i = 0;
                                              i < widget.item.stepsZh.length;
                                              i++)
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                top: 8,
                                              ),
                                              child: Row(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Container(
                                                    width: 20,
                                                    height: 20,
                                                    alignment: Alignment.center,
                                                    decoration: BoxDecoration(
                                                      color: scheme.primary
                                                          .withValues(
                                                        alpha: 0.14,
                                                      ),
                                                      shape: BoxShape.circle,
                                                    ),
                                                    child: Text(
                                                      '${i + 1}',
                                                      style: text.labelSmall
                                                          ?.copyWith(
                                                        color: scheme.primary,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        fontSize: 11,
                                                      ),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 8),
                                                  Expanded(
                                                    child: Text(
                                                      widget.item.stepsZh[i],
                                                      style: text.bodySmall
                                                          ?.copyWith(
                                                        color:
                                                            palette.textStrong,
                                                        height: 1.45,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                        ],
                                      ),
                                    )
                                  : const SizedBox(
                                      width: double.infinity,
                                      height: 0,
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                onPressed: _saving ? null : _submit,
                style: FilledButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: Text(
                  _bySets
                      ? '记入运动 · $_sets组×$_reps次 · 约 ${_burnedKcal.round()} 千卡'
                      : '记入运动 · $_minutes分钟 · 约 ${_burnedKcal.round()} 千卡',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
