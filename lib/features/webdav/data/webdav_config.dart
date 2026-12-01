import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// WebDAV 云备份与结伴饮食共享配置（敏感凭据全程保存在系统安全存储中）。
class WebDavConfig {
  final String serverUrl;
  final String username;
  final String password;
  final String rootFolder;

  /// 本人在 WebDAV 目录下的账户标识名（用于区分两个人，留空默认取 username）。
  final String myAccountName;

  /// 结伴对象在 WebDAV 目录下的账户标识名（选填）。
  final String partnerAccountName;

  /// 结伴对象展示昵称（如「对象」「宝宝」）。
  final String partnerDisplayName;

  /// 可选：若结伴对象使用独立 WebDAV 账号/密码，可单独填写；留空则复用主连接凭据。
  final String partnerUsername;
  final String partnerPassword;

  /// 最近一次备份或同步的 ISO 时间戳。
  final String? lastSyncIso;

  const WebDavConfig({
    this.serverUrl = '',
    this.username = '',
    this.password = '',
    this.rootFolder = 'QingShu',
    this.myAccountName = '',
    this.partnerAccountName = '',
    this.partnerDisplayName = '对象',
    this.partnerUsername = '',
    this.partnerPassword = '',
    this.lastSyncIso,
  });

  bool get isConfigured =>
      serverUrl.trim().isNotEmpty &&
      username.trim().isNotEmpty &&
      password.isNotEmpty;

  bool get hasPartner =>
      isConfigured && partnerAccountName.trim().isNotEmpty;

  String get effectiveMyAccount {
    final custom = _sanitizeSegment(myAccountName);
    if (custom.isNotEmpty) return custom;
    final fromUser = _sanitizeSegment(username);
    return fromUser.isNotEmpty ? fromUser : 'me';
  }

  String get effectivePartnerAccount => _sanitizeSegment(partnerAccountName);

  String get effectivePartnerLabel => partnerDisplayName.trim().isNotEmpty
      ? partnerDisplayName.trim()
      : (effectivePartnerAccount.isNotEmpty ? effectivePartnerAccount : '对象');

  String get effectiveRootFolder {
    final cleaned = _sanitizeSegment(rootFolder);
    return cleaned.isNotEmpty ? cleaned : 'QingShu';
  }

  String get effectivePartnerAuthUser =>
      partnerUsername.trim().isNotEmpty ? partnerUsername.trim() : username.trim();

  String get effectivePartnerAuthPassword =>
      partnerPassword.isNotEmpty ? partnerPassword : password;

  static String _sanitizeSegment(String raw) {
    return raw
        .trim()
        .replaceAll(RegExp(r'[/\\:?*"<>|\s]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
  }

  WebDavConfig copyWith({
    String? serverUrl,
    String? username,
    String? password,
    String? rootFolder,
    String? myAccountName,
    String? partnerAccountName,
    String? partnerDisplayName,
    String? partnerUsername,
    String? partnerPassword,
    String? lastSyncIso,
  }) {
    return WebDavConfig(
      serverUrl: serverUrl ?? this.serverUrl,
      username: username ?? this.username,
      password: password ?? this.password,
      rootFolder: rootFolder ?? this.rootFolder,
      myAccountName: myAccountName ?? this.myAccountName,
      partnerAccountName: partnerAccountName ?? this.partnerAccountName,
      partnerDisplayName: partnerDisplayName ?? this.partnerDisplayName,
      partnerUsername: partnerUsername ?? this.partnerUsername,
      partnerPassword: partnerPassword ?? this.partnerPassword,
      lastSyncIso: lastSyncIso ?? this.lastSyncIso,
    );
  }

  Map<String, dynamic> toJson() => {
        'serverUrl': serverUrl,
        'username': username,
        'password': password,
        'rootFolder': rootFolder,
        'myAccountName': myAccountName,
        'partnerAccountName': partnerAccountName,
        'partnerDisplayName': partnerDisplayName,
        'partnerUsername': partnerUsername,
        'partnerPassword': partnerPassword,
        'lastSyncIso': lastSyncIso,
      };

  factory WebDavConfig.fromJson(Map<String, dynamic> map) => WebDavConfig(
        serverUrl: (map['serverUrl'] ?? '').toString(),
        username: (map['username'] ?? '').toString(),
        password: (map['password'] ?? '').toString(),
        rootFolder: (map['rootFolder'] ?? 'QingShu').toString(),
        myAccountName: (map['myAccountName'] ?? '').toString(),
        partnerAccountName: (map['partnerAccountName'] ?? '').toString(),
        partnerDisplayName: (map['partnerDisplayName'] ?? '对象').toString(),
        partnerUsername: (map['partnerUsername'] ?? '').toString(),
        partnerPassword: (map['partnerPassword'] ?? '').toString(),
        lastSyncIso: map['lastSyncIso']?.toString(),
      );
}

class WebDavConfigStorage {
  static const _storageKey = 'qingshu_webdav_config_v1';
  static const _secureStorage = FlutterSecureStorage();

  static Future<WebDavConfig> read() async {
    try {
      final raw = await _secureStorage.read(key: _storageKey);
      if (raw == null || raw.trim().isEmpty) return const WebDavConfig();
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return WebDavConfig.fromJson(decoded);
      }
      return const WebDavConfig();
    } catch (_) {
      return const WebDavConfig();
    }
  }

  static Future<void> save(WebDavConfig config) async {
    await _secureStorage.write(
      key: _storageKey,
      value: jsonEncode(config.toJson()),
    );
  }

  static Future<void> clear() async {
    await _secureStorage.delete(key: _storageKey);
  }
}
