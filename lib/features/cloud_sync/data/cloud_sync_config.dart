import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

/// 轻数云端同步（Cloudflare Workers + D1）配置模型。
/// 敏感凭据（服务器地址、同步口令、会话 Token、结伴共享码）均加密保存在系统安全存储中。
class CloudSyncConfig {
  final String serverUrl;
  final String accountId;
  final String passphrase;
  final String token;
  final String deviceId;
  final String partnerShareCode;

  final String partnerAccountId;
  final String partnerCode;
  final String partnerDisplayName;

  final bool autoSyncEnabled;
  final bool autoSnapshotEnabled;
  final int lastRevision;
  final String? lastSyncIso;
  final String? lastAutoSnapshotDay;

  const CloudSyncConfig({
    this.serverUrl = '',
    this.accountId = '',
    this.passphrase = '',
    this.token = '',
    this.deviceId = '',
    this.partnerShareCode = '',
    this.partnerAccountId = '',
    this.partnerCode = '',
    this.partnerDisplayName = '对象',
    this.autoSyncEnabled = true,
    this.autoSnapshotEnabled = true,
    this.lastRevision = 0,
    this.lastSyncIso,
    this.lastAutoSnapshotDay,
  });

  String get effectiveServerUrl =>
      serverUrl.trim().replaceAll(RegExp(r'/+$'), '');

  bool get isConfigured =>
      effectiveServerUrl.isNotEmpty &&
      accountId.trim().isNotEmpty &&
      passphrase.isNotEmpty;

  bool get isAuthenticated => isConfigured && token.isNotEmpty;

  bool get hasPartner =>
      isConfigured &&
      partnerAccountId.trim().isNotEmpty &&
      partnerCode.trim().isNotEmpty;

  String get effectivePartnerLabel => partnerDisplayName.trim().isNotEmpty
      ? partnerDisplayName.trim()
      : (partnerAccountId.trim().isNotEmpty ? partnerAccountId.trim() : '对象');

  CloudSyncConfig copyWith({
    String? serverUrl,
    String? accountId,
    String? passphrase,
    String? token,
    String? deviceId,
    String? partnerShareCode,
    String? partnerAccountId,
    String? partnerCode,
    String? partnerDisplayName,
    bool? autoSyncEnabled,
    bool? autoSnapshotEnabled,
    int? lastRevision,
    String? lastSyncIso,
    bool clearLastSyncIso = false,
    String? lastAutoSnapshotDay,
  }) {
    return CloudSyncConfig(
      serverUrl: serverUrl ?? this.serverUrl,
      accountId: accountId ?? this.accountId,
      passphrase: passphrase ?? this.passphrase,
      token: token ?? this.token,
      deviceId: deviceId ?? this.deviceId,
      partnerShareCode: partnerShareCode ?? this.partnerShareCode,
      partnerAccountId: partnerAccountId ?? this.partnerAccountId,
      partnerCode: partnerCode ?? this.partnerCode,
      partnerDisplayName: partnerDisplayName ?? this.partnerDisplayName,
      autoSyncEnabled: autoSyncEnabled ?? this.autoSyncEnabled,
      autoSnapshotEnabled: autoSnapshotEnabled ?? this.autoSnapshotEnabled,
      lastRevision: lastRevision ?? this.lastRevision,
      lastSyncIso: clearLastSyncIso ? null : (lastSyncIso ?? this.lastSyncIso),
      lastAutoSnapshotDay: lastAutoSnapshotDay ?? this.lastAutoSnapshotDay,
    );
  }

  Map<String, dynamic> toJson() => {
        'serverUrl': serverUrl,
        'accountId': accountId,
        'passphrase': passphrase,
        'token': token,
        'deviceId': deviceId,
        'partnerShareCode': partnerShareCode,
        'partnerAccountId': partnerAccountId,
        'partnerCode': partnerCode,
        'partnerDisplayName': partnerDisplayName,
        'autoSyncEnabled': autoSyncEnabled,
        'autoSnapshotEnabled': autoSnapshotEnabled,
        'lastRevision': lastRevision,
        'lastSyncIso': lastSyncIso,
        'lastAutoSnapshotDay': lastAutoSnapshotDay,
      };

  factory CloudSyncConfig.fromJson(Map<String, dynamic> map) => CloudSyncConfig(
        serverUrl: (map['serverUrl'] ?? '').toString(),
        accountId: (map['accountId'] ?? '').toString(),
        passphrase: (map['passphrase'] ?? '').toString(),
        token: (map['token'] ?? '').toString(),
        deviceId: (map['deviceId'] ?? '').toString(),
        partnerShareCode: (map['partnerShareCode'] ?? '').toString(),
        partnerAccountId: (map['partnerAccountId'] ?? '').toString(),
        partnerCode: (map['partnerCode'] ?? '').toString(),
        partnerDisplayName: (map['partnerDisplayName'] ?? '对象').toString(),
        autoSyncEnabled: map['autoSyncEnabled'] != false,
        autoSnapshotEnabled: map['autoSnapshotEnabled'] != false,
        lastRevision: (map['lastRevision'] as num?)?.toInt() ?? 0,
        lastSyncIso: map['lastSyncIso']?.toString(),
        lastAutoSnapshotDay: map['lastAutoSnapshotDay']?.toString(),
      );
}

class CloudSyncConfigStorage {
  static const _storageKey = 'qingshu_cloud_sync_config_v1';
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(),
  );

  static Future<CloudSyncConfig> read() async {
    try {
      final raw = await _storage.read(key: _storageKey);
      CloudSyncConfig cfg;
      if (raw == null || raw.isEmpty) {
        cfg = const CloudSyncConfig();
      } else {
        final decoded = jsonDecode(raw);
        cfg = decoded is Map<String, dynamic>
            ? CloudSyncConfig.fromJson(decoded)
            : const CloudSyncConfig();
      }
      if (cfg.deviceId.isEmpty) {
        cfg = cfg.copyWith(deviceId: const Uuid().v4());
        await save(cfg);
      }
      return cfg;
    } catch (_) {
      return CloudSyncConfig(deviceId: const Uuid().v4());
    }
  }

  static Future<void> save(CloudSyncConfig config) async {
    final withDevice = config.deviceId.isEmpty
        ? config.copyWith(deviceId: const Uuid().v4())
        : config;
    await _storage.write(
      key: _storageKey,
      value: jsonEncode(withDevice.toJson()),
    );
  }

  static Future<void> clearAuth() async {
    final cur = await read();
    await save(
      cur.copyWith(
        accountId: '',
        passphrase: '',
        token: '',
        partnerShareCode: '',
        lastRevision: 0,
        clearLastSyncIso: true,
      ),
    );
  }
}
