import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

/// 应用内 APK 下载取消令牌。
class ApkDownloadCancelToken {
  bool _cancelled = false;
  http.Client? _client;

  bool get isCancelled => _cancelled;

  void _attach(http.Client client) {
    _client = client;
  }

  void cancel() {
    _cancelled = true;
    try {
      _client?.close();
    } catch (_) {}
  }
}

/// GitHub Release 信息模型（参考开源 Flutter/Android 应用标准更新方案）。
class AppReleaseInfo {
  final String tagName;
  final String versionName;
  final int buildNumber;
  final String releaseNotes;
  final String htmlUrl;
  final String? apkDownloadUrl;
  final String? apkName;
  final int? apkSizeBytes;
  final String? publishedAt;

  const AppReleaseInfo({
    required this.tagName,
    required this.versionName,
    required this.buildNumber,
    required this.releaseNotes,
    required this.htmlUrl,
    this.apkDownloadUrl,
    this.apkName,
    this.apkSizeBytes,
    this.publishedAt,
  });

  String get formattedSize {
    final bytes = apkSizeBytes;
    if (bytes == null || bytes <= 0) return '';
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }
}

class AppUpdateCheckResult {
  final String currentVersionName;
  final int currentBuildNumber;
  final AppReleaseInfo? latest;
  final bool hasUpdate;
  final String? errorMessage;

  const AppUpdateCheckResult({
    required this.currentVersionName,
    required this.currentBuildNumber,
    this.latest,
    this.hasUpdate = false,
    this.errorMessage,
  });

  String get currentVersionLabel =>
      currentBuildNumber > 0
          ? 'v$currentVersionName+$currentBuildNumber'
          : 'v$currentVersionName';
}

/// 基于 GitHub Releases API 的轻量级应用内更新服务。
class AppUpdateService {
  static const String repoOwner = 'Xinzhikab';
  static const String repoName = 'qingshu';
  static const String repoUrl = 'https://github.com/$repoOwner/$repoName';
  static const String _latestApiUrl =
      'https://api.github.com/repos/$repoOwner/$repoName/releases/latest';

  static const _boxName = 'AppUpdateBox';
  static const _skippedTagKey = 'skipped_tag';
  static const _lastAutoCheckDayKey = 'last_auto_check_day';

  /// 全局响应式新版本状态：驱动底栏「我的」与设置页「检查更新」红点提醒。
  static final ValueNotifier<AppUpdateCheckResult?> latestAvailable =
      ValueNotifier<AppUpdateCheckResult?>(null);

  static Box<String>? _box;

  static Future<Box<String>> _openBox() async {
    if (_box != null && _box!.isOpen) return _box!;
    _box = await Hive.openBox<String>(_boxName);
    return _box!;
  }

  static Future<String?> getSkippedTag() async {
    final box = await _openBox();
    return box.get(_skippedTagKey);
  }

  static Future<void> setSkippedTag(String tag) async {
    final box = await _openBox();
    await box.put(_skippedTagKey, tag);
    if (latestAvailable.value?.latest?.tagName == tag) {
      latestAvailable.value = null;
    }
  }

  static String _todayKey() {
    final now = DateTime.now();
    return '${now.year}-${now.month}-${now.day}';
  }

  static Future<bool> shouldAutoCheckToday() async {
    final box = await _openBox();
    return box.get(_lastAutoCheckDayKey) != _todayKey();
  }

  static Future<void> markAutoCheckedToday() async {
    final box = await _openBox();
    await box.put(_lastAutoCheckDayKey, _todayKey());
  }

  static const MethodChannel _installerChannel =
      MethodChannel('com.qingshu.app/apk_installer');

  /// 为国内网络提供多线路可选加速下载链接（自动故障切换）。
  static String buildAcceleratedUrl(String rawUrl) =>
      'https://gh-proxy.com/$rawUrl';

  static List<({String label, String url})> buildDownloadCandidates(
    String rawUrl, {
    required bool preferMirror,
  }) {
    final mirrors = <({String label, String url})>[
      (label: '国内加速通道 1', url: 'https://gh-proxy.com/$rawUrl'),
      (label: '国内加速通道 2', url: 'https://ghfast.top/$rawUrl'),
    ];
    final direct = (label: 'GitHub 直连', url: rawUrl);
    return preferMirror ? [...mirrors, direct] : [direct, ...mirrors];
  }

  /// 应用内流式下载 APK 至缓存目录 `apk_updates/`，实时回调进度并支持取消。
  static Future<String> downloadApk({
    required String url,
    required String fileName,
    int? expectedBytes,
    ApkDownloadCancelToken? cancelToken,
    required void Function(int receivedBytes, int totalBytes) onProgress,
  }) async {
    final cacheDir = await getTemporaryDirectory();
    final updateDir = Directory('${cacheDir.path}/apk_updates');
    if (!await updateDir.exists()) {
      await updateDir.create(recursive: true);
    }

    // 清理旧版本缓存 APK，避免长期占用手机空间
    try {
      await for (final entity in updateDir.list()) {
        if (entity is File && entity.path.toLowerCase().endsWith('.apk')) {
          await entity.delete();
        }
      }
    } catch (_) {}

    final safeName = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final targetPath =
        '${updateDir.path}/${safeName.endsWith('.apk') ? safeName : '$safeName.apk'}';
    final file = File(targetPath);

    final client = http.Client();
    cancelToken?._attach(client);
    IOSink? sink;

    try {
      final request = http.Request('GET', Uri.parse(url))
        ..headers['User-Agent'] = 'qingshu-android-app';
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 25));

      if (response.statusCode != 200) {
        throw HttpException('下载失败（HTTP ${response.statusCode}）');
      }

      final totalBytes =
          (response.contentLength != null && response.contentLength! > 0)
              ? response.contentLength!
              : (expectedBytes ?? 0);

      sink = file.openWrite();
      var received = 0;
      var lastEmitMs = 0;
      onProgress(0, totalBytes);

      await for (final chunk in response.stream) {
        if (cancelToken?.isCancelled == true) {
          throw const _DownloadCancelledException();
        }
        sink.add(chunk);
        received += chunk.length;
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        if (nowMs - lastEmitMs >= 80 || (totalBytes > 0 && received >= totalBytes)) {
          lastEmitMs = nowMs;
          onProgress(received, totalBytes);
        }
      }

      await sink.flush();
      await sink.close();
      sink = null;

      if (cancelToken?.isCancelled == true) {
        throw const _DownloadCancelledException();
      }
      if (!await file.exists() || await file.length() <= 0) {
        throw const FileSystemException('下载的安装包为空');
      }
      onProgress(received, totalBytes > 0 ? totalBytes : received);
      return targetPath;
    } catch (e) {
      try {
        await sink?.close();
      } catch (_) {}
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {}
      rethrow;
    } finally {
      client.close();
    }
  }

  /// 调用 Android 原生 FileProvider + 系统安装器直接安装已下载的 APK。
  /// 返回值：`'ok'` | `'need_permission'` | `'file_missing'` | `'error'`。
  static Future<String> installApk(String filePath) async {
    try {
      final res = await _installerChannel.invokeMethod<String>(
        'installApk',
        {'path': filePath},
      );
      return res ?? 'error';
    } catch (_) {
      return 'error';
    }
  }

  static Future<String> getCurrentVersionLabel() async {
    final info = await PackageInfo.fromPlatform();
    final cleanVer = info.version.split('-').first;
    final build = int.tryParse(info.buildNumber) ?? 0;
    return build > 0 ? 'v$cleanVer+$build' : 'v$cleanVer';
  }

  static Future<AppUpdateCheckResult> checkForUpdate({
    Duration timeout = const Duration(seconds: 9),
  }) async {
    final info = await PackageInfo.fromPlatform();
    final currentVersion = info.version.split('-').first.trim();
    final currentBuild = int.tryParse(info.buildNumber.trim()) ?? 0;

    // 3 级高可用拉取：
    // 1) GitHub Releases API 直连
    // 2) 国内代理加速 GitHub Releases API（绕开直连超时与单 IP 限流）
    // 3) GitHub `/releases/latest` 302 重定向头解析（完全不受 API 60次/小时限流影响）
    AppReleaseInfo? release;
    String? lastErr;

    final apiCandidates = <String>[
      _latestApiUrl,
      'https://gh-proxy.com/$_latestApiUrl',
    ];
    for (final url in apiCandidates) {
      try {
        final resp = await http
            .get(
              Uri.parse(url),
              headers: const {
                'Accept': 'application/vnd.github+json',
                'User-Agent': 'qingshu-android-app',
              },
            )
            .timeout(timeout);
        if (resp.statusCode == 200) {
          final data = jsonDecode(resp.body) as Map<String, dynamic>;
          release = _parseReleaseJson(data);
          if (release != null) break;
        } else if (resp.statusCode == 404) {
          lastErr = '仓库暂未发布 Release 版本';
        } else {
          lastErr = '检查更新失败（HTTP ${resp.statusCode}）';
        }
      } catch (_) {
        lastErr = '无法连接更新服务器，请检查网络后重试';
      }
    }

    // 第 3 级兜底：绕开 GitHub API 限流，直接读取 releases/latest 302 重定向 Location
    release ??= await _fetchReleaseViaRedirect(timeout: timeout);

    if (release == null) {
      return AppUpdateCheckResult(
        currentVersionName: currentVersion,
        currentBuildNumber: currentBuild,
        errorMessage: lastErr ?? '无法连接 GitHub，请检查网络后重试',
      );
    }

    final hasUpdate = _isRemoteNewer(
      currentVersion: currentVersion,
      currentBuild: currentBuild,
      remoteVersion: release.versionName,
      remoteBuild: release.buildNumber,
    );

    final result = AppUpdateCheckResult(
      currentVersionName: currentVersion,
      currentBuildNumber: currentBuild,
      latest: release,
      hasUpdate: hasUpdate,
    );

    // 同步全局红点提醒状态
    if (hasUpdate) {
      final skipped = await getSkippedTag();
      if (skipped != release.tagName) {
        latestAvailable.value = result;
      }
    } else {
      latestAvailable.value = null;
    }

    return result;
  }

  static AppReleaseInfo? _parseReleaseJson(Map<String, dynamic> data) {
    final tagName = (data['tag_name'] as String? ?? '').trim();
    if (tagName.isEmpty) return null;
    final htmlUrl =
        (data['html_url'] as String? ?? '$repoUrl/releases/latest').trim();
    final body = (data['body'] as String? ?? '').trim();
    final publishedAt = data['published_at'] as String?;

    String? apkUrl;
    String? apkName;
    int? apkSize;
    final assets = data['assets'];
    if (assets is List) {
      for (final a in assets) {
        if (a is Map<String, dynamic>) {
          final name = (a['name'] as String? ?? '').trim();
          if (name.toLowerCase().endsWith('.apk')) {
            apkName = name;
            apkUrl = a['browser_download_url'] as String?;
            apkSize = (a['size'] as num?)?.toInt();
            break;
          }
        }
      }
    }

    final (remoteVersion, remoteBuild) = _parseTag(tagName);
    return AppReleaseInfo(
      tagName: tagName,
      versionName: remoteVersion,
      buildNumber: remoteBuild,
      releaseNotes: body.isEmpty ? '性能优化与问题修复' : body,
      htmlUrl: htmlUrl,
      apkDownloadUrl: apkUrl,
      apkName: apkName,
      apkSizeBytes: apkSize,
      publishedAt: publishedAt,
    );
  }

  /// 通过 `releases/latest` 302 重定向提取最新 tag（完全不受 GitHub API 限流影响）。
  static Future<AppReleaseInfo?> _fetchReleaseViaRedirect({
    required Duration timeout,
  }) async {
    final client = http.Client();
    try {
      final req = http.Request('GET', Uri.parse('$repoUrl/releases/latest'))
        ..followRedirects = false
        ..headers['User-Agent'] = 'qingshu-android-app';
      final resp = await client.send(req).timeout(timeout);
      final location = resp.headers['location'];
      if (location == null || !location.contains('/releases/tag/')) {
        return null;
      }
      final tagName =
          Uri.decodeComponent(location.split('/releases/tag/').last.trim());
      if (tagName.isEmpty) return null;
      final (remoteVersion, remoteBuild) = _parseTag(tagName);
      final fallbackApkName = 'qingshu-$tagName.apk';
      return AppReleaseInfo(
        tagName: tagName,
        versionName: remoteVersion,
        buildNumber: remoteBuild,
        releaseNotes: '发现新版本 $tagName，点击下方按钮即可一键下载并安装。',
        htmlUrl: location,
        apkDownloadUrl:
            '$repoUrl/releases/download/$tagName/$fallbackApkName',
        apkName: fallbackApkName,
      );
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  /// 解析类似 `v2.7.0+85`、`v2.7.0-85`、`2.7.0` 的标签。
  static (String, int) _parseTag(String rawTag) {
    var s = rawTag.trim();
    if (s.startsWith('v') || s.startsWith('V')) {
      s = s.substring(1);
    }
    final plusIdx = s.indexOf('+');
    if (plusIdx > 0) {
      final ver = s.substring(0, plusIdx).split('-').first;
      final build = int.tryParse(s.substring(plusIdx + 1)) ?? 0;
      return (ver, build);
    }
    final dashMatch = RegExp(r'^(\d+\.\d+\.\d+)-(\d+)$').firstMatch(s);
    if (dashMatch != null) {
      return (dashMatch.group(1)!, int.tryParse(dashMatch.group(2)!) ?? 0);
    }
    return (s.split('-').first, 0);
  }

  static bool _isRemoteNewer({
    required String currentVersion,
    required int currentBuild,
    required String remoteVersion,
    required int remoteBuild,
  }) {
    final cur = currentVersion.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final rem = remoteVersion.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final len = cur.length > rem.length ? cur.length : rem.length;
    for (var i = 0; i < len; i++) {
      final c = i < cur.length ? cur[i] : 0;
      final r = i < rem.length ? rem[i] : 0;
      if (r != c) return r > c;
    }
    if (remoteBuild > 0 && currentBuild > 0) {
      return remoteBuild > currentBuild;
    }
    return false;
  }
}

class _DownloadCancelledException implements Exception {
  const _DownloadCancelledException();
}
