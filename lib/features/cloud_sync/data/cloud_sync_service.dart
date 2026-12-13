import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:opennutritracker/core/utils/local_avatar_store.dart';
import 'package:opennutritracker/features/cloud_sync/data/cloud_sync_config.dart';
import 'package:opennutritracker/features/cloud_sync/data/cloud_sync_data_codec.dart';
import 'package:opennutritracker/features/home/data/daily_diet_analysis_service.dart';
import 'package:opennutritracker/features/settings/data/app_update_service.dart';
import 'package:opennutritracker/features/webdav/data/webdav_sync_service.dart';

class CloudSyncException implements Exception {
  final String message;
  final int? statusCode;

  const CloudSyncException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

class CloudSyncStatusInfo {
  final String accountId;
  final String partnerShareCode;
  final int lastRevision;
  final int recordCount;
  final int snapshotCount;
  final int? todaySnapshotUpdatedAt;

  const CloudSyncStatusInfo({
    required this.accountId,
    required this.partnerShareCode,
    required this.lastRevision,
    required this.recordCount,
    required this.snapshotCount,
    this.todaySnapshotUpdatedAt,
  });

  factory CloudSyncStatusInfo.fromJson(Map<String, dynamic> map) =>
      CloudSyncStatusInfo(
        accountId: (map['accountId'] ?? '').toString(),
        partnerShareCode: (map['partnerShareCode'] ?? '').toString(),
        lastRevision: (map['lastRevision'] as num?)?.toInt() ?? 0,
        recordCount: (map['recordCount'] as num?)?.toInt() ?? 0,
        snapshotCount: (map['snapshotCount'] as num?)?.toInt() ?? 0,
        todaySnapshotUpdatedAt: (map['todaySnapshotUpdatedAt'] as num?)
            ?.toInt(),
      );
}

class CloudSnapshotMeta {
  final String id;
  final String label;
  final String appVersion;
  final String deviceId;
  final int sizeBytes;
  final int createdAt;

  const CloudSnapshotMeta({
    required this.id,
    required this.label,
    required this.appVersion,
    required this.deviceId,
    required this.sizeBytes,
    required this.createdAt,
  });

  factory CloudSnapshotMeta.fromJson(Map<String, dynamic> map) =>
      CloudSnapshotMeta(
        id: (map['id'] ?? '').toString(),
        label: (map['label'] ?? '').toString(),
        appVersion: (map['appVersion'] ?? '').toString(),
        deviceId: (map['deviceId'] ?? '').toString(),
        sizeBytes: (map['sizeBytes'] as num?)?.toInt() ?? 0,
        createdAt: (map['createdAt'] as num?)?.toInt() ?? 0,
      );
}

class CloudSyncRunResult {
  final int pulledCount;
  final int pushedCount;
  final int skippedCount;
  final int revision;
  final bool createdAutoSnapshot;

  const CloudSyncRunResult({
    required this.pulledCount,
    required this.pushedCount,
    required this.skippedCount,
    required this.revision,
    required this.createdAutoSnapshot,
  });
}

class CloudSyncRuntimeState {
  final bool syncing;
  final String? lastMessage;
  final bool lastWasError;
  final DateTime? lastSyncAt;

  const CloudSyncRuntimeState({
    this.syncing = false,
    this.lastMessage,
    this.lastWasError = false,
    this.lastSyncAt,
  });
}

/// 轻数云端同步核心服务（对接 Cloudflare Workers + D1）：
/// - 自动增量双向同步 + 多设备 LWW 合并
/// - 手动/每日自动全量压缩快照备份与历史版本一键恢复
/// - 结伴今日饮食快照推送与共享码拉取
class CloudSyncService {
  static const int _pushChunkSize = 200;

  static final ValueNotifier<CloudSyncRuntimeState> runtimeState =
      ValueNotifier<CloudSyncRuntimeState>(const CloudSyncRuntimeState());

  static bool _restoring = false;

  static Future<({int cursor, bool reset, List<CloudSyncRemoteRecord> records})>
  pullPages(
    int start,
    Future<Map<String, dynamic>> Function(int cursor) fetch,
  ) async {
    var cursor = start;
    final pulledAll = <CloudSyncRemoteRecord>[];
    var serverLastRev = cursor;
    var serverWasReset = false;

    while (true) {
      final pullData = await fetch(cursor);
      if (pullData['lastRevision'] is! int || pullData['hasMore'] is! bool) {
        throw const CloudSyncException('云端分页信息不完整，已停止同步');
      }
      serverLastRev = pullData['lastRevision'] as int;

      // 若云端版本小于本机游标（例如切换了新 NAS 服务器或重建了库），
      // 自动归零游标并触发全量推送，避免本地旧基线导致漏传
      if (serverLastRev < 0 || (serverWasReset && cursor > serverLastRev)) {
        throw const CloudSyncException('云端版本异常，请稍后重试');
      }
      if (cursor > serverLastRev) {
        serverWasReset = true;
        cursor = 0;
        pulledAll.clear();
        if (serverLastRev == 0) {
          break;
        }
        continue;
      }

      var pageMax = cursor;
      final rawList = pullData['records'];
      if (rawList is! List) throw const CloudSyncException('云端记录列表缺失');
      for (final item in rawList) {
        if (item is! Map<String, dynamic> ||
            item['recordId'] is! String ||
            item['collection'] is! String ||
            item['revision'] is! int ||
            (item['deleted'] != true && item['payload'] == null)) {
          throw const CloudSyncException('云端记录格式异常，已停止同步');
        }
        final row = CloudSyncRemoteRecord.fromJson(item);
        if (row.revision <= cursor ||
            row.revision > serverLastRev ||
            row.recordId.trim().isEmpty ||
            row.collection.trim().isEmpty) {
          throw const CloudSyncException('云端记录版本或标识异常');
        }
        if (row.revision > pageMax) pageMax = row.revision;
        pulledAll.add(row);
      }
      final hasMore = pullData['hasMore'] == true;
      final next = pullData['cursorRevision'] as int? ?? pageMax;
      if (next != pageMax ||
          (hasMore && next == cursor) ||
          (rawList.isEmpty && serverLastRev > cursor)) {
        throw const CloudSyncException('云端分页进度异常，已停止同步');
      }
      cursor = next;
      if (!hasMore) break;
    }

    return (cursor: cursor, reset: serverWasReset, records: pulledAll);
  }

  static Future<int> pushConfirmed({
    required List<CloudSyncChangeItem> changes,
    required Future<Map<String, dynamic>> Function(List<CloudSyncChangeItem>)
    send,
    required Future<void> Function() commit,
    int chunkSize = _pushChunkSize,
  }) async {
    if (chunkSize <= 0) throw ArgumentError.value(chunkSize);
    var applied = 0;
    for (var i = 0; i < changes.length; i += chunkSize) {
      final chunk = changes.sublist(
        i,
        (i + chunkSize).clamp(0, changes.length),
      );
      final result = await send(chunk);
      if (result['applied'] != chunk.length || result['skipped'] != 0) {
        throw const CloudSyncException('部分记录未确认，未推进同步进度，请重试');
      }
      applied += chunk.length;
    }
    await commit();
    return applied;
  }

  static Future<CloudSyncRunResult>? _inFlightFuture;

  static Uri _uri(
    CloudSyncConfig cfg,
    String path, [
    Map<String, String>? query,
  ]) {
    final base = Uri.parse(cfg.effectiveServerUrl);
    return base.replace(
      path: path,
      queryParameters: query == null || query.isEmpty ? null : query,
    );
  }

  static Map<String, dynamic> _parseJsonOrThrow(
    http.Response resp, {
    String fallbackError = '云端服务返回异常',
  }) {
    Map<String, dynamic>? decoded;
    try {
      final raw = jsonDecode(utf8.decode(resp.bodyBytes));
      if (raw is Map<String, dynamic>) decoded = raw;
    } catch (_) {}

    if (resp.statusCode >= 200 && resp.statusCode < 300 && decoded != null) {
      return decoded;
    }
    final errMsg = decoded?['error']?.toString();
    throw CloudSyncException(
      (errMsg != null && errMsg.isNotEmpty)
          ? errMsg
          : '$fallbackError（HTTP ${resp.statusCode}）',
      statusCode: resp.statusCode,
    );
  }

  /// 开通或登录云端同步空间，返回更新后的配置（含令牌与结伴共享码）。
  static Future<({CloudSyncConfig config, bool isNew})> connectOrLogin({
    required String serverUrl,
    required String accountId,
    required String passphrase,
  }) async {
    final cleanServer = serverUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (cleanServer.isEmpty ||
        (!cleanServer.startsWith('https://') &&
            !cleanServer.startsWith('http://'))) {
      throw const CloudSyncException('请先填写有效的云端服务器地址（以 https:// 开头）');
    }
    final current = await CloudSyncConfigStorage.read();
    final draft = current.copyWith(
      serverUrl: cleanServer,
      accountId: accountId.trim().toLowerCase(),
      passphrase: passphrase,
    );

    final resp = await http
        .post(
          _uri(draft, '/v1/auth/session'),
          headers: const {'Content-Type': 'application/json; charset=utf-8'},
          body: jsonEncode({
            'accountId': draft.accountId,
            'passphrase': draft.passphrase,
            'createIfMissing': true,
          }),
        )
        .timeout(const Duration(seconds: 20));

    final data = _parseJsonOrThrow(resp, fallbackError: '云端空间认证失败');
    final isNew = data['isNew'] == true;
    final resolvedAccountId = (data['accountId'] ?? draft.accountId).toString();
    final switchedServerOrAccount =
        current.accountId != resolvedAccountId ||
        current.effectiveServerUrl != draft.effectiveServerUrl;
    final serverRev = (data['lastRevision'] as num?)?.toInt() ?? 0;
    final needResetCursor =
        isNew || switchedServerOrAccount || serverRev < current.lastRevision;

    if (needResetCursor) {
      await CloudSyncDataCodec.clearBaseline(resolvedAccountId);
    }

    final saved = draft.copyWith(
      accountId: resolvedAccountId,
      token: (data['token'] ?? '').toString(),
      partnerShareCode: (data['partnerShareCode'] ?? '').toString(),
      lastRevision: needResetCursor ? 0 : current.lastRevision,
    );
    await CloudSyncConfigStorage.save(saved);
    return (config: saved, isNew: isNew);
  }

  /// 携带 Bearer Token 发起请求；若遇 401 自动使用已保存口令静默续签一次。
  static Future<Map<String, dynamic>> _authedRequest(
    CloudSyncConfig config, {
    required String method,
    required String path,
    Map<String, String>? query,
    Object? body,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    Future<http.Response> sendWith(CloudSyncConfig c) async {
      final uri = _uri(c, path, query);
      final headers = <String, String>{
        'Authorization': 'Bearer ${c.token}',
        'Content-Type': 'application/json; charset=utf-8',
      };
      final encodedBody = body == null ? null : jsonEncode(body);
      switch (method) {
        case 'GET':
          return http.get(uri, headers: headers).timeout(timeout);
        case 'POST':
          return http
              .post(uri, headers: headers, body: encodedBody)
              .timeout(timeout);
        case 'PUT':
          return http
              .put(uri, headers: headers, body: encodedBody)
              .timeout(timeout);
        case 'DELETE':
          return http.delete(uri, headers: headers).timeout(timeout);
        default:
          throw CloudSyncException('不支持的请求方法: $method');
      }
    }

    var active = config;
    if (!active.isConfigured) {
      throw const CloudSyncException('尚未配置轻数云同步空间，请先登录');
    }
    if (active.token.isEmpty) {
      final refreshed = await connectOrLogin(
        serverUrl: active.effectiveServerUrl,
        accountId: active.accountId,
        passphrase: active.passphrase,
      );
      active = refreshed.config;
    }

    var resp = await sendWith(active);
    if (resp.statusCode == 401) {
      final refreshed = await connectOrLogin(
        serverUrl: active.effectiveServerUrl,
        accountId: active.accountId,
        passphrase: active.passphrase,
      );
      active = refreshed.config;
      resp = await sendWith(active);
    }

    return _parseJsonOrThrow(resp);
  }

  /// 查询云端账号空间状态（记录数、快照数、共享码、最新修订号）。
  static Future<CloudSyncStatusInfo> fetchStatus([CloudSyncConfig? cfg]) async {
    final config = cfg ?? await CloudSyncConfigStorage.read();
    final data = await _authedRequest(
      config,
      method: 'GET',
      path: '/v1/status',
    );
    final info = CloudSyncStatusInfo.fromJson(data);
    if (info.partnerShareCode.isNotEmpty &&
        info.partnerShareCode != config.partnerShareCode) {
      await CloudSyncConfigStorage.save(
        config.copyWith(partnerShareCode: info.partnerShareCode),
      );
    }
    return info;
  }

  /// 核心双向增量同步流水线：
  /// 1. Pull 云端 revision > lastRevision 的全部记录并按基线、当前本地和远端内容进行三方合并
  /// 2. Diff 本地全量记录与同步基线，分批 Push 增量变更到云端
  /// 3. 顺带上传本人今日饮食快照（供结伴秒拉）
  /// 4. 若开启每日自动快照且今天尚未留存，自动生成一份全量压缩快照
  static Future<CloudSyncRunResult> syncNow({
    bool silent = false,
    bool forceFullPush = false,
  }) async {
    if (_restoring) throw const CloudSyncException('正在恢复快照，请稍后同步');
    final running = _inFlightFuture;
    if (running != null) {
      if (!forceFullPush) {
        final result = await running;
        if (!silent && runtimeState.value.lastWasError) {
          throw CloudSyncException(runtimeState.value.lastMessage ?? '同步失败');
        }
        return result;
      }
      try {
        await running;
      } catch (_) {}
      return syncNow(silent: silent, forceFullPush: true);
    }

    final future = _runSyncNow(silent: silent, forceFullPush: forceFullPush);
    _inFlightFuture = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightFuture, future)) {
        _inFlightFuture = null;
      }
    }
  }

  static Future<CloudSyncRunResult> _runSyncNow({
    required bool silent,
    required bool forceFullPush,
  }) async {
    runtimeState.value = CloudSyncRuntimeState(
      syncing: true,
      lastMessage: runtimeState.value.lastMessage,
      lastSyncAt: runtimeState.value.lastSyncAt,
    );

    try {
      var cfg = await CloudSyncConfigStorage.read();
      if (!cfg.isConfigured) {
        throw const CloudSyncException('尚未登录轻数云端空间');
      }

      // Step 1: 分页拉取云端增量
      final pull = await pullPages(
        cfg.lastRevision,
        (cursor) => _authedRequest(
          cfg,
          method: 'GET',
          path: '/v1/sync/pull',
          query: {'since': '$cursor', 'limit': '300'},
        ),
      );
      final pulledAll = pull.records;
      // Step 2: 采集本地全量数据并计算待推送增量
      final localRecords = await CloudSyncDataCodec.collectAllLocalRecords();
      final shouldFullPush =
          forceFullPush ||
          pull.reset ||
          pull.cursor == 0 ||
          (cfg.lastRevision == 0 && pulledAll.isEmpty);
      final pendingChanges = await CloudSyncDataCodec.computePendingChanges(
        accountId: cfg.accountId,
        localRecords: localRecords,
        forceFullPush: shouldFullPush,
      );

      final appliedRemote = await CloudSyncDataCodec.mergeAndApply(
        accountId: cfg.accountId,
        remote: pulledAll,
        local: localRecords,
        pending: pendingChanges,
      );
      // A push revision may include unseen writes from other devices.
      final finalRevision = pull.cursor;
      final pushedApplied = await pushConfirmed(
        changes: pendingChanges,
        send: (chunk) => _authedRequest(
          cfg,
          method: 'POST',
          path: '/v1/sync/push',
          body: {
            'deviceId': cfg.deviceId,
            'changes': chunk.map((c) => c.toJson()).toList(),
          },
          timeout: const Duration(seconds: 45),
        ),
        commit: () => CloudSyncDataCodec.commitBaseline(
          accountId: cfg.accountId,
          localRecords: localRecords,
        ),
      );

      // Step 3: 顺带同步今日饮食快照（静默容错）
      final todaySnap = WebDavSyncService.buildMyCurrentTodaySnapshot();
      if (todaySnap != null) {
        try {
          await uploadTodaySnapshot(todaySnap, configOverride: cfg);
        } catch (_) {}
      }

      // Step 4: 按需自动创建每日全量快照
      var createdAutoSnap = false;
      final now = DateTime.now();
      final todayKey =
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      var nextAutoSnapDay = cfg.lastAutoSnapshotDay;

      if (cfg.autoSnapshotEnabled && cfg.lastAutoSnapshotDay != todayKey) {
        try {
          await createSnapshot(
            label: '每日自动快照 ($todayKey)',
            configOverride: cfg,
          );
          createdAutoSnap = true;
          nextAutoSnapDay = todayKey;
        } catch (_) {}
      }

      // 持久化同步游标与时间
      final active = await CloudSyncConfigStorage.read();
      if (active.accountId != cfg.accountId ||
          active.effectiveServerUrl != cfg.effectiveServerUrl) {
        throw const CloudSyncException('云端空间已切换，未更新同步游标');
      }
      cfg = active.copyWith(
        lastRevision: finalRevision,
        lastSyncIso: now.toIso8601String(),
        lastAutoSnapshotDay: nextAutoSnapDay,
      );
      await CloudSyncConfigStorage.save(cfg);

      final msg =
          '双向同步完成：拉取合并 $appliedRemote 条 · 上传 $pushedApplied 条（版本 r$finalRevision）';
      runtimeState.value = CloudSyncRuntimeState(
        syncing: false,
        lastMessage: msg,
        lastWasError: false,
        lastSyncAt: now,
      );

      return CloudSyncRunResult(
        pulledCount: appliedRemote,
        pushedCount: pushedApplied,
        skippedCount: 0,
        revision: finalRevision,
        createdAutoSnapshot: createdAutoSnap,
      );
    } catch (e) {
      runtimeState.value = CloudSyncRuntimeState(
        syncing: false,
        lastMessage: e.toString(),
        lastWasError: true,
        lastSyncAt: runtimeState.value.lastSyncAt,
      );
      if (!silent) rethrow;
      return const CloudSyncRunResult(
        pulledCount: 0,
        pushedCount: 0,
        skippedCount: 0,
        revision: 0,
        createdAutoSnapshot: false,
      );
    }
  }

  /// 创建并上传一份全量压缩快照到云端（含全部 13 类数据）。
  static Future<CloudSnapshotMeta> createSnapshot({
    String label = '手动全量快照',
    CloudSyncConfig? configOverride,
  }) async {
    final cfg = configOverride ?? await CloudSyncConfigStorage.read();
    final appVersion = await AppUpdateService.getCurrentVersionLabel();
    final zipBytes = await CloudSyncDataCodec.buildFullSnapshotZipBytes(
      appVersion: appVersion,
      deviceId: cfg.deviceId,
    );
    final data = await _authedRequest(
      cfg,
      method: 'POST',
      path: '/v1/snapshots',
      body: {
        'label': label,
        'appVersion': appVersion,
        'deviceId': cfg.deviceId,
        'sizeBytes': zipBytes.length,
        'payloadB64': base64Encode(zipBytes),
      },
      timeout: const Duration(seconds: 60),
    );
    return CloudSnapshotMeta(
      id: (data['id'] ?? '').toString(),
      label: (data['label'] ?? label).toString(),
      appVersion: appVersion,
      deviceId: cfg.deviceId,
      sizeBytes: (data['sizeBytes'] as num?)?.toInt() ?? zipBytes.length,
      createdAt:
          (data['createdAt'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// 获取云端历史全量快照列表（最多最近 10 份）。
  static Future<List<CloudSnapshotMeta>> listSnapshots([
    CloudSyncConfig? configOverride,
  ]) async {
    final cfg = configOverride ?? await CloudSyncConfigStorage.read();
    final data = await _authedRequest(
      cfg,
      method: 'GET',
      path: '/v1/snapshots',
    );
    final list = data['snapshots'];
    if (list is! List) return const [];
    return list
        .whereType<Map<String, dynamic>>()
        .map(CloudSnapshotMeta.fromJson)
        .toList();
  }

  /// 下载指定全量快照并完整恢复到本地。
  static Future<int> restoreSnapshot(
    String snapshotId, {
    CloudSyncConfig? configOverride,
  }) async {
    if (_restoring || _inFlightFuture != null) {
      throw const CloudSyncException('同步或恢复正在进行，请稍后重试');
    }
    _restoring = true;
    try {
      final cfg = configOverride ?? await CloudSyncConfigStorage.read();
      final data = await _authedRequest(
        cfg,
        method: 'GET',
        path: '/v1/snapshots/${Uri.encodeComponent(snapshotId)}',
        timeout: const Duration(seconds: 60),
      );
      final payloadB64 = (data['payloadB64'] ?? '').toString();
      if (payloadB64.isEmpty) {
        throw const CloudSyncException('云端快照内容为空');
      }
      final zipBytes = base64Decode(payloadB64);
      return await CloudSyncDataCodec.restoreFullSnapshotZipBytes(
        accountId: cfg.accountId,
        zipBytes: zipBytes,
      );
    } finally {
      _restoring = false;
    }
  }

  /// 删除指定云端快照。
  static Future<void> deleteSnapshot(
    String snapshotId, {
    CloudSyncConfig? configOverride,
  }) async {
    final cfg = configOverride ?? await CloudSyncConfigStorage.read();
    await _authedRequest(
      cfg,
      method: 'DELETE',
      path: '/v1/snapshots/${Uri.encodeComponent(snapshotId)}',
    );
  }

  /// 上传本人的今日饮食快照（供结伴对象秒拉分析）。
  static Future<void> uploadTodaySnapshot(
    DailyDietSnapshot snapshot, {
    CloudSyncConfig? configOverride,
  }) async {
    final cfg = configOverride ?? await CloudSyncConfigStorage.read();
    final profileMeta = await LocalAvatarStore.instance.load();
    final displayName = (profileMeta.nickname?.trim().isNotEmpty ?? false)
        ? profileMeta.nickname!.trim()
        : cfg.accountId;
    final now = DateTime.now();
    final dateKey =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

    final syncPayload = await snapshot.toSyncJsonWithMicronutrients(
      ownerDisplayName: displayName,
    );

    await _authedRequest(
      cfg,
      method: 'PUT',
      path: '/v1/partner/today',
      body: {
        'displayName': displayName,
        'dateKey': dateKey,
        'payload': syncPayload,
      },
    );
  }

  /// 拉取结伴对象在轻数云端空间的今日饮食快照。
  static Future<DailyDietSnapshot> fetchPartnerTodaySnapshot([
    CloudSyncConfig? configOverride,
  ]) async {
    final cfg = configOverride ?? await CloudSyncConfigStorage.read();
    if (!cfg.hasPartner) {
      throw const CloudSyncException('请先在「轻数云同步」中填写结伴对象的空间名与共享码');
    }
    final data = await _authedRequest(
      cfg,
      method: 'GET',
      path: '/v1/partner/today',
      query: {
        'account': cfg.partnerAccountId.trim().toLowerCase(),
        'code': cfg.partnerCode.trim().toUpperCase(),
      },
    );
    final payload = data['payload'];
    if (payload is! Map<String, dynamic>) {
      throw const CloudSyncException('结伴对象今日饮食数据格式异常');
    }
    return DailyDietSnapshot.fromSyncJson(payload);
  }

  /// 重置本人的 6 位结伴共享码。
  static Future<String> rotateShareCode() async {
    final cfg = await CloudSyncConfigStorage.read();
    final data = await _authedRequest(
      cfg,
      method: 'POST',
      path: '/v1/partner/rotate-code',
    );
    final newCode = (data['partnerShareCode'] ?? '').toString();
    if (newCode.isNotEmpty) {
      await CloudSyncConfigStorage.save(
        cfg.copyWith(partnerShareCode: newCode),
      );
    }
    return newCode;
  }
}

/// 生命周期自动增量同步调度器：
/// - 启动后延迟 2 秒静默执行一次双向增量同步
/// - 切回前台且距上次同步 >= 60 秒时自动拉取合并
/// - 切入后台且距上次同步 >= 20 秒时静默推送增量与今日快照
class CloudSyncAutoCoordinator with WidgetsBindingObserver {
  CloudSyncAutoCoordinator._();
  static final CloudSyncAutoCoordinator instance = CloudSyncAutoCoordinator._();

  bool _started = false;
  DateTime? _lastTriggerAt;

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    Future<void>.delayed(const Duration(seconds: 2), () {
      _maybeAutoSync(minInterval: Duration.zero);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _maybeAutoSync(minInterval: const Duration(seconds: 60));
    } else if (state == AppLifecycleState.paused) {
      _maybeAutoSync(minInterval: const Duration(seconds: 20));
    }
  }

  Future<void> _maybeAutoSync({required Duration minInterval}) async {
    final now = DateTime.now();
    if (_lastTriggerAt != null &&
        now.difference(_lastTriggerAt!) < minInterval) {
      return;
    }
    final cfg = await CloudSyncConfigStorage.read();
    if (!cfg.isConfigured || !cfg.autoSyncEnabled) return;
    _lastTriggerAt = now;
    unawaited(CloudSyncService.syncNow(silent: true));
  }
}
