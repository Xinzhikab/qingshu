import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:opennutritracker/core/utils/local_avatar_store.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/reload_diary_and_trends.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';
import 'package:opennutritracker/features/home/data/daily_diet_analysis_service.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/profile/presentation/bloc/profile_bloc.dart';
import 'package:opennutritracker/features/settings/domain/usecase/export_data_usecase.dart';
import 'package:opennutritracker/features/settings/domain/usecase/import_data_usecase.dart';
import 'package:opennutritracker/features/supplies/data/supplies_repository.dart';
import 'package:opennutritracker/features/supplies/domain/supply_item.dart';
import 'package:opennutritracker/features/webdav/data/webdav_config.dart';

class WebDavException implements Exception {
  final String message;
  const WebDavException(this.message);
  @override
  String toString() => message;
}

/// 纯本地直连标准 WebDAV（坚果云 / Nextcloud / Alist / NAS）的备份与结伴同步服务。
///
/// 目录结构：
/// `<serverUrl>/<rootFolder>/<accountName>/backup_latest.zip`
/// `<serverUrl>/<rootFolder>/<accountName>/today_snapshot.json`
class WebDavSyncService {
  static const _backupFileName = 'backup_latest.zip';
  static const _todaySnapshotFileName = 'today_snapshot.json';
  static const _customFoodBackupEntry = 'qingshu_custom_foods.json';
  static const _suppliesBackupEntry = 'qingshu_supplies.json';

  static String _basicAuth(String user, String pass) {
    final token = base64Encode(utf8.encode('$user:$pass'));
    return 'Basic $token';
  }

  static Uri _joinUrl(String baseUrl, List<String> segments, {bool trailingSlash = false}) {
    final cleanBase = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final encoded = segments.map(Uri.encodeComponent).join('/');
    final suffix = trailingSlash ? '/' : '';
    return Uri.parse('$cleanBase/$encoded$suffix');
  }

  static Future<void> _ensureCollection(
    Uri dirUri,
    String authHeader,
  ) async {
    final req = http.Request('MKCOL', dirUri);
    req.headers['Authorization'] = authHeader;
    final streamed = await req.send().timeout(const Duration(seconds: 20));
    final code = streamed.statusCode;
    // 201 Created, 405 Method Not Allowed (已存在), 301/200/204 均视为目录可用
    if (code == 201 || code == 405 || code == 200 || code == 204 || code == 301) {
      return;
    }
    if (code == 401 || code == 403) {
      throw const WebDavException('WebDAV 认证失败，请检查账号和应用密码是否正确');
    }
    throw WebDavException('无法创建同步目录（HTTP $code），请检查服务器地址权限');
  }

  static Future<void> _ensureAccountFolder(
    WebDavConfig config,
    String accountSegment,
  ) async {
    final auth = _basicAuth(config.username.trim(), config.password);
    final rootUri = _joinUrl(
      config.serverUrl,
      [config.effectiveRootFolder],
      trailingSlash: true,
    );
    await _ensureCollection(rootUri, auth);

    final accountUri = _joinUrl(
      config.serverUrl,
      [config.effectiveRootFolder, accountSegment],
      trailingSlash: true,
    );
    await _ensureCollection(accountUri, auth);
  }

  /// 测试连接并初始化个人目录。
  static Future<String> testConnection(WebDavConfig config) async {
    if (!config.isConfigured) {
      throw const WebDavException('请先填写服务器地址、账号与密码');
    }
    await _ensureAccountFolder(config, config.effectiveMyAccount);
    return '连接成功！已就绪目录 /${config.effectiveRootFolder}/${config.effectiveMyAccount}/';
  }

  /// 从当前 HomeBloc 状态直接构造本人的今日饮食快照。
  static DailyDietSnapshot? buildMyCurrentTodaySnapshot() {
    final state = locator<HomeBloc>().state;
    if (state is! HomeLoadedState) return null;
    return DailyDietSnapshot(
      totalKcalDaily: state.totalKcalDaily,
      totalKcalLeft: state.totalKcalLeft,
      totalKcalSupplied: state.totalKcalSupplied,
      totalKcalBurned: state.totalKcalBurned,
      carbsIntake: state.totalCarbsIntake,
      carbsGoal: state.totalCarbsGoal,
      fatIntake: state.totalFatsIntake,
      fatGoal: state.totalFatsGoal,
      proteinIntake: state.totalProteinsIntake,
      proteinGoal: state.totalProteinsGoal,
      waterMlToday: state.waterMlToday,
      waterGoalMl: state.waterGoalMl,
      breakfast: state.breakfastIntakeList,
      lunch: state.lunchIntakeList,
      dinner: state.dinnerIntakeList,
      snack: state.snackIntakeList,
      activities: state.userActivityList,
    );
  }

  /// 仅上传「今日饮食快照」（约 2KB，供结伴对象秒拉分析）。
  static Future<void> uploadTodaySnapshot(
    WebDavConfig config,
    DailyDietSnapshot snapshot,
  ) async {
    if (!config.isConfigured) {
      throw const WebDavException('尚未配置 WebDAV，请先前往设置填写');
    }
    final myAccount = config.effectiveMyAccount;
    await _ensureAccountFolder(config, myAccount);

    final profileMeta = await LocalAvatarStore.instance.load();
    final displayName = (profileMeta.nickname?.trim().isNotEmpty ?? false)
        ? profileMeta.nickname!.trim()
        : myAccount;

    final payload = utf8.encode(
      jsonEncode(snapshot.toSyncJson(ownerDisplayName: displayName)),
    );
    final fileUri = _joinUrl(
      config.serverUrl,
      [config.effectiveRootFolder, myAccount, _todaySnapshotFileName],
    );
    final resp = await http
        .put(
          fileUri,
          headers: {
            'Authorization': _basicAuth(config.username.trim(), config.password),
            'Content-Type': 'application/json; charset=utf-8',
          },
          body: payload,
        )
        .timeout(const Duration(seconds: 25));

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw WebDavException('上传今日快照失败（HTTP ${resp.statusCode}）');
    }

    await WebDavConfigStorage.save(
      config.copyWith(lastSyncIso: DateTime.now().toIso8601String()),
    );
  }

  /// 一键完整备份到 WebDAV（包含全量饮食/运动/体重/食谱/目标 + 自建食物库 + 日用库存 + 今日快照）。
  static Future<int> backupAll(
    WebDavConfig config, {
    DailyDietSnapshot? todaySnapshot,
  }) async {
    if (!config.isConfigured) {
      throw const WebDavException('请先配置 WebDAV 服务器与账号密码');
    }
    final myAccount = config.effectiveMyAccount;
    await _ensureAccountFolder(config, myAccount);

    final exportUsecase = locator<ExportDataUsecase>();
    final archive = await exportUsecase.assembleArchive(
      format: ExportFormat.json,
      userActivityJsonFileName: 'user_activity.json',
      userIntakeJsonFileName: 'user_intake.json',
      trackedDayJsonFileName: 'user_tracked_day.json',
      recipeJsonFileName: 'user_recipes.json',
      weightLogJsonFileName: 'user_weight_log.json',
      customActivityTemplateJsonFileName: 'user_custom_activity_templates.json',
    );

    // 附带自建食物库与收藏
    final customFoods = await CnFoodDataSource.instance.getCustomFoods();
    final favIds = await CnFoodDataSource.instance.getFavoriteIds();
    final customFoodBytes = utf8.encode(
      jsonEncode({
        'foods': customFoods.map((f) => f.toMap()).toList(),
        'favorites': favIds.toList(),
      }),
    );
    archive.addFile(
      ArchiveFile(_customFoodBackupEntry, customFoodBytes.length, customFoodBytes),
    );

    // 附带日用消耗品库存
    final supplies = await SuppliesRepository().loadAll();
    final suppliesBytes = utf8.encode(
      jsonEncode(supplies.map((s) => s.toJson()).toList()),
    );
    archive.addFile(
      ArchiveFile(_suppliesBackupEntry, suppliesBytes.length, suppliesBytes),
    );

    final zipBytes = ZipEncoder().encode(archive);
    if (zipBytes.isEmpty) {
      throw const WebDavException('生成备份压缩包失败');
    }

    final backupUri = _joinUrl(
      config.serverUrl,
      [config.effectiveRootFolder, myAccount, _backupFileName],
    );
    final resp = await http
        .put(
          backupUri,
          headers: {
            'Authorization': _basicAuth(config.username.trim(), config.password),
            'Content-Type': 'application/zip',
          },
          body: Uint8List.fromList(zipBytes),
        )
        .timeout(const Duration(seconds: 60));

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw WebDavException('上传备份包失败（HTTP ${resp.statusCode}）');
    }

    final snap = todaySnapshot ?? buildMyCurrentTodaySnapshot();
    if (snap != null) {
      await uploadTodaySnapshot(config, snap);
    } else {
      await WebDavConfigStorage.save(
        config.copyWith(lastSyncIso: DateTime.now().toIso8601String()),
      );
    }
    return zipBytes.length;
  }

  /// 从 WebDAV 下载本人最新备份包并恢复到本地。
  static Future<void> restoreAll(WebDavConfig config) async {
    if (!config.isConfigured) {
      throw const WebDavException('请先配置 WebDAV 服务器与账号密码');
    }
    final myAccount = config.effectiveMyAccount;
    final backupUri = _joinUrl(
      config.serverUrl,
      [config.effectiveRootFolder, myAccount, _backupFileName],
    );
    final resp = await http
        .get(
          backupUri,
          headers: {
            'Authorization': _basicAuth(config.username.trim(), config.password),
          },
        )
        .timeout(const Duration(seconds: 60));

    if (resp.statusCode == 404) {
      throw WebDavException(
        '云端尚未找到 /$myAccount/$_backupFileName 备份文件，请先执行一次备份',
      );
    }
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw WebDavException('下载云端备份失败（HTTP ${resp.statusCode}）');
    }

    final zipBytes = resp.bodyBytes;
    final importUsecase = locator<ImportDataUsecase>();
    await importUsecase.importFromZipBytes(zipBytes);

    // 同步恢复自建食物库与日用库存（如备份包中包含）
    final archive = ZipDecoder().decodeBytes(zipBytes);
    final customFile = archive.findFile(_customFoodBackupEntry);
    if (customFile != null) {
      final decoded = jsonDecode(utf8.decode(customFile.content as List<int>));
      if (decoded is Map<String, dynamic>) {
        final foods = decoded['foods'];
        if (foods is List) {
          for (final raw in foods) {
            if (raw is Map<String, dynamic>) {
              final item = FoodLibraryItem.fromCustomMap(raw);
              if (item.id.isNotEmpty && item.name.isNotEmpty) {
                await CnFoodDataSource.instance.upsertCustomFood(item);
              }
            }
          }
        }
      }
    }

    final suppliesFile = archive.findFile(_suppliesBackupEntry);
    if (suppliesFile != null) {
      final decoded = jsonDecode(utf8.decode(suppliesFile.content as List<int>));
      if (decoded is List) {
        final repo = SuppliesRepository();
        for (final raw in decoded) {
          if (raw is String && raw.isNotEmpty) {
            await repo.upsert(SupplyItem.fromJson(raw));
          }
        }
      }
    }

    locator<HomeBloc>().add(const LoadItemsEvent());
    locator<ProfileBloc>().add(LoadProfileEvent());
    reloadDiaryAndTrends();
  }

  /// 拉取结伴对象在 WebDAV 上的今日饮食快照（按对方账户名目录区分）。
  static Future<DailyDietSnapshot> fetchPartnerTodaySnapshot(
    WebDavConfig config,
  ) async {
    if (!config.hasPartner) {
      throw const WebDavException('尚未填写结伴对象的账户名，请先在「WebDAV 同步与结伴」中配置');
    }
    final partnerAccount = config.effectivePartnerAccount;
    final snapUri = _joinUrl(
      config.serverUrl,
      [config.effectiveRootFolder, partnerAccount, _todaySnapshotFileName],
    );
    final resp = await http
        .get(
          snapUri,
          headers: {
            'Authorization': _basicAuth(
              config.effectivePartnerAuthUser,
              config.effectivePartnerAuthPassword,
            ),
          },
        )
        .timeout(const Duration(seconds: 25));

    if (resp.statusCode == 404) {
      throw WebDavException(
        '还没找到「${config.effectivePartnerLabel}」（/$partnerAccount）的今日数据，请让 TA 点一次「同步今日」或「立即备份」',
      );
    }
    if (resp.statusCode == 401 || resp.statusCode == 403) {
      throw const WebDavException('读取结伴对象数据鉴权失败，请检查账号密码配置');
    }
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw WebDavException('拉取结伴对象数据失败（HTTP ${resp.statusCode}）');
    }

    final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
    if (decoded is! Map<String, dynamic>) {
      throw const WebDavException('结伴对象的今日数据格式异常');
    }
    return DailyDietSnapshot.fromSyncJson(decoded);
  }
}
