import 'package:auto_size_text/auto_size_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/utils/ai_credential_storage.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/cloud_sync/data/cloud_sync_config.dart';
import 'package:opennutritracker/features/cloud_sync/data/cloud_sync_service.dart';
import 'package:opennutritracker/features/home/data/daily_diet_analysis_service.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/ai_assist_dialog.dart';
import 'package:opennutritracker/features/webdav/data/webdav_config.dart';
import 'package:opennutritracker/features/webdav/data/webdav_sync_service.dart';
import 'package:opennutritracker/features/webdav/presentation/webdav_sync_page.dart';

/// 首页「今日餐食」右侧「分析今日饮食」底部智能分析面板：
/// - 若已配置 WebDAV 结伴对象，顶部自动提供「我的今日 / TA 的今日」一键切换，拉取对方今日快照直接 AI 分析；
/// - 若已配置 WebDAV，标题栏提供一键云同步本人今日快照；
/// - 未配置 AI 或网络异常时自动回退本地即时评估。
Future<void> showDailyDietAnalysisSheet(
  BuildContext context, {
  required DailyDietSnapshot snapshot,
  bool startWithPartner = false,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => DraggableScrollableSheet(
      initialChildSize: 0.84,
      minChildSize: 0.55,
      maxChildSize: 0.94,
      expand: false,
      builder: (context, scrollCtrl) => _DailyDietAnalysisSheetContent(
        scrollController: scrollCtrl,
        mySnapshot: snapshot,
        startWithPartner: startWithPartner,
      ),
    ),
  );
}

class _DailyDietAnalysisSheetContent extends StatefulWidget {
  final ScrollController scrollController;
  final DailyDietSnapshot mySnapshot;
  final bool startWithPartner;

  const _DailyDietAnalysisSheetContent({
    required this.scrollController,
    required this.mySnapshot,
    required this.startWithPartner,
  });

  @override
  State<_DailyDietAnalysisSheetContent> createState() =>
      _DailyDietAnalysisSheetContentState();
}

class _DailyDietAnalysisSheetContentState
    extends State<_DailyDietAnalysisSheetContent> {
  CloudSyncConfig _cloud = const CloudSyncConfig();
  WebDavConfig _webDav = const WebDavConfig();
  bool _viewingPartner = false;
  bool _loading = true;
  bool _syncingMine = false;
  String? _syncStatusText;
  String? _partnerFetchError;
  Future<Map<String,dynamic>>? _nutrition;
  DailyDietSnapshot? _partnerSnapshot;
  DailyDietAnalysisResult? _result;
  String? _aiNotice;
  bool _missingConfig = false;

  bool get _hasAnyCloudConfigured =>
      _cloud.isConfigured || _webDav.isConfigured;

  bool get _hasAnyPartner => _cloud.hasPartner || _webDav.hasPartner;

  String get _partnerLabel => _cloud.hasPartner
      ? _cloud.effectivePartnerLabel
      : _webDav.effectivePartnerLabel;

  @override
  void initState() {
    super.initState();
    _viewingPartner = widget.startWithPartner;
    _initAndAnalyze();
  }

  Future<void> _initAndAnalyze() async {
    final cloudCfg = await CloudSyncConfigStorage.read();
    final cfg = await WebDavConfigStorage.read();
    if (!mounted) return;
    setState(() {
      _cloud = cloudCfg;
      _webDav = cfg;
      if (_viewingPartner && !cloudCfg.hasPartner && !cfg.hasPartner) {
        _viewingPartner = false;
      }
    });
    await _runAnalysis();
  }

  DailyDietSnapshot get _activeSnapshot =>
      _viewingPartner ? (_partnerSnapshot ?? widget.mySnapshot) : widget.mySnapshot;

  Future<void> _runAnalysis() async {
    setState(() {
      _loading = true;
      _aiNotice = null;
      _missingConfig = false;
      _partnerFetchError = null;
    });

    DailyDietSnapshot targetSnapshot = widget.mySnapshot;
    String? subjectName;

    if (_viewingPartner) {
      subjectName = _partnerLabel;
      try {
        final fetched = _cloud.hasPartner
            ? await CloudSyncService.fetchPartnerTodaySnapshot(_cloud)
            : await WebDavSyncService.fetchPartnerTodaySnapshot(_webDav);
        if (!mounted) return;
        _partnerSnapshot = fetched;
        targetSnapshot = fetched;
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _partnerFetchError = e.toString();
          _result = null;
          _loading = false;
        });
        return;
      }
    }

    try {
      final nutrition = _nutrition = targetSnapshot.nutritionContext()
          .catchError((Object _) => <String,dynamic>{});
      final aiResult = await DailyDietAnalysisService.analyzeWithAi(
        targetSnapshot,
        nutrition: nutrition,
        subjectName: subjectName,
      );
      if (!mounted) return;
      setState(() {
        _result = aiResult;
        _loading = false;
      });
    } on DailyDietAiException catch (e) {
      if (!mounted) return;
      setState(() {
        _result = DailyDietAnalysisService.buildLocalFallback(
          targetSnapshot,
          subjectName: subjectName,
        );
        _aiNotice = e.message;
        _missingConfig = e.missingConfig;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _result = DailyDietAnalysisService.buildLocalFallback(
          targetSnapshot,
          subjectName: subjectName,
        );
        _aiNotice = 'AI 服务暂时不可用，已先生成本地即时评估';
        _loading = false;
      });
    }
  }

  Future<void> _syncMineNow() async {
    if (_syncingMine || !_hasAnyCloudConfigured) return;
    HapticFeedback.lightImpact();
    setState(() {
      _syncingMine = true;
      _syncStatusText = null;
    });
    try {
      if (_cloud.isConfigured) {
        await CloudSyncService.uploadTodaySnapshot(
          widget.mySnapshot,
          configOverride: _cloud,
        );
      }
      if (_webDav.isConfigured) {
        await WebDavSyncService.uploadTodaySnapshot(_webDav, widget.mySnapshot);
      }
      if (!mounted) return;
      setState(() {
        _syncingMine = false;
        _syncStatusText = _cloud.isConfigured
            ? '已将我的今日数据同步至轻数云端'
            : '已将我的今日数据同步至 WebDAV';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _syncingMine = false;
        _syncStatusText = '同步失败：$e';
      });
    }
  }

  Future<void> _openAiConfig() async {
    HapticFeedback.lightImpact();
    await showDialog<void>(
      context: context,
      builder: (_) => AiAssistDialog(
        storage: locator<AiCredentialStorage>(),
      ),
    );
    if (mounted) {
      _runAnalysis();
    }
  }

  Future<void> _openWebDavPage() async {
    HapticFeedback.lightImpact();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const WebDavSyncPage()),
    );
    if (mounted) {
      await _initAndAnalyze();
    }
  }

  String _formatUpdatedTime(String? iso, String? dateKey) {
    if (iso == null || iso.isEmpty) return dateKey ?? '';
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return dateKey ?? '';
    final now = DateTime.now();
    final isToday =
        dt.year == now.year && dt.month == now.month && dt.day == now.day;
    final hhmm =
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    return isToday ? '更新于今天 $hhmm' : '更新于 ${dt.month}/${dt.day} $hhmm';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final s = _activeSnapshot;

    final kcalPct = s.totalKcalDaily <= 0
        ? 0
        : ((s.totalKcalSupplied / s.totalKcalDaily) * 100).round();
    final proteinPct = s.proteinGoal <= 0
        ? 0
        : ((s.proteinIntake / s.proteinGoal) * 100).round();
    final carbsPct =
        s.carbsGoal <= 0 ? 0 : ((s.carbsIntake / s.carbsGoal) * 100).round();
    final waterPct = s.waterGoalMl <= 0
        ? 0
        : ((s.waterMlToday / s.waterGoalMl) * 100).round();

    return ListView(
      controller: widget.scrollController,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
      children: [
        // 顶部标题栏
        Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(
                Icons.auto_awesome_rounded,
                size: 18,
                color: scheme.primary,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _viewingPartner ? '$_partnerLabel的今日饮食' : '今日饮食分析',
                style: text.titleLarge,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (_hasAnyCloudConfigured && !_viewingPartner)
              IconButton(
                tooltip: '同步我的今日到云端',
                onPressed: _syncingMine ? null : _syncMineNow,
                icon: _syncingMine
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: scheme.primary,
                        ),
                      )
                    : Icon(Icons.cloud_upload_outlined, color: scheme.primary),
              ),
            if (!_loading)
              IconButton(
                tooltip: '重新分析',
                onPressed: () {
                  HapticFeedback.lightImpact();
                  _runAnalysis();
                },
                icon: Icon(Icons.refresh_rounded, color: palette.textMuted),
              ),
            IconButton(
              onPressed: () => Navigator.of(context).pop(),
              icon: Icon(Icons.close_rounded, color: palette.textMuted),
            ),
          ],
        ),

        // 结伴切换胶囊（已配结伴显示双切换，未配结伴则不打扰、仅在底部保留配置入口）
        if (_hasAnyPartner) ...[
          const SizedBox(height: 8),
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: [
              const ButtonSegment(value: false, label: Text('我的今日')),
              ButtonSegment(
                value: true,
                label: Text('$_partnerLabel的今日'),
              ),
            ],
            selected: {_viewingPartner},
            onSelectionChanged: (sel) {
              HapticFeedback.selectionClick();
              final next = sel.first;
              if (next == _viewingPartner) return;
              setState(() => _viewingPartner = next);
              _runAnalysis();
            },
          ),
        ],

        if (_syncStatusText != null) ...[
          const SizedBox(height: 8),
          Text(
            _syncStatusText!,
            style: text.labelSmall?.copyWith(color: scheme.primary),
          ),
        ],
        const SizedBox(height: 10),

        // 结伴对象拉取失败态
        if (_viewingPartner && _partnerFetchError != null) ...[
          AppCard(
            borderRadius: 20,
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.cloud_off_rounded, color: scheme.error),
                    const SizedBox(width: 8),
                    Text(
                      '暂未获取到${_webDav.effectivePartnerLabel}的今日数据',
                      style: text.titleSmall,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  _partnerFetchError!,
                  style: text.bodySmall?.copyWith(color: palette.textMuted),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    FilledButton.tonal(
                      onPressed: _runAnalysis,
                      child: const Text('重新拉取'),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: _openWebDavPage,
                      child: const Text('检查 WebDAV 设置'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ] else ...[
          if (_viewingPartner && _partnerSnapshot != null) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Icon(Icons.favorite_rounded, size: 14, color: scheme.primary),
                  const SizedBox(width: 6),
                  Text(
                    '来自 WebDAV /${_webDav.effectivePartnerAccount} · ${_formatUpdatedTime(_partnerSnapshot!.updatedAtIso, _partnerSnapshot!.dateKey)}',
                    style: text.labelSmall?.copyWith(color: palette.textMuted),
                  ),
                ],
              ),
            ),
          ],

          // 今日 4 项数据概览条
          if (!_viewingPartner || _partnerSnapshot != null) ...[
            Row(
              children: [
                Expanded(
                  child: _MiniStatChip(
                    label: '热量',
                    value: '$kcalPct%',
                    sub: '${s.totalKcalSupplied.round()}千卡',
                    color: s.totalKcalLeft < 0 ? scheme.error : scheme.primary,
                    palette: palette,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _MiniStatChip(
                    label: '蛋白',
                    value: '$proteinPct%',
                    sub: '${s.proteinIntake.round()}g',
                    color: scheme.secondary,
                    palette: palette,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _MiniStatChip(
                    label: '碳水',
                    value: '$carbsPct%',
                    sub: '${s.carbsIntake.round()}g',
                    color: scheme.primary,
                    palette: palette,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _MiniStatChip(
                    label: '饮水',
                    value: '$waterPct%',
                    sub: '${s.waterMlToday}ml',
                    color: scheme.tertiary,
                    palette: palette,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
          ],

          if (_loading)
            AppCard(
              borderRadius: 20,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
              child: Column(
                children: [
                  SizedBox(
                    width: 30,
                    height: 30,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.8,
                      color: scheme.primary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    _viewingPartner
                        ? '正在拉取并分析${_webDav.effectivePartnerLabel}的今日饮食...'
                        : '正在结合今日三餐、营养素与饮水深度分析...',
                    style: text.bodyMedium?.copyWith(color: palette.textStrong),
                  ),
                  if (!_viewingPartner) ...[
                    const SizedBox(height: 4),
                    Text(
                      '共纳入 ${s.totalMealCount} 条饮食记录与 ${s.totalActivityCount} 条运动记录',
                      style: text.labelSmall?.copyWith(color: palette.textMuted),
                    ),
                  ],
                ],
              ),
            )
          else if (_result case final res?) ...[
            if (_aiNotice != null) ...[
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: scheme.primary.withValues(alpha: 0.2),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 18,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _aiNotice!,
                        style:
                            text.bodySmall?.copyWith(color: palette.textStrong),
                      ),
                    ),
                    const SizedBox(width: 6),
                    TextButton(
                      onPressed: _missingConfig ? _openAiConfig : _runAnalysis,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        minimumSize: const Size(0, 32),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(_missingConfig ? '去配置' : '重试'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],

            // 综合评分 + 一句话结论卡
            _ScoreHeroCard(
              result: res,
              palette: palette,
              scheme: scheme,
            ),
            const SizedBox(height: 12),

            FutureBuilder<Map<String,dynamic>>(
              key: ObjectKey(_nutrition),
              future: _nutrition,
              builder: (context, snapshot) {
                if (!snapshot.hasData) return const SizedBox.shrink();
                final info = DailyDietAnalysisService.formatNutrition(snapshot.data!);
                return Column(children: [
                  if (info.micros.isNotEmpty || s.totalMealCount > 0)
                    _InsightCard(
                      title: '微量元素',
                      icon: Icons.grain_rounded,
                      accent: scheme.secondary,
                      palette: palette,
                      items: [
                        if (info.incomplete) '数据不完整，≥ 仅表示已记录的下界。',
                        ...info.micros.where((line) => !line.contains('：未知')),
                      ],
                    ),
                  if (info.supplements.isNotEmpty)
                    _InsightCard(title: '补剂与活性成分', icon: Icons.medication_outlined,
                      accent: scheme.tertiary, palette: palette, items: info.supplements),
                  const SizedBox(height: 10),
                ]);
              },
            ),

            // 查看结伴对象时，顺带展示 TA 的今日餐食明细卡
            if (_viewingPartner && _partnerSnapshot != null) ...[
              _PartnerMealsCard(
                snapshot: _partnerSnapshot!,
                partnerLabel: _webDav.effectivePartnerLabel,
                palette: palette,
                scheme: scheme,
              ),
              const SizedBox(height: 10),
            ],

            if (res.highlights.isNotEmpty) ...[
              _InsightCard(
                title: '做得不错',
                icon: Icons.check_circle_rounded,
                accent: scheme.secondary,
                items: res.highlights,
                palette: palette,
              ),
              const SizedBox(height: 10),
            ],

            if (res.gaps.isNotEmpty) ...[
              _InsightCard(
                title: '需要注意',
                icon: Icons.error_outline_rounded,
                accent: scheme.tertiary,
                items: res.gaps,
                palette: palette,
              ),
              const SizedBox(height: 10),
            ],

            if (res.nextMealAdvice.isNotEmpty)
              _InsightCard(
                title: _viewingPartner
                    ? '给${_webDav.effectivePartnerLabel}的贴心建议'
                    : '下一餐建议',
                icon: Icons.restaurant_menu_rounded,
                accent: scheme.primary,
                items: res.nextMealAdvice,
                palette: palette,
              ),
          ],
        ],
      ],
    );
  }
}

class _PartnerMealsCard extends StatelessWidget {
  final DailyDietSnapshot snapshot;
  final String partnerLabel;
  final AppPalette palette;
  final ColorScheme scheme;

  const _PartnerMealsCard({
    required this.snapshot,
    required this.partnerLabel,
    required this.palette,
    required this.scheme,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final groups = snapshot.mealGroupsForDisplay;
    final nonEmpty =
        groups.entries.where((e) => e.value.isNotEmpty).toList();

    return AppCard(
      borderRadius: 18,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.lunch_dining_rounded, size: 17, color: scheme.primary),
              const SizedBox(width: 6),
              Text(
                '$partnerLabel今天吃了什么',
                style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (nonEmpty.isEmpty)
            Text(
              '今天还没有餐食记录',
              style: text.bodySmall?.copyWith(color: palette.textMuted),
            )
          else
            for (final entry in nonEmpty) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 38,
                      child: Text(
                        entry.key,
                        style: text.labelMedium?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        entry.value.join('、'),
                        style: text.bodySmall?.copyWith(
                          color: palette.textStrong,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
        ],
      ),
    );
  }
}

class _MiniStatChip extends StatelessWidget {
  final String label;
  final String value;
  final String sub;
  final Color color;
  final AppPalette palette;

  const _MiniStatChip({
    required this.label,
    required this.value,
    required this.sub,
    required this.color,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      decoration: BoxDecoration(
        color: palette.surfaceMuted.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          Text(
            label,
            style: text.labelSmall?.copyWith(color: palette.textMuted),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: text.titleSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            sub,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: text.labelSmall?.copyWith(
              color: palette.textMuted,
              fontSize: 10.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _ScoreHeroCard extends StatelessWidget {
  final DailyDietAnalysisResult result;
  final AppPalette palette;
  final ColorScheme scheme;

  const _ScoreHeroCard({
    required this.result,
    required this.palette,
    required this.scheme,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scoreColor = result.score >= 80
        ? scheme.secondary
        : result.score >= 65
            ? scheme.tertiary
            : scheme.error;

    return AppCard(
      borderRadius: 20,
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 68,
            height: 68,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox(
                  width: 68,
                  height: 68,
                  child: CircularProgressIndicator(
                    value: (result.score / 100).clamp(0.0, 1.0),
                    strokeWidth: 6,
                    backgroundColor: palette.surfaceMuted,
                    valueColor: AlwaysStoppedAnimation<Color>(scoreColor),
                    strokeCap: StrokeCap.round,
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${result.score}',
                      style: text.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: scoreColor,
                        height: 1.0,
                      ),
                    ),
                    Text(
                      '分',
                      style: text.labelSmall?.copyWith(
                        color: palette.textMuted,
                        fontSize: 10.5,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    result.sourceLabel,
                    style: text.labelSmall?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  result.headline,
                  style: text.bodyMedium?.copyWith(
                    color: palette.textStrong,
                    fontWeight: FontWeight.w600,
                    height: 1.4,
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

class _InsightCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final Color accent;
  final List<String> items;
  final AppPalette palette;

  const _InsightCard({
    required this.title,
    required this.icon,
    required this.accent,
    required this.items,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return AppCard(
      borderRadius: 18,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: accent),
              const SizedBox(width: 6),
              Expanded(child: AutoSizeText(
                title,
                maxLines: 1,
                minFontSize: 12,
                overflow: TextOverflow.ellipsis,
                style: text.titleSmall?.copyWith(
                  color: palette.textStrong,
                  fontWeight: FontWeight.w700,
                ),
              )),
            ],
          ),
          const SizedBox(height: 10),
          for (int i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Container(
                    width: 5,
                    height: 5,
                    decoration: BoxDecoration(
                      color: accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    items[i],
                    style: text.bodyMedium?.copyWith(
                      color: palette.textStrong,
                      height: 1.42,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
