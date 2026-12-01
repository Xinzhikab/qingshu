import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/features/settings/data/app_update_service.dart';
import 'package:url_launcher/url_launcher.dart';

/// 现代 MD3 × iOS 风格「发现新版本」弹窗。
Future<void> showAppUpdateDialog(
  BuildContext context,
  AppUpdateCheckResult result,
) async {
  final release = result.latest;
  if (release == null) return;

  final isDark = Theme.of(context).brightness == Brightness.dark;
  final palette = isDark ? AppPalette.dark : AppPalette.light;
  final scheme = Theme.of(context).colorScheme;
  final text = Theme.of(context).textTheme;

  Future<void> openUrl(String url) async {
    HapticFeedback.lightImpact();
    final uri = Uri.parse(url);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  await showDialog<void>(
    context: context,
    builder: (ctx) => Dialog(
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
                    Icons.system_update_rounded,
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
                        '发现新版本 ${release.tagName}',
                        style: text.titleMedium?.copyWith(
                          color: palette.textStrong,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '当前 ${result.currentVersionLabel}'
                        '${release.formattedSize.isNotEmpty ? ' · ${release.formattedSize}' : ''}',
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
              constraints: const BoxConstraints(maxHeight: 220),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: palette.surfaceMuted.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: SingleChildScrollView(
                  child: Text(
                    release.releaseNotes,
                    style: text.bodySmall?.copyWith(
                      color: palette.textStrong,
                      height: 1.5,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            if (release.apkDownloadUrl != null) ...[
              FilledButton.icon(
                onPressed: () {
                  Navigator.of(ctx).pop();
                  openUrl(
                    AppUpdateService.buildAcceleratedUrl(
                      release.apkDownloadUrl!,
                    ),
                  );
                },
                icon: const Icon(Icons.download_rounded, size: 18),
                label: const Text('国内加速下载 APK'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(46),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.of(ctx).pop();
                  openUrl(release.apkDownloadUrl!);
                },
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: const Text('GitHub 原链下载'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(42),
                  side: BorderSide(color: palette.border),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ] else
              FilledButton.icon(
                onPressed: () {
                  Navigator.of(ctx).pop();
                  openUrl(release.htmlUrl);
                },
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: const Text('前往 GitHub Release 下载'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(46),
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
                    await AppUpdateService.setSkippedTag(release.tagName);
                    if (ctx.mounted) Navigator.of(ctx).pop();
                  },
                  child: Text(
                    '忽略此版本',
                    style: TextStyle(color: palette.textMuted),
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: Text(
                    '稍后再说',
                    style: TextStyle(color: palette.textStrong),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
