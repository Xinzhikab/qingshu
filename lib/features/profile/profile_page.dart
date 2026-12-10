import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:image_picker/image_picker.dart';
import 'package:opennutritracker/core/domain/entity/body_weight_unit_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_bmi_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_gender_entity.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/presentation/widgets/section_group.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/ai_credential_storage.dart';
import 'package:opennutritracker/core/utils/local_avatar_store.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/features/food_library/presentation/food_library_page.dart';
import 'package:opennutritracker/features/profile/presentation/bloc/profile_bloc.dart';
import 'package:opennutritracker/features/profile/presentation/screens/personal_info_page.dart';
import 'package:opennutritracker/features/settings/presentation/screens/clean_settings_screen.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/activity_credit_sheet.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/ai_assist_dialog.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/calorie_budget_sheet.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/macro_plan_sheet.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/water_goal_sheet.dart';
import 'package:opennutritracker/features/webdav/presentation/webdav_sync_page.dart';

/// 免费本土化、零重复、MD3 × iOS 分组风格「我的」页：
/// 1. 顶部个人档案大卡（点击进独立「个人资料」二级页，彻底移除零散重复行）
/// 2. 中间双栏主功能卡：AI 识餐引擎（DeepSeek） + 我的食物库
/// 3. 目标与计划（4 行） / 工具与记录（3 行） / 系统设置（1 行进独立设置页）
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  static const double _fabClearance = 116;

  late ProfileBloc _profileBloc;
  LocalProfileMeta _profileMeta = const LocalProfileMeta();

  @override
  void initState() {
    _profileBloc = locator<ProfileBloc>();
    _loadProfileMeta();
    super.initState();
  }

  Future<void> _loadProfileMeta() async {
    final meta = await LocalAvatarStore.instance.load();
    if (mounted) setState(() => _profileMeta = meta);
  }

  Future<void> _openAvatarAndNameSheet() async {
    HapticFeedback.lightImpact();
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('从相册选择头像'),
              onTap: () async {
                Navigator.of(ctx).pop();
                final picked = await ImagePicker().pickImage(
                  source: ImageSource.gallery,
                  maxWidth: 512,
                  imageQuality: 88,
                );
                if (picked != null) {
                  await LocalAvatarStore.instance
                      .saveAvatarFromFile(File(picked.path));
                  await _loadProfileMeta();
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('拍照更换头像'),
              onTap: () async {
                Navigator.of(ctx).pop();
                final picked = await ImagePicker().pickImage(
                  source: ImageSource.camera,
                  maxWidth: 512,
                  imageQuality: 88,
                );
                if (picked != null) {
                  await LocalAvatarStore.instance
                      .saveAvatarFromFile(File(picked.path));
                  await _loadProfileMeta();
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.badge_outlined),
              title: const Text('修改昵称'),
              onTap: () async {
                Navigator.of(ctx).pop();
                final ctrl =
                    TextEditingController(text: _profileMeta.nickname ?? '');
                final saved = await showDialog<String>(
                  context: context,
                  builder: (dCtx) => AlertDialog(
                    title: const Text('修改昵称'),
                    content: TextField(
                      controller: ctrl,
                      autofocus: true,
                      decoration: const InputDecoration(hintText: '输入你的昵称'),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(dCtx).pop(),
                        child: const Text('取消'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.of(dCtx).pop(ctrl.text),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(88, 42),
                        ),
                        child: const Text('保存'),
                      ),
                    ],
                  ),
                );
                ctrl.dispose();
                if (saved != null) {
                  await LocalAvatarStore.instance.saveNickname(saved);
                  await _loadProfileMeta();
                }
              },
            ),
            if (_profileMeta.avatarPath != null)
              ListTile(
                leading: Icon(
                  Icons.restore_rounded,
                  color: Theme.of(context).colorScheme.error,
                ),
                title: Text(
                  '恢复默认头像',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await LocalAvatarStore.instance.clearAvatar();
                  await _loadProfileMeta();
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ProfileBloc, ProfileState>(
      bloc: _profileBloc,
      builder: (context, state) {
        if (state is ProfileInitial) {
          _profileBloc.add(LoadProfileEvent());
          return const Center(child: CircularProgressIndicator());
        }
        if (state is ProfileLoadedState) {
          return _buildLoaded(
            context,
            state.userBMI,
            state.userEntity,
            state.bodyWeightUnit,
            state.effectiveWaterGoalMl,
          );
        }
        return const Center(child: CircularProgressIndicator());
      },
    );
  }

  Widget _buildLoaded(
    BuildContext context,
    UserBMIEntity userBMI,
    UserEntity user,
    BodyWeightUnit bodyWeightUnit,
    int effectiveWaterGoalMl,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final scheme = Theme.of(context).colorScheme;

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        Dimens.spacing16,
        Dimens.spacing12,
        Dimens.spacing16,
        _fabClearance,
      ),
      children: [
        // 1. 唯一个人档案大卡（点头像换相册头像/昵称，点右侧进独立「个人资料」二级页）
        _ProfileHeroCard(
          user: user,
          userBMI: userBMI,
          palette: palette,
          avatarPath: _profileMeta.avatarPath,
          nickname: _profileMeta.nickname,
          onTapAvatar: _openAvatarAndNameSheet,
          onTapProfile: () {
            HapticFeedback.lightImpact();
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const PersonalInfoPage(),
              ),
            );
          },
        ),
        const SizedBox(height: Dimens.spacing12),

        // 2. 双栏快捷功能卡：AI 识餐引擎 + 我的食物库
        _DualQuickCards(
          palette: palette,
          onOpenAi: () {
            HapticFeedback.lightImpact();
            showDialog<void>(
              context: context,
              builder: (_) => AiAssistDialog(
                storage: locator<AiCredentialStorage>(),
              ),
            );
          },
          onOpenFoodLibrary: () {
            HapticFeedback.lightImpact();
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const FoodLibraryPage(),
              ),
            );
          },
        ),
        const SizedBox(height: Dimens.spacing20),

        // 3. 目标与计划（零重复，4 行）
        SectionHeader(label: '目标与计划', palette: palette),
        const SizedBox(height: Dimens.spacing8),
        SectionGroup(
          palette: palette,
          borderRadius: Dimens.radiusL,
          tiles: [
            _CleanTile(
              palette: palette,
              icon: Icons.flag_rounded,
              iconColor: scheme.primary,
              title: '每日热量预算与目标',
              subtitle: '${user.goal.getName(context)} · 自定义每日可吃千卡',
              onTap: () {
                HapticFeedback.lightImpact();
                showCalorieBudgetSheet(context);
              },
            ),
            _CleanTile(
              palette: palette,
              icon: Icons.pie_chart_outline_rounded,
              iconColor: palette.carbsColor,
              title: '营养素分配方案',
              subtitle: '均衡 · 高蛋白 · 低碳 · 生酮 · 自定义',
              onTap: () {
                HapticFeedback.lightImpact();
                showMacroPlanSheet(context);
              },
            ),
            _CleanTile(
              palette: palette,
              icon: Icons.local_fire_department_rounded,
              iconColor: palette.fatColor,
              title: '运动消耗补偿设置',
              subtitle: '自定义运动消耗加回每日目标的比例',
              onTap: () {
                HapticFeedback.lightImpact();
                showActivityCreditSheet(context);
              },
            ),
            _CleanTile(
              palette: palette,
              icon: Icons.water_drop_rounded,
              iconColor: palette.carbsColor,
              title: '饮水目标设置',
              subtitle: '当前每日目标 $effectiveWaterGoalMl ml',
              onTap: () {
                HapticFeedback.lightImpact();
                showWaterGoalSheet(context);
              },
            ),
          ],
        ),
        const SizedBox(height: Dimens.spacing20),

        // 4. 工具与记录
        SectionHeader(label: '工具与记录', palette: palette),
        const SizedBox(height: Dimens.spacing8),
        SectionGroup(
          palette: palette,
          borderRadius: Dimens.radiusL,
          tiles: [
            _CleanTile(
              palette: palette,
              icon: Icons.bedtime_outlined,
              iconColor: scheme.primary,
              title: '轻断食计划',
              subtitle: '16:8 断食计时与记录',
              onTap: () {
                HapticFeedback.lightImpact();
                Navigator.of(context).pushNamed(
                  NavigationOptions.fastingRoute,
                );
              },
            ),
            _CleanTile(
              palette: palette,
              icon: Icons.favorite_rounded,
              iconColor: palette.proteinColor,
              title: 'Health Connect 热量同步',
              subtitle: '自动读取手表/手环每日活动消耗，按日更新',
              onTap: () {
                HapticFeedback.lightImpact();
                Navigator.of(context).pushNamed(
                  NavigationOptions.healthSyncRoute,
                );
              },
            ),
            _CleanTile(
              palette: palette,
              icon: Icons.cloud_sync_rounded,
              iconColor: palette.carbsColor,
              title: 'WebDAV 云备份与结伴',
              subtitle: '多账户目录备份 · 查看并 AI 分析对象今日饮食',
              onTap: () {
                HapticFeedback.lightImpact();
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const WebDavSyncPage(),
                  ),
                );
              },
            ),
            _CleanTile(
              palette: palette,
              icon: Icons.show_chart_rounded,
              iconColor: scheme.primary,
              title: '体重历史记录',
              subtitle: '查看与补录历史体重曲线',
              onTap: () {
                HapticFeedback.lightImpact();
                Navigator.of(context).pushNamed(
                  NavigationOptions.weightHistoryRoute,
                );
              },
            ),
          ],
        ),
        const SizedBox(height: Dimens.spacing20),

        // 5. 系统与数据备份（1 行直达精简纯系统设置页 + 关于 轻数）
        SectionHeader(label: '系统', palette: palette),
        const SizedBox(height: Dimens.spacing8),
        SectionGroup(
          palette: palette,
          borderRadius: Dimens.radiusL,
          tiles: [
            _CleanTile(
              palette: palette,
              icon: Icons.tune_rounded,
              iconColor: palette.textMuted,
              title: '应用设置与关于',
              subtitle: '外观主题 · 单位 · 备份 · 关于 轻数',
              onTap: () {
                HapticFeedback.lightImpact();
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const CleanSettingsScreen(),
                  ),
                );
              },
            ),
          ],
        ),
      ],
    );
  }
}

class _ProfileHeroCard extends StatelessWidget {
  final UserEntity user;
  final UserBMIEntity userBMI;
  final AppPalette palette;
  final String? avatarPath;
  final String? nickname;
  final VoidCallback onTapAvatar;
  final VoidCallback onTapProfile;

  const _ProfileHeroCard({
    required this.user,
    required this.userBMI,
    required this.palette,
    this.avatarPath,
    this.nickname,
    required this.onTapAvatar,
    required this.onTapProfile,
  });

  double _calcBmr() {
    final base = 10.0 * user.weightKG + 6.25 * user.heightCM - 5.0 * user.age;
    return switch (user.gender) {
      UserGenderEntity.male => base + 5.0,
      UserGenderEntity.female => base - 161.0,
      _ => base - 78.0,
    }.clamp(900.0, 3500.0);
  }

  double _calcBodyFat(double bmi) {
    final sex = switch (user.gender) {
      UserGenderEntity.male => 1.0,
      UserGenderEntity.female => 0.0,
      _ => 0.5,
    };
    return (1.20 * bmi + 0.23 * user.age - 10.8 * sex - 5.4).clamp(4.0, 55.0);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final genderText = switch (user.gender) {
      UserGenderEntity.male => '男',
      UserGenderEntity.female => '女',
      _ => '中性',
    };
    final bmr = _calcBmr().round();
    final bmi = userBMI.bmiValue;
    final bf = _calcBodyFat(bmi);

    final stats = [
      ('基础代谢', '$bmr', '千卡'),
      ('当前体重', user.weightKG.toStringAsFixed(1), 'kg'),
      ('BMI', bmi.toStringAsFixed(1), ''),
      ('体脂估算', bf.toStringAsFixed(1), '%'),
    ];

    final mutedFill =
        Theme.of(context).inputDecorationTheme.fillColor ?? palette.surfaceMuted;
    final dividerColor = Theme.of(context).dividerColor;

    return AppCard(
      borderRadius: Dimens.radiusL,
      padding: EdgeInsets.zero,
      child: InkWell(
        borderRadius: Dimens.borderRadiusL,
        onTap: onTapProfile,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Row(
                children: [
                  GestureDetector(
                    onTap: onTapAvatar,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Container(
                          width: 58,
                          height: 58,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                scheme.primary.withValues(alpha: 0.28),
                                palette.carbsColor.withValues(alpha: 0.20),
                              ],
                            ),
                            border: Border.all(
                              color: scheme.primary.withValues(alpha: 0.72),
                              width: 1.6,
                            ),
                            image: avatarPath != null
                                ? DecorationImage(
                                    image: FileImage(File(avatarPath!)),
                                    fit: BoxFit.cover,
                                  )
                                : null,
                          ),
                          child: avatarPath == null
                              ? Icon(Icons.person_rounded,
                                  size: 30, color: scheme.primary)
                              : null,
                        ),
                        Positioned(
                          right: -2,
                          bottom: -2,
                          child: Container(
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(
                              color: scheme.primary,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Theme.of(context).scaffoldBackgroundColor,
                                width: 1.5,
                              ),
                            ),
                            child: Icon(
                              Icons.photo_camera_rounded,
                              size: 12,
                              color: scheme.onPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (nickname != null && nickname!.isNotEmpty) ...[
                          Text(
                            nickname!,
                            style: text.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 2),
                        ],
                        Text(
                          '$genderText · ${user.age} 岁 · ${user.heightCM.round()}cm',
                          style: (nickname != null && nickname!.isNotEmpty
                                  ? text.bodyMedium
                                  : text.titleMedium)
                              ?.copyWith(
                            color: scheme.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '点头像换图改名 · 点此编辑身体资料',
                          style: text.labelSmall?.copyWith(color: palette.textMuted),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, color: palette.textMuted),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: List.generate(stats.length, (i) {
                  final (label, val, unit) = stats[i];
                  return Expanded(
                    child: Container(
                      margin: EdgeInsets.only(right: i < stats.length - 1 ? 6 : 0),
                      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                      decoration: BoxDecoration(
                        color: mutedFill,
                        borderRadius: Dimens.borderRadiusS,
                        border: Border.all(
                          color: dividerColor,
                          width: Dimens.hairline,
                        ),
                      ),
                      child: Column(
                        children: [
                          Text(
                            label,
                            maxLines: 1,
                            style: text.labelSmall?.copyWith(
                              color: palette.textMuted,
                              fontSize: 10,
                            ),
                          ),
                          const SizedBox(height: 3),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: RichText(
                              text: TextSpan(
                                children: [
                                  TextSpan(
                                    text: val,
                                    style: text.labelLarge?.copyWith(
                                      color: palette.textStrong,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  if (unit.isNotEmpty)
                                    TextSpan(
                                      text: unit == '%' ? '%' : ' $unit',
                                      style: text.labelSmall?.copyWith(
                                        color: palette.textMuted,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DualQuickCards extends StatelessWidget {
  final AppPalette palette;
  final VoidCallback onOpenAi;
  final VoidCallback onOpenFoodLibrary;

  const _DualQuickCards({
    required this.palette,
    required this.onOpenAi,
    required this.onOpenFoodLibrary,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final accentDeep =
        Color.lerp(scheme.primary, Colors.black, 0.24) ?? scheme.primary;

    return Row(
      children: [
        Expanded(
          flex: 11,
          child: Material(
            color: Colors.transparent,
            borderRadius: Dimens.borderRadiusL,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onOpenAi,
              child: Ink(
                height: 86,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  borderRadius: Dimens.borderRadiusL,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [scheme.primary, accentDeep],
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.auto_awesome_rounded,
                            size: 18, color: scheme.onPrimary),
                        const SizedBox(width: 6),
                        Text(
                          'AI 识餐引擎',
                          style: text.titleSmall?.copyWith(
                            color: scheme.onPrimary,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'DeepSeek · 免费不限次 >',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.labelSmall?.copyWith(
                        color: scheme.onPrimary.withValues(alpha: 0.88),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 9,
          child: AppCard(
            borderRadius: Dimens.radiusL,
            padding: EdgeInsets.zero,
            onTap: onOpenFoodLibrary,
            child: SizedBox(
              height: 86,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.restaurant_menu_rounded,
                            size: 18, color: scheme.primary),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '我的食物库',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '1676项 + 补给品 >',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.labelSmall?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CleanTile extends StatelessWidget {
  final AppPalette palette;
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _CleanTile({
    required this.palette,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return ListTile(
      leading: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: iconColor.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Icon(icon, color: iconColor, size: 19),
      ),
      title: Text(
        title,
        style: text.titleSmall?.copyWith(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: text.bodySmall?.copyWith(
          color: palette.textMuted,
          fontSize: 12,
        ),
      ),
      trailing:
          Icon(Icons.chevron_right_rounded, color: palette.textMuted, size: 20),
      onTap: onTap,
    );
  }
}
