import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/features/settings/data/app_update_service.dart';

/// 现代 MD3 × iOS 风格「应用内更新」弹窗：
/// 直接在 App 内流式下载 APK（实时进度条 + 速度 + 可取消），下载完成后直接调起系统安装器，全程不跳转浏览器。
Future<void> showAppUpdateDialog(
  BuildContext context,
  AppUpdateCheckResult result,
) async {
  if (result.latest == null) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => _AppUpdateDialog(result: result),
  );
}

enum _UpdatePhase { idle, downloading, readyToInstall, needPermission, error }

class _AppUpdateDialog extends StatefulWidget {
  final AppUpdateCheckResult result;

  const _AppUpdateDialog({required this.result});

  @override
  State<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<_AppUpdateDialog> {
  _UpdatePhase _phase = _UpdatePhase.idle;
  bool _useMirror = true;
  String _activeChannelLabel = '国内加速通道 1';
  int _receivedBytes = 0;
  int _totalBytes = 0;
  double _speedBytesPerSec = 0;
  int _lastSpeedSampleMs = 0;
  int _lastSpeedSampleBytes = 0;
  String? _downloadedApkPath;
  String? _errorText;
  ApkDownloadCancelToken? _cancelToken;

  AppReleaseInfo get _release => widget.result.latest!;

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  Future<void> _startDownload({required bool useMirror}) async {
    final rawUrl = _release.apkDownloadUrl;
    if (rawUrl == null || rawUrl.isEmpty) {
      setState(() {
        _phase = _UpdatePhase.error;
        _errorText = '该版本未附带可下载的 APK 安装包';
      });
      return;
    }

    HapticFeedback.lightImpact();
    _cancelToken?.cancel();
    final token = ApkDownloadCancelToken();
    _cancelToken = token;

    final candidates = AppUpdateService.buildDownloadCandidates(
      rawUrl,
      preferMirror: useMirror,
    );
    final fileName = _release.apkName ?? 'qingshu_${_release.tagName}.apk';

    Object? lastError;
    for (final candidate in candidates) {
      if (!mounted || token.isCancelled) return;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      setState(() {
        _useMirror = useMirror;
        _activeChannelLabel = candidate.label;
        _phase = _UpdatePhase.downloading;
        _receivedBytes = 0;
        _totalBytes = _release.apkSizeBytes ?? 0;
        _speedBytesPerSec = 0;
        _lastSpeedSampleMs = nowMs;
        _lastSpeedSampleBytes = 0;
        _errorText = null;
      });

      try {
        final localPath = await AppUpdateService.downloadApk(
          url: candidate.url,
          fileName: fileName,
          expectedBytes: _release.apkSizeBytes,
          cancelToken: token,
          onProgress: (received, total) {
            if (!mounted || token.isCancelled) return;
            final t = DateTime.now().millisecondsSinceEpoch;
            final dt = t - _lastSpeedSampleMs;
            var speed = _speedBytesPerSec;
            if (dt >= 400) {
              speed = (received - _lastSpeedSampleBytes) * 1000.0 / dt;
              _lastSpeedSampleMs = t;
              _lastSpeedSampleBytes = received;
            }
            setState(() {
              _receivedBytes = received;
              if (total > 0) _totalBytes = total;
              _speedBytesPerSec = speed < 0 ? 0 : speed;
            });
          },
        );

        if (!mounted || token.isCancelled) return;
        _downloadedApkPath = localPath;
        await _triggerInstall();
        return;
      } catch (e) {
        if (!mounted) return;
        if (token.isCancelled) {
          setState(() {
            _phase = _UpdatePhase.idle;
            _receivedBytes = 0;
            _speedBytesPerSec = 0;
          });
          return;
        }
        lastError = e;
      }
    }

    if (!mounted) return;
    setState(() {
      _phase = _UpdatePhase.error;
      _errorText = lastError != null
          ? '多条线路均下载失败，请检查网络连接后重试'
          : '下载失败，请稍后重试';
    });
  }

  Future<void> _triggerInstall() async {
    final path = _downloadedApkPath;
    if (path == null || path.isEmpty) return;
    HapticFeedback.mediumImpact();
    final status = await AppUpdateService.installApk(path);
    if (!mounted) return;
    if (status == 'need_permission') {
      setState(() => _phase = _UpdatePhase.needPermission);
    } else if (status == 'ok') {
      setState(() => _phase = _UpdatePhase.readyToInstall);
    } else {
      setState(() {
        _phase = _UpdatePhase.error;
        _errorText = '调起系统安装器失败，请重试';
      });
    }
  }

  void _cancelDownload() {
    HapticFeedback.lightImpact();
    _cancelToken?.cancel();
    setState(() {
      _phase = _UpdatePhase.idle;
      _receivedBytes = 0;
      _speedBytesPerSec = 0;
    });
  }

  String _formatMb(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  String _formatSpeed(double bytesPerSec) {
    if (bytesPerSec <= 0) return '连接中...';
    final mb = bytesPerSec / (1024 * 1024);
    if (mb >= 1.0) return '${mb.toStringAsFixed(1)} MB/s';
    return '${(bytesPerSec / 1024).round()} KB/s';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final progress = (_totalBytes > 0)
        ? (_receivedBytes / _totalBytes).clamp(0.0, 1.0)
        : null;

    return PopScope(
      canPop: _phase != _UpdatePhase.downloading,
      child: Dialog(
        backgroundColor: palette.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 24),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      _phase == _UpdatePhase.readyToInstall
                          ? Icons.check_circle_rounded
                          : Icons.system_update_rounded,
                      color: scheme.primary,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '发现新版本 ${_release.tagName}',
                          style: text.titleMedium?.copyWith(
                            color: palette.textStrong,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '当前 ${widget.result.currentVersionLabel}'
                          '${_release.formattedSize.isNotEmpty ? ' · ${_release.formattedSize}' : ''}',
                          style: text.bodySmall?.copyWith(
                            color: palette.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 200),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: palette.surfaceMuted.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: SingleChildScrollView(
                    child: Text(
                      _release.releaseNotes,
                      style: text.bodySmall?.copyWith(
                        color: palette.textStrong,
                        height: 1.5,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),

              if (_phase == _UpdatePhase.downloading) ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      progress != null
                          ? '正在应用内下载 ${(progress * 100).round()}%'
                          : '正在应用内下载...',
                      style: text.labelLarge?.copyWith(
                        color: palette.textStrong,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      _formatSpeed(_speedBytesPerSec),
                      style: text.bodySmall?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 8,
                    backgroundColor: palette.surfaceMuted,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _totalBytes > 0
                      ? '${_formatMb(_receivedBytes)} / ${_formatMb(_totalBytes)} · $_activeChannelLabel'
                      : '${_formatMb(_receivedBytes)} · $_activeChannelLabel',
                  style: text.bodySmall?.copyWith(
                    color: palette.textMuted,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 14),
                OutlinedButton(
                  onPressed: _cancelDownload,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(42),
                    side: BorderSide(color: palette.border),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: const Text('取消下载'),
                ),
              ] else if (_phase == _UpdatePhase.needPermission) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF3B353).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '安装包已下载完成！请先在刚刚打开的系统设置中允许「轻数」安装未知应用，返回后点击下方按钮立即安装。',
                    style: text.bodySmall?.copyWith(
                      color: palette.textStrong,
                      height: 1.45,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _triggerInstall,
                  icon: const Icon(Icons.install_mobile_rounded, size: 18),
                  label: const Text('已授权，立即安装'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text('稍后', style: TextStyle(color: palette.textMuted)),
                ),
              ] else if (_phase == _UpdatePhase.readyToInstall) ...[
                FilledButton.icon(
                  onPressed: _triggerInstall,
                  icon: const Icon(Icons.install_mobile_rounded, size: 18),
                  label: const Text('重新调起安装界面'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text('关闭', style: TextStyle(color: palette.textMuted)),
                ),
              ] else if (_phase == _UpdatePhase.error) ...[
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.error.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _errorText ?? '下载失败，请重试',
                    style: text.bodySmall?.copyWith(
                      color: scheme.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () => _startDownload(useMirror: !_useMirror),
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: Text(
                    _useMirror ? '切换 GitHub 原链下载' : '切换国内加速下载',
                  ),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: () => _startDownload(useMirror: _useMirror),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(42),
                    side: BorderSide(color: palette.border),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: const Text('重试当前线路'),
                ),
                const SizedBox(height: 4),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text('关闭', style: TextStyle(color: palette.textMuted)),
                ),
              ] else ...[
                FilledButton.icon(
                  onPressed: () => _startDownload(useMirror: true),
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: const Text('一键下载并安装（智能加速）'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => _startDownload(useMirror: false),
                  icon: const Icon(Icons.cloud_download_outlined, size: 17),
                  label: const Text('GitHub 原链应用内下载'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(42),
                    side: BorderSide(color: palette.border),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton(
                      onPressed: () async {
                        await AppUpdateService.setSkippedTag(_release.tagName);
                        if (context.mounted) Navigator.of(context).pop();
                      },
                      child: Text(
                        '忽略此版本',
                        style: TextStyle(color: palette.textMuted),
                      ),
                    ),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(
                        '稍后再说',
                        style: TextStyle(color: palette.textStrong),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
