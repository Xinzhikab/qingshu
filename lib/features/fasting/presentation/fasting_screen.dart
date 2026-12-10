import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/section_group.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/notification_service.dart';
import 'package:opennutritracker/features/fasting/presentation/bloc/fasting_bloc.dart';
import 'package:opennutritracker/features/fasting/presentation/widgets/fasting_warning_dialog.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// Preset fasting windows offered in the UI. Kept here rather than in the
/// bloc because they are purely a presentation concern — the data layer only
/// cares about target minutes, not which preset the minutes came from.
const List<int> _presetHours = [13, 16, 18, 20, 36];

class FastingScreen extends StatefulWidget {
  const FastingScreen({super.key});

  @override
  State<FastingScreen> createState() => _FastingScreenState();
}

class _FastingScreenState extends State<FastingScreen> {
  late FastingBloc _bloc;
  int _selectedHours = 16;
  int? _customHours;
  bool _warningHandled = false;

  @override
  void initState() {
    super.initState();
    _bloc = locator<FastingBloc>();
    _bloc.add(const FastingLoadRequested());
  }

  @override
  void dispose() {
    _bloc.close();
    super.dispose();
  }

  Future<void> _handleWarning(BuildContext context) async {
    if (_warningHandled) return;
    _warningHandled = true;
    final navigator = Navigator.of(context);
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const FastingWarningDialog(),
    );
    if (!mounted) return;
    if (accepted == true) {
      _bloc.add(const FastingWarningAcknowledged());
    } else {
      navigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.fastingTitle)),
      body: BlocConsumer<FastingBloc, FastingState>(
        bloc: _bloc,
        listenWhen: (prev, curr) {
          // Schedule on enter-Active; cancel on enter-Idle (user ended the
          // fast). FastingCompleted intentionally not listened for here —
          // the OS-scheduled alarm is firing at exactly that moment.
          if (curr is FastingWarningRequired) return true;
          if (curr is FastingActive && prev is! FastingActive) return true;
          if (curr is FastingIdle && prev is! FastingIdle) return true;
          return false;
        },
        listener: (context, state) {
          if (state is FastingWarningRequired) {
            _handleWarning(context);
          }
          if (state is FastingActive) {
            _scheduleCompleteNotification(context, state);
          }
          if (state is FastingIdle) {
            _cancelCompleteNotification();
          }
        },
        builder: (context, state) {
          if (state is FastingInitial || state is FastingWarningRequired) {
            return const Center(child: CircularProgressIndicator());
          }
          if (state is FastingIdle) {
            return _buildIdle(context, l10n);
          }
          if (state is FastingActive) {
            return _buildActive(context, l10n, state);
          }
          if (state is FastingCompleted) {
            return _buildCompleted(context, l10n);
          }
          return const SizedBox.shrink();
        },
      ),
    );
  }

  Widget _buildIdle(BuildContext context, S l10n) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final targetHours = _customHours ?? _selectedHours;

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        Dimens.spacing16,
        Dimens.spacing12,
        Dimens.spacing16,
        40,
      ),
      children: [
        // 顶部状态与主操作大卡（与 Health Connect / WebDAV / 体重历史同构）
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
                      color: scheme.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(
                      Icons.bedtime_outlined,
                      color: scheme.primary,
                      size: 19,
                    ),
                  ),
                  const SizedBox(width: Dimens.spacing12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.fastingTitle,
                          style: textTheme.titleMedium?.copyWith(
                            color: palette.textStrong,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          l10n.fastingSubtitle,
                          style: textTheme.bodySmall?.copyWith(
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
                      color: scheme.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      '${targetHours}h',
                      style: textTheme.labelMedium?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Dimens.spacing16),
              SizedBox(
                width: double.infinity,
                child: Semantics(
                  identifier: 'fasting-start',
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(46),
                    ),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text(l10n.fastingStart),
                    onPressed: () {
                      HapticFeedback.lightImpact();
                      _bloc.add(FastingStartRequested(targetHours * 60));
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: Dimens.spacing20),
        SectionHeader(label: '选择断食时长', palette: palette),
        const SizedBox(height: Dimens.spacing8),
        AppCard(
          borderRadius: Dimens.radiusL,
          padding: const EdgeInsets.all(Dimens.spacing16),
          child: Wrap(
            spacing: Dimens.spacing8,
            runSpacing: Dimens.spacing8,
            children: [
              for (final h in _presetHours)
                Semantics(
                  identifier: 'fasting-preset-${h}h',
                  child: ChoiceChip(
                    label: Text('${h}h'),
                    selected: _selectedHours == h && _customHours == null,
                    onSelected: (_) {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _selectedHours = h;
                        _customHours = null;
                      });
                    },
                  ),
                ),
              Semantics(
                identifier: 'fasting-preset-custom',
                child: ChoiceChip(
                  label: Text(
                    _customHours == null
                        ? l10n.fastingPresetCustom
                        : '${_customHours}h',
                  ),
                  selected: _customHours != null,
                  onSelected: (_) => _pickCustomHours(context),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _pickCustomHours(BuildContext context) async {
    final controller = TextEditingController(
      text: (_customHours ?? _selectedHours).toString(),
    );
    final result = await showDialog<int>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: Text(S.of(ctx).fastingPresetCustom),
          content: TextField(
            controller: controller,
            keyboardType: TextInputType.number,
            autofocus: true,
            decoration: InputDecoration(suffixText: S.of(ctx).hoursLabel),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(S.of(ctx).dialogCancelLabel),
            ),
            Semantics(
              identifier: 'fasting-custom-confirm',
              child: FilledButton(
                onPressed: () {
                  final v = int.tryParse(controller.text.trim());
                  if (v != null && v > 0 && v <= 96) {
                    Navigator.of(ctx).pop(v);
                  }
                },
                style: FilledButton.styleFrom(minimumSize: const Size(84, 42)),
                child: Text(S.of(ctx).dialogOKLabel),
              ),
            ),
          ],
        );
      },
    );
    if (result != null) {
      setState(() {
        _customHours = result;
      });
    }
  }

  Widget _buildActive(BuildContext context, S l10n, FastingActive state) {
    final textTheme = Theme.of(context).textTheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final elapsed = _formatDuration(state.elapsed);
    final remaining = _formatDuration(state.remaining);
    final progress = state.target.inSeconds == 0
        ? 0.0
        : (state.elapsed.inSeconds / state.target.inSeconds).clamp(0.0, 1.0);

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        Dimens.spacing16,
        Dimens.spacing12,
        Dimens.spacing16,
        40,
      ),
      children: [
        AppCard(
          borderRadius: Dimens.radiusL,
          padding: const EdgeInsets.all(Dimens.spacing20),
          child: Column(
            children: [
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(
                      Icons.bedtime_outlined,
                      color: scheme.primary,
                      size: 19,
                    ),
                  ),
                  const SizedBox(width: Dimens.spacing12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.fastingTitle,
                          style: textTheme.titleMedium?.copyWith(
                            color: palette.textStrong,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          l10n.fastingTargetValue(_formatDuration(state.target)),
                          style: textTheme.bodySmall?.copyWith(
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
                      color: scheme.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      '${(progress * 100).round()}%',
                      style: textTheme.labelMedium?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Dimens.spacing24),
              SizedBox(
                width: 210,
                height: 210,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    SizedBox.expand(
                      child: CircularProgressIndicator(
                        value: progress,
                        strokeWidth: 12,
                        strokeCap: StrokeCap.round,
                        color: scheme.primary,
                        backgroundColor: scheme.surfaceContainer,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: Dimens.spacing24,
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              elapsed,
                              style: textTheme.headlineMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: palette.textStrong,
                              ),
                            ),
                            const SizedBox(height: Dimens.spacing4),
                            Text(
                              l10n.fastingElapsedLabel,
                              style: textTheme.bodySmall?.copyWith(
                                color: palette.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: Dimens.spacing20),
              Text(
                l10n.fastingRemainingValue(remaining),
                style: textTheme.titleSmall?.copyWith(
                  color: palette.textStrong,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: Dimens.spacing16),
              SizedBox(
                width: double.infinity,
                child: Semantics(
                  identifier: 'fasting-cancel',
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(46),
                    ),
                    icon: const Icon(Icons.stop_circle_outlined),
                    label: Text(l10n.fastingCancel),
                    onPressed: () => _confirmCancel(context, l10n),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCompleted(BuildContext context, S l10n) {
    final textTheme = Theme.of(context).textTheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final accent = Theme.of(context).colorScheme.primary;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Dimens.spacing16),
        child: AppCard(
          borderRadius: Dimens.radiusL,
          padding: const EdgeInsets.all(Dimens.spacing24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(Dimens.spacing20),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.check_rounded, size: 52, color: accent),
              ),
              const SizedBox(height: Dimens.spacing16),
              Text(
                l10n.fastingComplete,
                style: textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: palette.textStrong,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: Dimens.spacing20),
              SizedBox(
                width: double.infinity,
                child: Semantics(
                  identifier: 'fasting-complete-close',
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(46),
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(l10n.dialogCloseLabel),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmCancel(BuildContext context, S l10n) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.fastingCancelConfirmTitle),
        content: Text(l10n.fastingCancelConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.dialogCancelLabel),
          ),
          Semantics(
            identifier: 'fasting-cancel-confirm',
            child: FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.error,
                foregroundColor: Theme.of(ctx).colorScheme.onError,
                minimumSize: const Size(84, 42),
              ),
              child: Text(l10n.fastingCancel),
            ),
          ),
        ],
      ),
    );
    if (confirm == true) {
      _bloc.add(const FastingCancelRequested());
    }
  }

  String _formatDuration(Duration d) {
    final h = d.inHours.toString().padLeft(2, '0');
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  Future<void> _scheduleCompleteNotification(
    BuildContext context,
    FastingActive state,
  ) async {
    final notificationService = locator<NotificationService>();
    final permitted = await notificationService.requestPermission();
    if (!permitted) return;
    final when = state.session.startedAt.add(state.session.targetDuration);
    if (!when.isAfter(DateTime.now())) return;
    if (!context.mounted) return;
    final l10n = S.of(context);
    await notificationService.scheduleFastingComplete(
      when: when,
      title: l10n.fastingNotificationCompleteTitle,
      body: l10n.fastingNotificationCompleteBody,
      channelName: l10n.fastingNotificationChannelName,
      channelDescription: l10n.fastingNotificationChannelDescription,
    );
  }

  Future<void> _cancelCompleteNotification() async {
    await locator<NotificationService>().cancelFastingComplete();
  }
}
