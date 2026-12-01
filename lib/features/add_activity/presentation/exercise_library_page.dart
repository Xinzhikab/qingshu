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

/// 开源中文动作库（1,324 个动作，MIT 协议，纯文字步骤，不含动图）。
class ExerciseLibraryPage extends StatefulWidget {
  final DateTime day;

  const ExerciseLibraryPage({super.key, required this.day});

  @override
  State<ExerciseLibraryPage> createState() => _ExerciseLibraryPageState();
}

class _ExerciseLibraryPageState extends State<ExerciseLibraryPage> {
  static const _filters = <(String, String)>[
    ('all', '全部'),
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
    try {
      final user = await locator<GetUserUsecase>().getUserData();
      _userWeightKg = user.weightKG;
    } catch (_) {}
    if (!mounted) return;
    _totalCount = all.length;
    await _reload();
  }

  Future<void> _reload() async {
    final list = await ExerciseLibraryDataSource.instance.search(
      query: _searchCtrl.text,
      bodyPartCode: _bodyPart,
      limit: 150,
    );
    if (!mounted) return;
    setState(() {
      _items = list;
      _loading = false;
    });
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

    return Scaffold(
      backgroundColor: palette.canvas,
      appBar: AppBar(
        backgroundColor: palette.canvas,
        surfaceTintColor: Colors.transparent,
        title: Text(
          _totalCount > 0 ? '动作库（$_totalCount）' : '动作库',
          style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700),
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
                hintText: '搜索动作、肌群或器械（如 卧推、哑铃、腹肌、bench）',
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
                fillColor: palette.surfaceMuted,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          SizedBox(
            height: 36,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              itemCount: _filters.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final (code, label) = _filters[index];
                final selected = _bodyPart == code;
                return ChoiceChip(
                  showCheckmark: false,
                  label: Text(label),
                  selected: selected,
                  onSelected: (_) {
                    HapticFeedback.selectionClick();
                    setState(() => _bodyPart = code);
                    _reload();
                  },
                  selectedColor: scheme.primary.withValues(alpha: 0.20),
                  labelStyle: text.labelMedium?.copyWith(
                    color: selected ? scheme.primary : palette.textStrong,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(11),
                  ),
                  side: BorderSide(
                    color: selected
                        ? scheme.primary.withValues(alpha: 0.5)
                        : Colors.transparent,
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
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final item = _items[index];
                          return AppCard(
                            borderRadius: 18,
                            padding: EdgeInsets.zero,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(18),
                              onTap: () => _openExerciseDetail(item),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            item.name,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: text.titleSmall?.copyWith(
                                              color: palette.textStrong,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Icon(
                                          Icons.chevron_right_rounded,
                                          size: 20,
                                          color: palette.textMuted,
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 4,
                                      children: [
                                        _TagPill(
                                          label: item.bodyPartZh,
                                          color: scheme.primary,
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
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: text.bodySmall?.copyWith(
                                          color: palette.textMuted,
                                          height: 1.35,
                                        ),
                                      ),
                                    ],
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

  const _TagPill({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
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

  const _ExerciseDetailLogSheet({
    required this.item,
    required this.day,
    required this.userWeightKg,
  });

  @override
  State<_ExerciseDetailLogSheet> createState() =>
      _ExerciseDetailLogSheetState();
}

class _ExerciseDetailLogSheetState extends State<_ExerciseDetailLogSheet> {
  static const _durations = [10, 15, 20, 30, 45, 60];
  int _minutes = 20;
  bool _saving = false;

  double get _burnedKcal =>
      (widget.item.estimatedMets * 3.5 * widget.userWeightKg / 200.0) *
      _minutes;

  Future<void> _submit() async {
    if (_saving) return;
    setState(() => _saving = true);
    HapticFeedback.lightImpact();

    final burned = _burnedKcal.roundToDouble();
    final activity = UserActivityEntity(
      IdGenerator.getUniqueID(),
      _minutes.toDouble(),
      burned,
      widget.day,
      PhysicalActivityEntity(
        PhysicalActivityEntity.customCode,
        widget.item.name,
        '${widget.item.name}（${widget.item.bodyPartZh} · ${widget.item.targetZh}）',
        widget.item.estimatedMets,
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
    locator<HomeBloc>().add(const LoadItemsEvent());
    reloadDiaryAndTrends();
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.80,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.item.name,
              style: text.titleLarge?.copyWith(
                color: palette.textStrong,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _TagPill(label: '部位：${widget.item.bodyPartZh}', color: scheme.primary),
                _TagPill(label: '目标肌群：${widget.item.targetZh}', color: palette.fatColor),
                _TagPill(label: '器械：${widget.item.equipmentZh}', color: palette.textMuted),
              ],
            ),
            const SizedBox(height: 14),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '动作要领',
                      style: text.titleSmall?.copyWith(
                        color: palette.textStrong,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (widget.item.stepsZh.isEmpty)
                      Text(
                        '暂无中文步骤说明',
                        style: text.bodySmall?.copyWith(color: palette.textMuted),
                      )
                    else
                      for (var i = 0; i < widget.item.stepsZh.length; i++)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                width: 20,
                                height: 20,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: scheme.primary.withValues(alpha: 0.14),
                                  shape: BoxShape.circle,
                                ),
                                child: Text(
                                  '${i + 1}',
                                  style: text.labelSmall?.copyWith(
                                    color: scheme.primary,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 11,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  widget.item.stepsZh[i],
                                  style: text.bodyMedium?.copyWith(
                                    color: palette.textStrong,
                                    height: 1.45,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    const SizedBox(height: 12),
                    Text(
                      '记录本次训练时长',
                      style: text.titleSmall?.copyWith(
                        color: palette.textStrong,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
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
                  '记入运动 · 约消耗 ${_burnedKcal.round()} 千卡',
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
