import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/section_group.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/features/cloud_sync/data/cloud_sync_config.dart';
import 'package:opennutritracker/features/cloud_sync/data/cloud_sync_service.dart';
import 'package:opennutritracker/features/home/presentation/widgets/daily_diet_analysis_sheet.dart';
import 'package:opennutritracker/features/webdav/data/webdav_sync_service.dart';

/// 轻数云端同步与全量快照管理页（Cloudflare Workers + D1）：
/// - 空间登录/注册（默认接入已部署的 Cloudflare Workers 专线域名）
/// - 自动/手动双向增量同步（13 类全量数据 + LWW 多设备合并）
/// - 手动/每日自动全量压缩快照备份与历史版本一键恢复
/// - 结伴今日饮食快照共享与一键 AI 分析
class CloudSyncPage extends StatefulWidget {
  const CloudSyncPage({super.key});

  @override
  State<CloudSyncPage> createState() => _CloudSyncPageState();
}

class _CloudSyncPageState extends State<CloudSyncPage> {
  final _serverCtrl = TextEditingController();
  final _accountCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _partnerAccountCtrl = TextEditingController();
  final _partnerCodeCtrl = TextEditingController();
  final _partnerNameCtrl = TextEditingController(text: '对象');

  CloudSyncConfig _config = const CloudSyncConfig();
  CloudSyncStatusInfo? _remoteStatus;
  List<CloudSnapshotMeta> _snapshots = const [];

  bool _loading = true;
  bool _busy = false;
  bool _obscurePass = true;
  String? _statusMsg;
  bool _statusIsError = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _serverCtrl.dispose();
    _accountCtrl.dispose();
    _passCtrl.dispose();
    _partnerAccountCtrl.dispose();
    _partnerCodeCtrl.dispose();
    _partnerNameCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final cfg = await CloudSyncConfigStorage.read();
    if (!mounted) return;
    _config = cfg;
    _serverCtrl.text = cfg.effectiveServerUrl;
    _accountCtrl.text = cfg.accountId;
    _passCtrl.text = cfg.passphrase;
    _partnerAccountCtrl.text = cfg.partnerAccountId;
    _partnerCodeCtrl.text = cfg.partnerCode;
    _partnerNameCtrl.text =
        cfg.partnerDisplayName.isNotEmpty ? cfg.partnerDisplayName : '对象';
    setState(() => _loading = false);

    if (cfg.isConfigured) {
      await _refreshCloudOverview(silent: true);
    }
  }

  Future<void> _refreshCloudOverview({bool silent = false}) async {
    try {
      final status = await CloudSyncService.fetchStatus();
      final snaps = await CloudSyncService.listSnapshots();
      final latestCfg = await CloudSyncConfigStorage.read();
      if (!mounted) return;
      setState(() {
        _config = latestCfg;
        _remoteStatus = status;
        _snapshots = snaps;
      });
    } catch (e) {
      if (!silent && mounted) {
        setState(() {
          _statusMsg = e.toString();
          _statusIsError = true;
        });
      }
    }
  }

  Future<void> _runBusy(Future<void> Function() task) async {
    if (_busy) return;
    HapticFeedback.lightImpact();
    setState(() {
      _busy = true;
      _statusMsg = null;
      _statusIsError = false;
    });
    try {
      await task();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMsg = e.toString();
        _statusIsError = true;
      });
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _connectAndSync() async {
    final account = _accountCtrl.text.trim();
    final pass = _passCtrl.text;
    final server = _serverCtrl.text.trim();

    if (server.isEmpty ||
        (!server.startsWith('https://') && !server.startsWith('http://'))) {
      setState(() {
        _statusMsg = '请先填写自建云端服务器地址（以 https:// 开头）';
        _statusIsError = true;
      });
      return;
    }
    if (account.length < 2) {
      setState(() {
        _statusMsg = '请填写 2-48 位云端空间名（支持字母、数字、中文）';
        _statusIsError = true;
      });
      return;
    }
    if (pass.length < 6) {
      setState(() {
        _statusMsg = '请填写至少 6 位同步口令（用于保护你的云端数据）';
        _statusIsError = true;
      });
      return;
    }

    await _runBusy(() async {
      final res = await CloudSyncService.connectOrLogin(
        serverUrl: server,
        accountId: account,
        passphrase: pass,
      );
      _config = res.config;
      final syncRes = await CloudSyncService.syncNow();
      await _refreshCloudOverview(silent: true);
      if (!mounted) return;
      setState(() {
        _statusMsg = res.isNew
            ? '已开通专属云端空间「${res.config.accountId}」并完成首次全量同步（上传 ${syncRes.pushedCount} 条）'
            : '登录成功并完成双向同步：合并 ${syncRes.pulledCount} 条 · 上传 ${syncRes.pushedCount} 条（版本 r${syncRes.revision}）';
        _statusIsError = false;
      });
    });
  }

  Future<void> _syncNow({bool forceFullPush = false}) async {
    await _runBusy(() async {
      final res = await CloudSyncService.syncNow(forceFullPush: forceFullPush);
      await _refreshCloudOverview(silent: true);
      if (!mounted) return;
      final snapTip = res.createdAutoSnapshot ? ' · 已留存今日自动快照' : '';
      setState(() {
        _statusMsg =
            '双向同步完成：拉取合并 ${res.pulledCount} 条 · 上传 ${res.pushedCount} 条（r${res.revision}$snapTip）';
        _statusIsError = false;
      });
    });
  }

  Future<void> _createManualSnapshot() async {
    await _runBusy(() async {
      final now = DateTime.now();
      final ts =
          '${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} '
          '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
      final meta = await CloudSyncService.createSnapshot(
        label: '手动全量快照 ($ts)',
      );
      await _refreshCloudOverview(silent: true);
      if (!mounted) return;
      final kb = (meta.sizeBytes / 1024).toStringAsFixed(1);
      setState(() {
        _statusMsg = '已创建云端全量快照（$kb KB），支持换机一键还原';
        _statusIsError = false;
      });
    });
  }

  Future<void> _restoreSnapshot(CloudSnapshotMeta snap) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('恢复云端全量快照'),
        content: Text(
          '将下载「${snap.label}」并恢复全量饮食、运动、体重、饮水、断食、自建食物库、日用库存与配置。同标识记录将被覆盖，其他本地记录保留。恢复结果将在下次同步时参与合并。确定继续吗？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(minimumSize: const Size(88, 42)),
            child: const Text('立即恢复'),
          ),
        ],
      ),
    );
    if (ok != true) return;

    await _runBusy(() async {
      final count = await CloudSyncService.restoreSnapshot(snap.id);
      if (!mounted) return;
      setState(() {
        _statusMsg = '快照恢复完成，已还原 $count 条记录并刷新首页数据';
        _statusIsError = false;
      });
    });
  }

  Future<void> _deleteSnapshot(CloudSnapshotMeta snap) async {
    await _runBusy(() async {
      await CloudSyncService.deleteSnapshot(snap.id);
      await _refreshCloudOverview(silent: true);
      if (!mounted) return;
      setState(() {
        _statusMsg = '已删除云端快照「${snap.label}」';
        _statusIsError = false;
      });
    });
  }

  Future<void> _savePartnerConfig() async {
    final updated = _config.copyWith(
      partnerAccountId: _partnerAccountCtrl.text.trim().toLowerCase(),
      partnerCode: _partnerCodeCtrl.text.trim().toUpperCase(),
      partnerDisplayName: _partnerNameCtrl.text.trim().isNotEmpty
          ? _partnerNameCtrl.text.trim()
          : '对象',
    );
    await CloudSyncConfigStorage.save(updated);
    if (!mounted) return;
    setState(() {
      _config = updated;
      _statusMsg = '结伴配置已保存';
      _statusIsError = false;
    });
  }

  Future<void> _uploadTodayOnly() async {
    await _runBusy(() async {
      final snap = WebDavSyncService.buildMyCurrentTodaySnapshot();
      if (snap == null) {
        throw const CloudSyncException('首页数据尚未就绪，请返回首页后再试');
      }
      await CloudSyncService.uploadTodaySnapshot(snap);
      await _refreshCloudOverview(silent: true);
      if (!mounted) return;
      setState(() {
        _statusMsg = '已将本人今日饮食快照推送到云端，结伴对象可直接拉取分析';
        _statusIsError = false;
      });
    });
  }

  Future<void> _analyzePartnerToday() async {
    await _savePartnerConfig();
    if (!_config.hasPartner) {
      setState(() {
        _statusMsg = '请先填写结伴对象的云端空间名与 6 位共享码';
        _statusIsError = true;
      });
      return;
    }
    final mySnap = WebDavSyncService.buildMyCurrentTodaySnapshot();
    if (mySnap == null) {
      setState(() {
        _statusMsg = '首页数据尚未就绪，请先回到首页后再试';
        _statusIsError = true;
      });
      return;
    }
    if (!mounted) return;
    await showDailyDietAnalysisSheet(
      context,
      snapshot: mySnap,
      startWithPartner: true,
    );
  }

  Future<void> _rotateShareCode() async {
    await _runBusy(() async {
      final code = await CloudSyncService.rotateShareCode();
      final updated = await CloudSyncConfigStorage.read();
      if (!mounted) return;
      setState(() {
        _config = updated;
        _statusMsg = '已重置结伴共享码为 $code，旧共享码已失效';
        _statusIsError = false;
      });
    });
  }

  Future<void> _logout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('退出当前云端空间'),
        content: const Text('仅清除本机的云端登录凭据，不会删除本机或云端的任何数据。确定退出吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(minimumSize: const Size(88, 42)),
            child: const Text('退出登录'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await CloudSyncConfigStorage.clearAuth();
    final fresh = await CloudSyncConfigStorage.read();
    if (!mounted) return;
    setState(() {
      _config = fresh;
      _remoteStatus = null;
      _snapshots = const [];
      _accountCtrl.clear();
      _passCtrl.clear();
      _statusMsg = '已退出云端空间';
      _statusIsError = false;
    });
  }

  String _formatTimeMs(int ms) {
    final dt = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  String _formatIso(String? iso) {
    if (iso == null || iso.isEmpty) return '尚未同步';
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return '尚未同步';
    return '${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final dividerColor = Theme.of(context).dividerColor;
    final mutedFill =
        Theme.of(context).inputDecorationTheme.fillColor ?? palette.surfaceMuted;

    return Scaffold(
      appBar: AppBar(
        title: const Text('轻数云同步与备份'),
        actions: [
          if (_config.isAuthenticated)
            IconButton(
              tooltip: '退出空间',
              onPressed: _busy ? null : _logout,
              icon: const Icon(Icons.logout_rounded),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(
                Dimens.spacing16,
                Dimens.spacing12,
                Dimens.spacing16,
                40,
              ),
              children: [
                // 1. 顶部云端同步总览卡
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
                              _config.isAuthenticated
                                  ? Icons.cloud_done_rounded
                                  : Icons.cloud_sync_rounded,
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
                                  _config.isAuthenticated
                                      ? '云端空间：${_config.accountId}'
                                      : 'Cloudflare 专属云端同步',
                                  style: text.titleMedium?.copyWith(
                                    color: palette.textStrong,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _config.isAuthenticated
                                      ? '上次同步 ${_formatIso(_config.lastSyncIso)} · 版本 r${_config.lastRevision}'
                                      : '支持 13 类全量数据多设备双向合并、历史快照与结伴共享',
                                  style: text.bodySmall?.copyWith(
                                    color: palette.textMuted,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (_remoteStatus != null) ...[
                        const SizedBox(height: Dimens.spacing12),
                        Row(
                          children: [
                            _statChip(
                              context,
                              palette,
                              mutedFill,
                              dividerColor,
                              '云端记录',
                              '${_remoteStatus!.recordCount} 条',
                            ),
                            const SizedBox(width: Dimens.spacing8),
                            _statChip(
                              context,
                              palette,
                              mutedFill,
                              dividerColor,
                              '全量快照',
                              '${_remoteStatus!.snapshotCount} 份',
                            ),
                            const SizedBox(width: Dimens.spacing8),
                            _statChip(
                              context,
                              palette,
                              mutedFill,
                              dividerColor,
                              '云端版本',
                              'r${_remoteStatus!.lastRevision}',
                            ),
                          ],
                        ),
                      ],
                      if (_config.isAuthenticated) ...[
                        const SizedBox(height: Dimens.spacing16),
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: _busy ? null : () => _syncNow(),
                                icon: _busy
                                    ? SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: scheme.onPrimary,
                                        ),
                                      )
                                    : const Icon(Icons.sync_rounded, size: 18),
                                label: const Text('立即双向同步'),
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size.fromHeight(46),
                                ),
                              ),
                            ),
                            const SizedBox(width: Dimens.spacing8),
                            OutlinedButton.icon(
                              onPressed: _busy
                                  ? null
                                  : () => _syncNow(forceFullPush: true),
                              icon: const Icon(
                                Icons.cloud_upload_outlined,
                                size: 18,
                              ),
                              label: const Text('全量校验'),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),

                if (_statusMsg != null) ...[
                  const SizedBox(height: Dimens.spacing12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: Dimens.spacing12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: (_statusIsError ? scheme.error : scheme.primary)
                          .withValues(alpha: 0.12),
                      borderRadius: Dimens.borderRadiusS,
                      border: Border.all(
                        color: (_statusIsError ? scheme.error : scheme.primary)
                            .withValues(alpha: 0.28),
                        width: Dimens.hairline,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          _statusIsError
                              ? Icons.error_outline_rounded
                              : Icons.check_circle_outline_rounded,
                          size: 18,
                          color: _statusIsError ? scheme.error : scheme.primary,
                        ),
                        const SizedBox(width: Dimens.spacing8),
                        Expanded(
                          child: Text(
                            _statusMsg!,
                            style: text.bodySmall?.copyWith(
                              color: _statusIsError
                                  ? scheme.error
                                  : palette.textStrong,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                const SizedBox(height: Dimens.spacing20),
                SectionHeader(label: '账号空间设置', palette: palette),
                const SizedBox(height: Dimens.spacing8),

                // 2. 云端账号空间登录与配置
                AppCard(
                  borderRadius: Dimens.radiusL,
                  padding: const EdgeInsets.all(Dimens.spacing16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: _serverCtrl,
                        keyboardType: TextInputType.url,
                        decoration: const InputDecoration(
                          labelText: '自建云端服务器地址',
                          hintText: 'https://your-sync-worker.example.com',
                          prefixIcon: Icon(Icons.dns_outlined, size: 19),
                        ),
                      ),
                      const SizedBox(height: Dimens.spacing12),
                      TextField(
                        controller: _accountCtrl,
                        decoration: const InputDecoration(
                          labelText: '云端空间名（多设备填同一个）',
                          hintText: '例如：mrlin 或 my_qingshu',
                          prefixIcon: Icon(Icons.person_outline_rounded, size: 19),
                        ),
                      ),
                      const SizedBox(height: Dimens.spacing12),
                      TextField(
                        controller: _passCtrl,
                        obscureText: _obscurePass,
                        decoration: InputDecoration(
                          labelText: '同步口令（至少 6 位，首次自动开通）',
                          prefixIcon: const Icon(Icons.lock_outline_rounded, size: 19),
                          suffixIcon: IconButton(
                            onPressed: () =>
                                setState(() => _obscurePass = !_obscurePass),
                            icon: Icon(
                              _obscurePass
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              size: 19,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: Dimens.spacing16),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: _busy ? null : _connectAndSync,
                          icon: const Icon(Icons.login_rounded, size: 18),
                          label: Text(
                            _config.isAuthenticated ? '重新验证并同步' : '开通 / 登录并同步',
                          ),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(46),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: Dimens.spacing20),
                SectionHeader(label: '同步策略', palette: palette),
                const SizedBox(height: Dimens.spacing8),

                // 3. 自动同步策略开关
                SectionGroup(
                  palette: palette,
                  borderRadius: Dimens.radiusL,
                  tiles: [
                    SwitchListTile.adaptive(
                      title: Text(
                        '自动增量双向同步',
                        style: text.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        '启动与前后台切换时静默拉取合并多设备记录，并推送本地变动',
                        style: text.bodySmall?.copyWith(
                          color: palette.textMuted,
                          fontSize: 12,
                        ),
                      ),
                      value: _config.autoSyncEnabled,
                      onChanged: (v) async {
                        final next = _config.copyWith(autoSyncEnabled: v);
                        await CloudSyncConfigStorage.save(next);
                        if (!mounted) return;
                        setState(() => _config = next);
                      },
                    ),
                    SwitchListTile.adaptive(
                      title: Text(
                        '每日自动留存全量快照',
                        style: text.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        '每天首次同步时自动生成压缩全量快照，云端滚动保留最近 10 份',
                        style: text.bodySmall?.copyWith(
                          color: palette.textMuted,
                          fontSize: 12,
                        ),
                      ),
                      value: _config.autoSnapshotEnabled,
                      onChanged: (v) async {
                        final next = _config.copyWith(autoSnapshotEnabled: v);
                        await CloudSyncConfigStorage.save(next);
                        if (!mounted) return;
                        setState(() => _config = next);
                      },
                    ),
                  ],
                ),

                const SizedBox(height: Dimens.spacing20),
                SectionHeader(label: '全量快照备份与恢复', palette: palette),
                const SizedBox(height: Dimens.spacing8),

                // 4. 全量压缩快照备份与历史恢复
                AppCard(
                  borderRadius: Dimens.radiusL,
                  padding: const EdgeInsets.all(Dimens.spacing16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '包含全部饮食、运动、体重、饮水、断食、食谱、食物库、日用库存及目标配置。',
                              style: text.bodySmall?.copyWith(
                                color: palette.textMuted,
                              ),
                            ),
                          ),
                          const SizedBox(width: Dimens.spacing12),
                          OutlinedButton.icon(
                            onPressed: (_busy || !_config.isAuthenticated)
                                ? null
                                : _createManualSnapshot,
                            icon: const Icon(Icons.backup_outlined, size: 17),
                            label: const Text('创建快照'),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 40),
                              padding: const EdgeInsets.symmetric(
                                horizontal: Dimens.spacing12,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: Dimens.spacing12),
                      if (!_config.isAuthenticated)
                        Text(
                          '登录后即可查看和恢复云端历史快照',
                          style: text.bodySmall?.copyWith(
                            color: palette.textMuted,
                          ),
                        )
                      else if (_snapshots.isEmpty)
                        Text(
                          '暂无云端快照，点击「创建快照」立即留存一份',
                          style: text.bodySmall?.copyWith(
                            color: palette.textMuted,
                          ),
                        )
                      else
                        for (final snap in _snapshots) ...[
                          Container(
                            margin: const EdgeInsets.only(bottom: Dimens.spacing8),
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
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        snap.label.isNotEmpty
                                            ? snap.label
                                            : '云端快照',
                                        style: text.bodyMedium?.copyWith(
                                          color: palette.textStrong,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '${_formatTimeMs(snap.createdAt)} · ${(snap.sizeBytes / 1024).toStringAsFixed(1)} KB',
                                        style: text.bodySmall?.copyWith(
                                          color: palette.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                TextButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _restoreSnapshot(snap),
                                  child: const Text('恢复'),
                                ),
                                IconButton(
                                  tooltip: '删除快照',
                                  onPressed: _busy
                                      ? null
                                      : () => _deleteSnapshot(snap),
                                  icon: Icon(
                                    Icons.delete_outline_rounded,
                                    size: 18,
                                    color: palette.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                    ],
                  ),
                ),

                const SizedBox(height: Dimens.spacing20),
                SectionHeader(label: '结伴今日饮食共享', palette: palette),
                const SizedBox(height: Dimens.spacing8),

                // 5. 结伴今日饮食共享（打通首页 AI 分析）
                AppCard(
                  borderRadius: Dimens.radiusL,
                  padding: const EdgeInsets.all(Dimens.spacing16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '无需告知同步口令，只需交换「云端空间名 + 6 位共享码」，即可在首页「分析今日饮食」里一键切换查看并 AI 分析对方的今日饮食。',
                        style: text.bodySmall?.copyWith(
                          color: palette.textMuted,
                        ),
                      ),
                      if (_config.partnerShareCode.isNotEmpty) ...[
                        const SizedBox(height: Dimens.spacing12),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: Dimens.spacing12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.primary.withValues(alpha: 0.10),
                            borderRadius: Dimens.borderRadiusS,
                            border: Border.all(
                              color: scheme.primary.withValues(alpha: 0.28),
                              width: Dimens.hairline,
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '我的共享码：${_config.partnerShareCode}',
                                  style: text.titleSmall?.copyWith(
                                    color: scheme.primary,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.2,
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: '复制空间名和共享码',
                                onPressed: () {
                                  Clipboard.setData(
                                    ClipboardData(
                                      text:
                                          '空间名：${_config.accountId}  共享码：${_config.partnerShareCode}',
                                    ),
                                  );
                                  setState(() {
                                    _statusMsg = '已复制我的空间名与结伴共享码';
                                    _statusIsError = false;
                                  });
                                },
                                icon: Icon(
                                  Icons.copy_rounded,
                                  size: 18,
                                  color: scheme.primary,
                                ),
                              ),
                              IconButton(
                                tooltip: '重置共享码',
                                onPressed: _busy ? null : _rotateShareCode,
                                icon: Icon(
                                  Icons.refresh_rounded,
                                  size: 18,
                                  color: scheme.primary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: Dimens.spacing12),
                      TextField(
                        controller: _partnerAccountCtrl,
                        decoration: const InputDecoration(
                          labelText: '结伴对象的云端空间名',
                          prefixIcon: Icon(Icons.favorite_outline_rounded, size: 19),
                        ),
                      ),
                      const SizedBox(height: Dimens.spacing12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _partnerCodeCtrl,
                              textCapitalization: TextCapitalization.characters,
                              decoration: const InputDecoration(
                                labelText: '对方的 6 位共享码',
                                prefixIcon: Icon(Icons.key_outlined, size: 19),
                              ),
                            ),
                          ),
                          const SizedBox(width: Dimens.spacing8),
                          Expanded(
                            child: TextField(
                              controller: _partnerNameCtrl,
                              decoration: const InputDecoration(
                                labelText: '备注昵称',
                                hintText: '对象',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: Dimens.spacing16),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: (_busy || !_config.isAuthenticated)
                                  ? null
                                  : _uploadTodayOnly,
                              icon: const Icon(Icons.upload_rounded, size: 18),
                              label: const Text('同步我的今日'),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size.fromHeight(46),
                              ),
                            ),
                          ),
                          const SizedBox(width: Dimens.spacing8),
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: (_busy || !_config.isAuthenticated)
                                  ? null
                                  : _analyzePartnerToday,
                              icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                              label: const Text('分析 TA 的今日'),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(46),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  Widget _statChip(
    BuildContext context,
    AppPalette palette,
    Color fill,
    Color borderColor,
    String label,
    String value,
  ) {
    final text = Theme.of(context).textTheme;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: Dimens.borderRadiusS,
          border: Border.all(color: borderColor, width: Dimens.hairline),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: text.labelSmall?.copyWith(
                fontSize: 11,
                color: palette.textMuted,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              value,
              style: text.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: palette.textStrong,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
