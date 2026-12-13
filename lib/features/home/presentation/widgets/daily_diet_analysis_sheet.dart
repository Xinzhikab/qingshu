import 'dart:async';

import 'package:auto_size_text/auto_size_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/utils/ai_credential_storage.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/features/add_meal/presentation/screens/bulk_add_screen.dart';
import 'package:opennutritracker/features/cloud_sync/data/cloud_sync_config.dart';
import 'package:opennutritracker/features/cloud_sync/data/cloud_sync_service.dart';
import 'package:opennutritracker/features/home/data/daily_diet_analysis_cache.dart';
import 'package:opennutritracker/features/home/data/daily_diet_analysis_service.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/ai_assist_dialog.dart';
import 'package:opennutritracker/features/webdav/data/webdav_config.dart';
import 'package:opennutritracker/features/webdav/data/webdav_sync_service.dart';
import 'package:opennutritracker/features/webdav/presentation/webdav_sync_page.dart';

/// 首页「今日餐食」右侧「分析今日饮食」底部智能分析面板：
/// - 若已配置云端/WebDAV 结伴对象，顶部提供「我的今日 / TA 的今日」一键切换；
/// - 若已配置云端/WebDAV，标题栏提供一键云同步本人今日快照；
/// - 本地即时评估先出，命中指纹缓存 0 秒秒出，AI 异步渐进刷新，异常自动回退本地兜底。
Future<void> showDailyDietAnalysisSheet(
  BuildContext context, {
  required DailyDietSnapshot snapshot,
  bool startWithPartner = false,
  http.Client? analysisClient,
  Future<DailyDietSnapshot> Function()? partnerSnapshotLoader,
  Future<Map<String, dynamic>> Function(DailyDietSnapshot, bool)? contextLoader,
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
        analysisClient: analysisClient,
        partnerSnapshotLoader: partnerSnapshotLoader,
        contextLoader: contextLoader,
      ),
    ),
  );
}

class _DailyDietAnalysisSheetContent extends StatefulWidget {
  final ScrollController scrollController;
  final DailyDietSnapshot mySnapshot;
  final bool startWithPartner;
  final http.Client? analysisClient;
  final Future<DailyDietSnapshot> Function()? partnerSnapshotLoader;
  final Future<Map<String, dynamic>> Function(DailyDietSnapshot, bool)?
  contextLoader;

  const _DailyDietAnalysisSheetContent({
    required this.scrollController,
    required this.mySnapshot,
    required this.startWithPartner,
    this.analysisClient,
    this.partnerSnapshotLoader,
    this.contextLoader,
  });

  @override
  State<_DailyDietAnalysisSheetContent> createState() =>
      _DailyDietAnalysisSheetContentState();
}

class _DailyDietAnalysisSheetContentState
    extends State<_DailyDietAnalysisSheetContent> {
  static const _quickQuestions = ['帮我配今晚菜单', '今天还能加餐吗', '外食/外卖避坑'];

  CloudSyncConfig _cloud = const CloudSyncConfig();
  WebDavConfig _webDav = const WebDavConfig();
  bool _viewingPartner = false;
  bool _loading = true;
  int _runId = 0;
  bool _cached = false;
  bool _nutritionExpanded = false;
  Map<String, dynamic> _context = {};
  final _question = TextEditingController();
  String? _answer;
  String? _followError;
  bool _asking = false;
  bool _syncingMine = false;
  String? _syncStatusText;
  String? _partnerFetchError;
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
    _result = widget.startWithPartner
        ? null
        : DailyDietAnalysisService.buildLocalFallback(widget.mySnapshot);
    _viewingPartner = widget.startWithPartner;
    _initAndAnalyze();
  }

  Future<void> _initAndAnalyze() async {
    var cloudCfg = const CloudSyncConfig();
    var cfg = const WebDavConfig();
    try {
      cloudCfg = await CloudSyncConfigStorage.read();
    } catch (_) {}
    try {
      cfg = await WebDavConfigStorage.read();
    } catch (_) {}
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

  DailyDietSnapshot get _activeSnapshot => _viewingPartner
      ? (_partnerSnapshot ?? widget.mySnapshot)
      : widget.mySnapshot;

  Future<void> _runAnalysis({bool force = false}) async {
    final run = ++_runId;
    bool valid() => mounted && run == _runId;
    setState(() {
      _loading = true;
      _cached = false;
      _answer = null;
      _followError = null;
      _asking = false;
      _context = {};
      _result = _viewingPartner
          ? null
          : DailyDietAnalysisService.buildLocalFallback(widget.mySnapshot);
      _aiNotice = null;
      _missingConfig = false;
      _partnerFetchError = null;
    });

    DailyDietSnapshot targetSnapshot = widget.mySnapshot;
    String? subjectName;

    if (_viewingPartner) {
      subjectName = _partnerLabel;
      try {
        final fetched = widget.partnerSnapshotLoader != null
            ? await widget.partnerSnapshotLoader!()
            : _cloud.hasPartner
            ? await CloudSyncService.fetchPartnerTodaySnapshot(_cloud)
            : await WebDavSyncService.fetchPartnerTodaySnapshot(_webDav);
        if (!valid()) return;
        _partnerSnapshot = fetched;
        targetSnapshot = fetched;
      } catch (e) {
        if (!valid()) return;
        setState(() {
          _partnerFetchError = e.toString();
          _result = null;
          _loading = false;
        });
        return;
      }
    }

    if (!valid()) return;
    setState(
      () => _result = DailyDietAnalysisService.buildLocalFallback(
        targetSnapshot,
        subjectName: subjectName,
      ),
    );
    try {
      final nutrition =
          widget.contextLoader?.call(targetSnapshot, _viewingPartner) ??
          DailyDietAnalysisService.prepareContext(
            targetSnapshot,
            partner: _viewingPartner,
          );
      final data = await nutrition;
      if (!valid()) return;
      setState(() {
        _context = data;
        _result = DailyDietAnalysisService.buildLocalFallback(
          targetSnapshot,
          subjectName: subjectName,
          nutrition: data,
        );
      });
      final date =
          targetSnapshot.dateKey ??
          DateTime.now().toIso8601String().substring(0, 10);
      final key = DailyDietAnalysisCache.fingerprint(
        targetSnapshot,
        subjectKey: subjectName == null ? 'self' : 'partner:$subjectName',
        dateKey: date,
        nutrition: data,
      );
      final cached = force ? null : await DailyDietAnalysisCache.read(key);
      if (!valid()) return;
      if (cached != null) {
        setState(() {
          _result = cached;
          _cached = true;
          _loading = false;
        });
        return;
      }
      final result = await DailyDietAnalysisService.analyzeWithAi(
        targetSnapshot,
        nutrition: nutrition,
        subjectName: subjectName,
        client: widget.analysisClient,
      );
      if (!valid()) return;
      setState(() {
        _result = result;
        _loading = false;
      });
      try {
        await DailyDietAnalysisCache.write(key, result);
      } catch (_) {}
    } on DailyDietAiException catch (e) {
      if (!valid()) return;
      setState(() {
        _loading = false;
        _aiNotice = e.message;
        _missingConfig = e.missingConfig;
      });
    } catch (_) {
      if (!valid()) return;
      setState(() {
        _loading = false;
        _aiNotice = 'AI 服务暂时不可用，已先生成本地即时评估';
      });
    }
  }

  @override
  void dispose() {
    _runId++;
    _question.dispose();
    super.dispose();
  }

  Future<void> _ask(String question) async {
    final trimmed = question.trim();
    if (_asking || trimmed.isEmpty) return;
    final run = _runId;
    setState(() {
      _asking = true;
      _followError = null;
      _answer = null;
    });
    try {
      final answer = await DailyDietAnalysisService.askFollowUp(
        _activeSnapshot,
        question: trimmed,
        priorAnalysis: _result,
        nutrition: _context,
        subjectName: _viewingPartner ? _partnerLabel : null,
        client: widget.analysisClient,
      );
      if (mounted && run == _runId) setState(() => _answer = answer);
    } catch (e) {
      if (mounted && run == _runId) setState(() => _followError = e.toString());
    } finally {
      if (mounted && run == _runId) setState(() => _asking = false);
    }
  }

  Future<void> _logAdvice(String advice) async {
    HapticFeedback.lightImpact();
    var imperial = false;
    try {
      imperial =
          (await locator<GetConfigUsecase>().getConfig()).usesImperialFoodUnits;
    } catch (_) {}
    if (!mounted) return;
    final navigator = Navigator.of(context);
    final now = DateTime.now();
    final meal = now.hour < 11
        ? IntakeTypeEntity.breakfast
        : now.hour < 15
        ? IntakeTypeEntity.lunch
        : now.hour < 21
        ? IntakeTypeEntity.dinner
        : IntakeTypeEntity.snack;
    navigator.pop();
    unawaited(
      navigator.pushNamed(
        NavigationOptions.bulkAddRoute,
        arguments: BulkAddScreenArguments(
          meal,
          now,
          imperial,
          initialText: advice,
        ),
      ),
    );
  }

  Future<void> _copy() async {
    final result = _result;
    if (result == null) return;
    HapticFeedback.lightImpact();
    await Clipboard.setData(
      ClipboardData(
        text: [
          _viewingPartner ? '$_partnerLabel的今日饮食' : '今日饮食分析',
          '${result.score}分 · ${result.headline}',
          ...result.highlights,
          ...result.gaps,
          ...result.nextMealAdvice,
        ].join('\n'),
      ),
    );
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已复制点评')));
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
      builder: (_) => AiAssistDialog(storage: locator<AiCredentialStorage>()),
    );
    if (mounted) {
      _runAnalysis();
    }
  }

  Future<void> _openWebDavPage() async {
    HapticFeedback.lightImpact();
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const WebDavSyncPage()));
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
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final s = _activeSnapshot;

    int pct(num val, num goal) => goal <= 0 ? 0 : ((val / goal) * 100).round();
    final stats = [
      (
        '热量',
        '${pct(s.totalKcalSupplied, s.totalKcalDaily)}%',
        '${s.totalKcalSupplied.round()}千卡',
        s.totalKcalLeft < 0 ? scheme.error : scheme.primary,
      ),
      (
        '蛋白',
        '${pct(s.proteinIntake, s.proteinGoal)}%',
        '${s.proteinIntake.round()}g',
        scheme.secondary,
      ),
      (
        '碳水',
        '${pct(s.carbsIntake, s.carbsGoal)}%',
        '${s.carbsIntake.round()}g',
        scheme.primary,
      ),
      (
        '饮水',
        '${pct(s.waterMlToday, s.waterGoalMl)}%',
        '${s.waterMlToday}ml',
        scheme.tertiary,
      ),
    ];

    return ListView(
      controller: widget.scrollController,
      padding: EdgeInsets.fromLTRB(16, 0, 16, 28 + bottomInset),
      children: [
        // 顶部标题栏（保持原版清爽风格）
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
              child: AutoSizeText(
                _viewingPartner ? '$_partnerLabel的今日饮食' : '今日饮食分析',
                maxLines: 1,
                minFontSize: 15,
                overflow: TextOverflow.ellipsis,
                style: text.titleLarge,
              ),
            ),
            if (_result != null)
              Semantics(
                identifier: 'diet-copy',
                child: IconButton(
                  tooltip: '复制点评',
                  onPressed: _copy,
                  icon: Icon(
                    Icons.copy_rounded,
                    size: 20,
                    color: palette.textMuted,
                  ),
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
                  _runAnalysis(force: true);
                },
                icon: Icon(Icons.refresh_rounded, color: palette.textMuted),
              ),
            IconButton(
              onPressed: () => Navigator.of(context).pop(),
              icon: Icon(Icons.close_rounded, color: palette.textMuted),
            ),
          ],
        ),

        // 结伴切换胶囊（原版风格）
        if (_hasAnyPartner) ...[
          const SizedBox(height: 8),
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: [
              const ButtonSegment(value: false, label: Text('我的今日')),
              ButtonSegment(value: true, label: Text('$_partnerLabel的今日')),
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
                    Expanded(
                      child: AutoSizeText(
                        '暂未获取到$_partnerLabel的今日数据',
                        maxLines: 1,
                        minFontSize: 12,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleSmall,
                      ),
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
                  Expanded(
                    child: Text(
                      '来自 $_partnerLabel · ${_formatUpdatedTime(_partnerSnapshot!.updatedAtIso, _partnerSnapshot!.dateKey)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.labelSmall?.copyWith(
                        color: palette.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          // 今日 4 项数据概览条（完全保留原版 4 个 _MiniStatChip）
          if (!_viewingPartner || _partnerSnapshot != null) ...[
            Row(
              children: [
                for (var i = 0; i < stats.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: _MiniStatChip(
                      label: stats[i].$1,
                      value: stats[i].$2,
                      sub: stats[i].$3,
                      color: stats[i].$4,
                      palette: palette,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),
          ],

          if (_result == null && _loading)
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
                        ? '正在拉取并分析$_partnerLabel的今日饮食...'
                        : 'AI 营养师深度分析中…',
                    style: text.bodyMedium?.copyWith(color: palette.textStrong),
                  ),
                ],
              ),
            )
          else if (_result case final res?) ...[
            if (_aiNotice != null) ...[
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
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
                        style: text.bodySmall?.copyWith(
                          color: palette.textStrong,
                        ),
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

            // 综合评分 + 一句话结论卡（原版清爽风格，轻量融合分析中/已缓存标签）
            _ScoreHeroCard(
              result: res,
              loading: _loading,
              cached: _cached,
              palette: palette,
              scheme: scheme,
            ),
            const SizedBox(height: 12),

            // 结伴餐食明细卡
            if (_viewingPartner && _partnerSnapshot != null) ...[
              _PartnerMealsCard(
                snapshot: _partnerSnapshot!,
                partnerLabel: _partnerLabel,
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

            // 下一餐建议（原版 _InsightCard，每条末尾轻量内嵌「去一句话记」）
            if (res.nextMealAdvice.isNotEmpty) ...[
              _InsightCard(
                title: _viewingPartner ? '给$_partnerLabel的贴心建议' : '下一餐建议',
                icon: Icons.restaurant_menu_rounded,
                accent: scheme.primary,
                items: res.nextMealAdvice,
                palette: palette,
                onLogAdvice: _logAdvice,
              ),
              const SizedBox(height: 10),
            ],

            // 默认收起的单行清爽「微量元素与补剂」折叠条（位于下一餐建议之后）
            _buildNutritionFoldableCard(
              palette: palette,
              scheme: scheme,
              text: text,
              reduceMotion: reduceMotion,
            ),
            const SizedBox(height: 12),

            // 底部极简「追问」区
            _buildMinimalFollowUp(palette: palette, scheme: scheme, text: text),
          ],
        ],
      ],
    );
  }

  Widget _buildNutritionFoldableCard({
    required AppPalette palette,
    required ColorScheme scheme,
    required TextTheme text,
    required bool reduceMotion,
  }) {
    final info = DailyDietAnalysisService.formatNutrition(_context);
    final rawMicros = _context['micronutrients'];
    final rawSups = _context['activeSupplements'];
    final recordedMicros = <Map<dynamic, dynamic>>[];
    final unrecordedMicros = <Map<dynamic, dynamic>>[];
    var warnings = 0;

    if (rawMicros is List) {
      for (final row in rawMicros.whereType<Map>()) {
        final label = row['label'] ?? row['name'] ?? row['key'];
        if (label == null) continue;
        final covered = row['coveredMeals'];
        final total = row['totalMeals'];
        final known =
            covered is int &&
            total is int &&
            total > 0 &&
            covered >= 0 &&
            covered <= total;
        final value = row['value'];
        final ref = row['reference'];
        final ul = row['ul'];
        final valid =
            value is num &&
            value.isFinite &&
            value >= 0 &&
            !(known && covered == 0);
        if (valid) {
          recordedMicros.add(row);
          if (row['exceedsUl'] == true ||
              (ul is num && ul > 0 && value > ul) ||
              (row['isLimit'] == true &&
                  ref is num &&
                  ref > 0 &&
                  value >= ref)) {
            warnings++;
          }
        } else {
          unrecordedMicros.add(row);
        }
      }
    }
    final orderedMicros = [...recordedMicros, ...unrecordedMicros];
    final supRows = rawSups is List
        ? rawSups.whereType<Map>().where((row) {
            final label = row['name'] ?? row['label'] ?? row['key'];
            final value = row['value'];
            return label != null &&
                value is num &&
                value.isFinite &&
                value >= 0;
          }).toList()
        : const <Map<dynamic, dynamic>>[];

    final hint = warnings > 0
        ? '$warnings 项上限警示'
        : supRows.isNotEmpty
        ? '已记录补剂'
        : info.incomplete
        ? '数据不完整'
        : null;
    final hairline = palette.border.withValues(alpha: 0.45);

    Widget buildMicroRow(Map<dynamic, dynamic> row) {
      final label = '${row['label'] ?? row['name'] ?? row['key']}';
      final unit = '${row['unit'] ?? ''}'.trim();
      final covered = row['coveredMeals'];
      final total = row['totalMeals'];
      final known =
          covered is int &&
          total is int &&
          total > 0 &&
          covered >= 0 &&
          covered <= total;
      final value = row['value'];
      final ref = row['reference'];
      final ul = row['ul'];
      final valid =
          value is num &&
          value.isFinite &&
          value >= 0 &&
          !(known && covered == 0);
      final lower = row['isLowerBound'] == true || (known && covered < total);
      final isLimit = row['isLimit'] == true;
      final exceedsUl =
          valid &&
          (row['exceedsUl'] == true || (ul is num && ul > 0 && value > ul));
      final overLimit =
          exceedsUl ||
          (valid && isLimit && ref is num && ref > 0 && value >= ref);

      String rightValue = '未记录';
      if (valid) {
        final v = DailyDietAnalysisService.formatCleanNumber(value);
        final prefix = lower ? '≥' : '';
        final u = unit.isEmpty ? '' : ' $unit';
        if (ref is num && ref > 0) {
          final r = DailyDietAnalysisService.formatCleanNumber(ref);
          rightValue = isLimit ? '$prefix$v / 上限 $r$u' : '$prefix$v / $r$u';
        } else {
          rightValue = '$prefix$v$u';
        }
      }

      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(
                        color: valid
                            ? palette.textStrong
                            : palette.textMuted.withValues(alpha: 0.72),
                        fontWeight: valid ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  ),
                  if (valid && known) ...[
                    const SizedBox(width: 5),
                    Text(
                      '$covered/$total项',
                      maxLines: 1,
                      style: text.labelSmall?.copyWith(
                        color: palette.textMuted.withValues(alpha: 0.75),
                        fontSize: 10.5,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              rightValue,
              maxLines: 1,
              style: text.bodySmall?.copyWith(
                color: !valid
                    ? palette.textMuted.withValues(alpha: 0.65)
                    : overLimit
                    ? scheme.error
                    : palette.textStrong,
                fontWeight: overLimit ? FontWeight.w700 : FontWeight.w500,
                fontSize: 12.5,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (exceedsUl) ...[
              const SizedBox(width: 5),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: scheme.error.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  '超 UL',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: scheme.error,
                  ),
                ),
              ),
            ],
          ],
        ),
      );
    }

    Widget buildSupRow(Map<dynamic, dynamic> row) {
      final name = '${row['name'] ?? row['label'] ?? row['key']}';
      final unit = '${row['unit'] ?? ''}'.trim();
      final value = row['value'] as num;
      final ref = row['reference'];
      final isLimit = row['isLimit'] == true;
      final overLimit = isLimit && ref is num && ref > 0 && value >= ref;
      final v = DailyDietAnalysisService.formatCleanNumber(value);
      final u = unit.isEmpty ? '' : ' $unit';
      final rightValue = (ref is num && ref > 0)
          ? '$v / ${DailyDietAnalysisService.formatCleanNumber(ref)}$u'
          : '$v$u';

      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          children: [
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.bodySmall?.copyWith(
                  color: palette.textStrong,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              rightValue,
              maxLines: 1,
              style: text.bodySmall?.copyWith(
                color: overLimit ? scheme.error : palette.textStrong,
                fontWeight: overLimit ? FontWeight.w700 : FontWeight.w500,
                fontSize: 12.5,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      );
    }

    return AppCard(
      borderRadius: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            identifier: 'diet-nutrition-expand',
            container: true,
            child: InkWell(
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _nutritionExpanded = !_nutritionExpanded);
              },
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Icon(
                      Icons.grain_rounded,
                      size: 18,
                      color: scheme.secondary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: AutoSizeText(
                        '微量元素与补剂',
                        maxLines: 1,
                        minFontSize: 12,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleSmall?.copyWith(
                          color: palette.textStrong,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (hint != null) ...[
                      const SizedBox(width: 8),
                      Text(
                        hint,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.labelSmall?.copyWith(
                          color: warnings > 0
                              ? scheme.error
                              : palette.textMuted,
                        ),
                      ),
                    ],
                    const SizedBox(width: 4),
                    AnimatedRotation(
                      turns: _nutritionExpanded ? 0.5 : 0.0,
                      duration: reduceMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 180),
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 20,
                        color: palette.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          AnimatedSize(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: !_nutritionExpanded
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Divider(height: 1, thickness: 0.5, color: hairline),
                        if (info.incomplete)
                          Padding(
                            padding: const EdgeInsets.only(top: 8, bottom: 2),
                            child: Text(
                              '数据不完整，≥ 仅表示已记录的下界。',
                              style: text.labelSmall?.copyWith(
                                color: palette.textMuted,
                                fontSize: 11,
                              ),
                            ),
                          ),
                        if (orderedMicros.isEmpty && supRows.isEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Text(
                              '暂无可展示的微量元素数据',
                              style: text.bodySmall?.copyWith(
                                color: palette.textMuted,
                              ),
                            ),
                          )
                        else ...[
                          for (var i = 0; i < orderedMicros.length; i++) ...[
                            if (i > 0)
                              Divider(
                                height: 1,
                                thickness: 0.5,
                                color: hairline,
                              ),
                            buildMicroRow(orderedMicros[i]),
                          ],
                          if (supRows.isNotEmpty) ...[
                            if (orderedMicros.isNotEmpty)
                              Divider(
                                height: 1,
                                thickness: 0.5,
                                color: hairline,
                              ),
                            Padding(
                              padding: const EdgeInsets.only(
                                top: 10,
                                bottom: 2,
                              ),
                              child: Text(
                                '补剂与活性成分',
                                style: text.labelMedium?.copyWith(
                                  color: scheme.tertiary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            for (var i = 0; i < supRows.length; i++) ...[
                              if (i > 0)
                                Divider(
                                  height: 1,
                                  thickness: 0.5,
                                  color: hairline,
                                ),
                              buildSupRow(supRows[i]),
                            ],
                          ],
                        ],
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildMinimalFollowUp({
    required AppPalette palette,
    required ColorScheme scheme,
    required TextTheme text,
  }) {
    final pillColor = palette.surfaceMuted.withValues(alpha: 0.72);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (var i = 0; i < _quickQuestions.length; i++)
              Semantics(
                identifier: 'diet-follow-up-$i',
                child: Material(
                  color: pillColor,
                  borderRadius: BorderRadius.circular(99),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: _asking
                        ? null
                        : () {
                            HapticFeedback.selectionClick();
                            _ask(_quickQuestions[i]);
                          },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      child: Text(
                        _quickQuestions[i],
                        style: text.labelSmall?.copyWith(
                          color: _asking
                              ? palette.textMuted
                              : palette.textStrong,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
          decoration: BoxDecoration(
            color: pillColor,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  identifier: 'diet-question',
                  child: TextField(
                    controller: _question,
                    maxLength: 300,
                    textInputAction: TextInputAction.send,
                    style: text.bodyMedium?.copyWith(color: palette.textStrong),
                    decoration: InputDecoration(
                      hintText: '想问营养师什么？',
                      hintStyle: text.bodySmall?.copyWith(
                        color: palette.textMuted,
                      ),
                      counterText: '',
                      isDense: true,
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                    onSubmitted: _asking ? null : _ask,
                  ),
                ),
              ),
              Semantics(
                identifier: 'diet-send-question',
                child: IconButton(
                  tooltip: '发送追问',
                  onPressed: _asking ? null : () => _ask(_question.text),
                  icon: Icon(
                    Icons.send_rounded,
                    size: 18,
                    color: _asking ? palette.textMuted : scheme.primary,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_asking)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: scheme.primary,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '正在思考你的问题…',
                  style: text.labelSmall?.copyWith(color: palette.textMuted),
                ),
              ],
            ),
          ),
        if (_followError != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _followError!,
              style: text.bodySmall?.copyWith(color: scheme.error),
            ),
          ),
        if (_answer != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: _InsightCard(
              title: '营养师答复',
              icon: Icons.chat_bubble_outline_rounded,
              accent: scheme.primary,
              items: [_answer!],
              palette: palette,
            ),
          ),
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
    final nonEmpty = groups.entries.where((e) => e.value.isNotEmpty).toList();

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
              Expanded(
                child: AutoSizeText(
                  '$partnerLabel今天吃了什么',
                  maxLines: 1,
                  minFontSize: 12,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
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
  final bool loading;
  final bool cached;
  final AppPalette palette;
  final ColorScheme scheme;

  const _ScoreHeroCard({
    required this.result,
    required this.loading,
    required this.cached,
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
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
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
                    if (loading)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.8,
                              color: scheme.primary,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            'AI 营养师深度分析中…',
                            style: text.labelSmall?.copyWith(
                              color: scheme.primary,
                            ),
                          ),
                        ],
                      )
                    else if (cached)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: palette.surfaceMuted,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          '已缓存',
                          style: text.labelSmall?.copyWith(
                            color: palette.textMuted,
                          ),
                        ),
                      ),
                  ],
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
  final ValueChanged<String>? onLogAdvice;

  const _InsightCard({
    required this.title,
    required this.icon,
    required this.accent,
    required this.items,
    required this.palette,
    this.onLogAdvice,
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
              Expanded(
                child: AutoSizeText(
                  title,
                  maxLines: 1,
                  minFontSize: 12,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleSmall?.copyWith(
                    color: palette.textStrong,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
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
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        items[i],
                        style: text.bodyMedium?.copyWith(
                          color: palette.textStrong,
                          height: 1.42,
                        ),
                      ),
                      if (onLogAdvice != null) ...[
                        const SizedBox(height: 4),
                        Semantics(
                          identifier: i == 0
                              ? 'diet-log-advice'
                              : 'diet-log-advice-$i',
                          child: InkWell(
                            borderRadius: BorderRadius.circular(99),
                            onTap: () => onLogAdvice!(items[i]),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 2,
                                vertical: 2,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.edit_note_rounded,
                                    size: 14,
                                    color: accent,
                                  ),
                                  const SizedBox(width: 2),
                                  Text(
                                    '去一句话记',
                                    style: text.labelSmall?.copyWith(
                                      color: accent,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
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
