import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/section_group.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/features/home/presentation/widgets/daily_diet_analysis_sheet.dart';
import 'package:opennutritracker/features/webdav/data/webdav_config.dart';
import 'package:opennutritracker/features/webdav/data/webdav_sync_service.dart';

/// MD3 × iOS 风格「WebDAV 云备份与结伴饮食共享」页面：
/// - 通过 WebDAV 不同账户名目录区分两人数据（`<root>/<account>/`）
/// - 支持一键全量备份/恢复（饮食、运动、体重、食谱、目标、自建食物库、日用库存）
/// - 支持一键拉取结伴对象的今日饮食快照并直接调用 AI 分析
class WebDavSyncPage extends StatefulWidget {
  const WebDavSyncPage({super.key});

  @override
  State<WebDavSyncPage> createState() => _WebDavSyncPageState();
}

class _WebDavSyncPageState extends State<WebDavSyncPage> {
  final _urlCtrl = TextEditingController();
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _rootCtrl = TextEditingController(text: 'QingShu');
  final _myAccountCtrl = TextEditingController();
  final _partnerAccountCtrl = TextEditingController();
  final _partnerNameCtrl = TextEditingController(text: '对象');
  final _partnerUserCtrl = TextEditingController();
  final _partnerPassCtrl = TextEditingController();

  bool _loading = true;
  bool _busy = false;
  bool _obscurePass = true;
  bool _showPartnerAuth = false;
  String? _statusMsg;
  bool _statusIsError = false;
  String? _lastSyncIso;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _rootCtrl.dispose();
    _myAccountCtrl.dispose();
    _partnerAccountCtrl.dispose();
    _partnerNameCtrl.dispose();
    _partnerUserCtrl.dispose();
    _partnerPassCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final cfg = await WebDavConfigStorage.read();
    if (!mounted) return;
    _urlCtrl.text = cfg.serverUrl;
    _userCtrl.text = cfg.username;
    _passCtrl.text = cfg.password;
    _rootCtrl.text = cfg.rootFolder.isNotEmpty ? cfg.rootFolder : 'QingShu';
    _myAccountCtrl.text = cfg.myAccountName;
    _partnerAccountCtrl.text = cfg.partnerAccountName;
    _partnerNameCtrl.text =
        cfg.partnerDisplayName.isNotEmpty ? cfg.partnerDisplayName : '对象';
    _partnerUserCtrl.text = cfg.partnerUsername;
    _partnerPassCtrl.text = cfg.partnerPassword;
    _showPartnerAuth =
        cfg.partnerUsername.isNotEmpty || cfg.partnerPassword.isNotEmpty;
    _lastSyncIso = cfg.lastSyncIso;
    setState(() => _loading = false);
  }

  WebDavConfig _buildConfigFromForm() {
    return WebDavConfig(
      serverUrl: _urlCtrl.text.trim(),
      username: _userCtrl.text.trim(),
      password: _passCtrl.text,
      rootFolder: _rootCtrl.text.trim().isNotEmpty
          ? _rootCtrl.text.trim()
          : 'QingShu',
      myAccountName: _myAccountCtrl.text.trim(),
      partnerAccountName: _partnerAccountCtrl.text.trim(),
      partnerDisplayName: _partnerNameCtrl.text.trim().isNotEmpty
          ? _partnerNameCtrl.text.trim()
          : '对象',
      partnerUsername: _partnerUserCtrl.text.trim(),
      partnerPassword: _partnerPassCtrl.text,
      lastSyncIso: _lastSyncIso,
    );
  }

  Future<WebDavConfig> _saveConfig({bool showFeedback = true}) async {
    final cfg = _buildConfigFromForm();
    await WebDavConfigStorage.save(cfg);
    if (showFeedback && mounted) {
      setState(() {
        _statusMsg = '配置已安全保存到本机加密存储';
        _statusIsError = false;
      });
    }
    return cfg;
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

  Future<void> _testConnection() async {
    await _runBusy(() async {
      final cfg = await _saveConfig(showFeedback: false);
      final msg = await WebDavSyncService.testConnection(cfg);
      if (!mounted) return;
      setState(() {
        _statusMsg = msg;
        _statusIsError = false;
      });
    });
  }

  Future<void> _backupNow() async {
    await _runBusy(() async {
      final cfg = await _saveConfig(showFeedback: false);
      final bytes = await WebDavSyncService.backupAll(cfg);
      final updated = await WebDavConfigStorage.read();
      if (!mounted) return;
      final kb = (bytes / 1024).toStringAsFixed(1);
      setState(() {
        _lastSyncIso = updated.lastSyncIso;
        _statusMsg =
            '全量备份成功（$kb KB），已同步今日快照至 /${cfg.effectiveRootFolder}/${cfg.effectiveMyAccount}/';
        _statusIsError = false;
      });
    });
  }

  Future<void> _restoreNow() async {
    final cfg = await _saveConfig(showFeedback: false);
    if (!cfg.isConfigured) {
      setState(() {
        _statusMsg = '请先填写 WebDAV 服务器地址、账号与密码';
        _statusIsError = true;
      });
      return;
    }
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('从 WebDAV 恢复数据'),
        content: Text(
          '将下载 /${cfg.effectiveRootFolder}/${cfg.effectiveMyAccount}/backup_latest.zip 并覆盖合并当前设备的饮食、运动、体重、自建食物库与日用记录。确定继续吗？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(minimumSize: const Size(88, 42)),
            child: const Text('开始恢复'),
          ),
        ],
      ),
    );
    if (ok != true) return;

    await _runBusy(() async {
      await WebDavSyncService.restoreAll(cfg);
      if (!mounted) return;
      setState(() {
        _statusMsg = '已从 WebDAV 恢复你的全部数据并刷新首页';
        _statusIsError = false;
      });
    });
  }

  Future<void> _openPartnerAnalysis() async {
    final cfg = await _saveConfig(showFeedback: false);
    if (!cfg.hasPartner) {
      setState(() {
        _statusMsg = '请先填写 WebDAV 信息及「结伴对象账户名」';
        _statusIsError = true;
      });
      return;
    }
    final mySnap = WebDavSyncService.buildMyCurrentTodaySnapshot();
    if (!mounted) return;
    if (mySnap == null) {
      setState(() {
        _statusMsg = '请先回到首页加载一次数据后再查看结伴分析';
        _statusIsError = true;
      });
      return;
    }
    await showDailyDietAnalysisSheet(
      context,
      snapshot: mySnap,
      startWithPartner: true,
    );
  }

  String _formatLastSync() {
    if (_lastSyncIso == null || _lastSyncIso!.isEmpty) return '尚未同步';
    final dt = DateTime.tryParse(_lastSyncIso!)?.toLocal();
    if (dt == null) return '尚未同步';
    return '上次同步：${dt.month}/${dt.day} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    InputDecoration dec(String label, {String? hint, Widget? suffix}) =>
        InputDecoration(
          labelText: label,
          hintText: hint,
          suffixIcon: suffix,
        );

    return Scaffold(
      appBar: AppBar(
        title: const Text('WebDAV 备份与结伴'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: Dimens.spacing8),
            child: TextButton(
              onPressed: _busy ? null : () => _saveConfig(),
              child: const Text('保存'),
            ),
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
                // 顶部快捷操作卡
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
                              Icons.cloud_sync_rounded,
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
                                  '云端同步与结伴关心',
                                  style: text.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _formatLastSync(),
                                  style: text.bodySmall?.copyWith(
                                    color: palette.textMuted,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (_busy)
                            SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.4,
                                color: scheme.primary,
                              ),
                            ),
                        ],
                      ),
                      if (_statusMsg != null) ...[
                        const SizedBox(height: Dimens.spacing12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: Dimens.spacing12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: (_statusIsError
                                    ? scheme.error
                                    : scheme.primary)
                                .withValues(alpha: 0.10),
                            borderRadius: Dimens.borderRadiusS,
                            border: Border.all(
                              color: (_statusIsError
                                      ? scheme.error
                                      : scheme.primary)
                                  .withValues(alpha: 0.28),
                              width: Dimens.hairline,
                            ),
                          ),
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
                      const SizedBox(height: Dimens.spacing16),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: _busy ? null : _backupNow,
                              icon: const Icon(
                                Icons.cloud_upload_rounded,
                                size: 18,
                              ),
                              label: const Text('立即备份'),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(46),
                              ),
                            ),
                          ),
                          const SizedBox(width: Dimens.spacing8),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _busy ? null : _restoreNow,
                              icon: const Icon(
                                Icons.cloud_download_rounded,
                                size: 18,
                              ),
                              label: const Text('云端恢复'),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size.fromHeight(46),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: Dimens.spacing8),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: _busy ? null : _openPartnerAnalysis,
                          icon: Icon(
                            Icons.auto_awesome_rounded,
                            size: 18,
                            color: scheme.primary,
                          ),
                          label: Text(
                            '拉取并 AI 分析「${_partnerNameCtrl.text.trim().isEmpty ? '对象' : _partnerNameCtrl.text.trim()}」的今日饮食',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: scheme.primary,
                            minimumSize: const Size.fromHeight(46),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: Dimens.spacing20),

                // 1. WebDAV 服务器与本人账户配置
                SectionHeader(label: 'WebDAV 服务器与我的账户', palette: palette),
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
                            child: Text(
                              '支持坚果云、Nextcloud、Alist 与家庭 NAS。',
                              style: text.bodySmall
                                  ?.copyWith(color: palette.textMuted),
                            ),
                          ),
                          TextButton(
                            onPressed: _busy ? null : _testConnection,
                            child: const Text('测试连接'),
                          ),
                        ],
                      ),
                      const SizedBox(height: Dimens.spacing8),
                      TextField(
                        controller: _urlCtrl,
                        keyboardType: TextInputType.url,
                        decoration: dec(
                          'WebDAV 服务器地址 *',
                          hint: 'https://dav.jianguoyun.com/dav/',
                        ),
                      ),
                      const SizedBox(height: Dimens.spacing12),
                      TextField(
                        controller: _userCtrl,
                        decoration: dec(
                          'WebDAV 登录账号 *',
                          hint: '邮箱或用户名',
                        ),
                      ),
                      const SizedBox(height: Dimens.spacing12),
                      TextField(
                        controller: _passCtrl,
                        obscureText: _obscurePass,
                        decoration: dec(
                          'WebDAV 密码 / 应用专用密码 *',
                          hint: '坚果云请填应用密码',
                          suffix: IconButton(
                            onPressed: () =>
                                setState(() => _obscurePass = !_obscurePass),
                            icon: Icon(
                              _obscurePass
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              size: 20,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: Dimens.spacing12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _rootCtrl,
                              decoration: dec('同步根目录', hint: 'QingShu'),
                            ),
                          ),
                          const SizedBox(width: Dimens.spacing8),
                          Expanded(
                            child: TextField(
                              controller: _myAccountCtrl,
                              decoration: dec(
                                '我的账户名（目录）',
                                hint: '留空同登录账号',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: Dimens.spacing20),

                // 2. 结伴对象配置
                SectionHeader(label: '结伴共享方案', palette: palette),
                const SizedBox(height: Dimens.spacing8),
                AppCard(
                  borderRadius: Dimens.radiusL,
                  padding: const EdgeInsets.all(Dimens.spacing16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '两台手机配置同一个 WebDAV 与同步目录，但「我的账户名」各自填不同名字（如 lin 与 girl），互相填对方的账户名即可随时查看并 AI 分析对方的今日饮食，且完整备份互不覆盖。',
                        style:
                            text.bodySmall?.copyWith(color: palette.textMuted),
                      ),
                      const SizedBox(height: Dimens.spacing12),
                      Row(
                        children: [
                          Expanded(
                            flex: 4,
                            child: TextField(
                              controller: _partnerNameCtrl,
                              onChanged: (_) => setState(() {}),
                              decoration: dec('对象昵称', hint: '如 对象 / 宝宝'),
                            ),
                          ),
                          const SizedBox(width: Dimens.spacing8),
                          Expanded(
                            flex: 6,
                            child: TextField(
                              controller: _partnerAccountCtrl,
                              decoration: dec(
                                '对象账户名（目录）',
                                hint: '对方设置的账户名',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: Dimens.spacing8),
                      InkWell(
                        borderRadius: Dimens.borderRadiusS,
                        onTap: () => setState(
                          () => _showPartnerAuth = !_showPartnerAuth,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 6,
                            horizontal: 4,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '对方使用独立 WebDAV 账号/密码（同网盘留空即可）',
                                  style: text.labelSmall
                                      ?.copyWith(color: scheme.primary),
                                ),
                              ),
                              Icon(
                                _showPartnerAuth
                                    ? Icons.keyboard_arrow_up_rounded
                                    : Icons.keyboard_arrow_down_rounded,
                                size: 18,
                                color: scheme.primary,
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_showPartnerAuth) ...[
                        const SizedBox(height: Dimens.spacing8),
                        TextField(
                          controller: _partnerUserCtrl,
                          decoration: dec('对方 WebDAV 账号（选填）'),
                        ),
                        const SizedBox(height: Dimens.spacing12),
                        TextField(
                          controller: _partnerPassCtrl,
                          obscureText: true,
                          decoration: dec('对方 WebDAV 密码（选填）'),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
