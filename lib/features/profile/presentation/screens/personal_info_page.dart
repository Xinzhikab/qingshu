import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:opennutritracker/core/domain/entity/weight_log_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_weight_log_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/section_group.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/profile/presentation/bloc/profile_bloc.dart';
import 'package:opennutritracker/features/profile/presentation/utils/profile_display_format.dart';
import 'package:opennutritracker/features/profile/presentation/utils/save_profile_weight.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/set_gender_dialog.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/set_height_dialog.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/set_pal_category_dialog.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/set_target_weight_dialog.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/set_weight_dialog.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// 独立的「个人资料」二级页（iOS 分组风格）：
/// 集中管理身高、体重、目标体重、出生日期、性别与日常活动水平，不再散落在「我的」首页。
class PersonalInfoPage extends StatelessWidget {
  const PersonalInfoPage({super.key});

  @override
  Widget build(BuildContext context) {
    final profileBloc = locator<ProfileBloc>();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;

    return Scaffold(
      appBar: AppBar(title: const Text('个人资料')),
      body: BlocBuilder<ProfileBloc, ProfileState>(
        bloc: profileBloc,
        builder: (context, state) {
          if (state is! ProfileLoadedState) {
            return const Center(child: CircularProgressIndicator());
          }
          final user = state.userEntity;
          final weightUnit = state.bodyWeightUnit;
          final usesImperialHeight = state.usesImperialHeightUnits;

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
            children: [
              SectionHeader(label: '身体指标', palette: palette),
              const SizedBox(height: Dimens.spacing8),
              SectionGroup(
                palette: palette,
                borderRadius: Dimens.radiusL,
                tiles: [
                  _InfoRow(
                    palette: palette,
                    icon: Icons.height_rounded,
                    title: '身高',
                    value: formatHeight(
                      user.heightCM,
                      usesImperialHeight,
                      cmLabel: S.of(context).cmLabel,
                      ftLabel: S.of(context).ftLabel,
                      inLabel: S.of(context).inLabel,
                    ),
                    onTap: () async {
                      final entered = await showDialog<double>(
                        context: context,
                        builder: (_) => SetHeightDialog(
                          userHeightCm: user.heightCM,
                          usesImperialUnits: usesImperialHeight,
                        ),
                      );
                      if (entered != null) {
                        user.heightCM = entered;
                        await profileBloc.updateUser(user);
                      }
                    },
                  ),
                  _InfoRow(
                    palette: palette,
                    icon: Icons.monitor_weight_rounded,
                    title: '当前体重',
                    value: formatBodyWeight(
                      user.weightKG,
                      weightUnit,
                      kgLabel: S.of(context).kgLabel,
                      lbLabel: S.of(context).lbsLabel,
                      stLabel: S.of(context).stLabel,
                    ),
                    onTap: () async {
                      final entered =
                          await showDialog<({double weight, DateTime date})>(
                        context: context,
                        builder: (_) => SetWeightDialog(
                          initialKg: user.weightKG,
                          unit: weightUnit,
                          allowDateSelection: true,
                        ),
                      );
                      if (entered != null) {
                        await saveProfileWeight(
                          locator<AddWeightLogUsecase>(),
                          WeightLogEntity(
                            date: entered.date,
                            weightKg: entered.weight,
                          ),
                        );
                      }
                    },
                  ),
                  _InfoRow(
                    palette: palette,
                    icon: Icons.flag_rounded,
                    title: '目标体重',
                    value: user.targetWeightKg == null
                        ? '未设置'
                        : formatBodyWeight(
                            user.targetWeightKg!,
                            weightUnit,
                            kgLabel: S.of(context).kgLabel,
                            lbLabel: S.of(context).lbsLabel,
                            stLabel: S.of(context).stLabel,
                          ),
                    onTap: () async {
                      final selected = await showDialog<TargetWeightDialogResult>(
                        context: context,
                        builder: (_) => SetTargetWeightDialog(
                          initialKg: user.targetWeightKg ?? user.weightKG,
                          hasExistingTarget: user.targetWeightKg != null,
                          unit: weightUnit,
                        ),
                      );
                      if (selected != null) {
                        user.targetWeightKg = selected.clear ? null : selected.value;
                        await profileBloc.updateUser(user);
                      }
                    },
                  ),
                ],
              ),
              const SizedBox(height: Dimens.spacing20),
              SectionHeader(label: '基础档案', palette: palette),
              const SizedBox(height: Dimens.spacing8),
              SectionGroup(
                palette: palette,
                borderRadius: Dimens.radiusL,
                tiles: [
                  _InfoRow(
                    palette: palette,
                    icon: Icons.cake_rounded,
                    title: '出生日期 / 年龄',
                    value:
                        '${user.birthday.year}-${user.birthday.month.toString().padLeft(2, '0')}-${user.birthday.day.toString().padLeft(2, '0')} (${user.age}岁)',
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: user.birthday,
                        firstDate: DateTime(1920),
                        lastDate: DateTime.now().subtract(const Duration(days: 365 * 10)),
                      );
                      if (picked != null) {
                        user.birthday = picked;
                        await profileBloc.updateUser(user);
                      }
                    },
                  ),
                  _InfoRow(
                    palette: palette,
                    icon: Icons.person_outline_rounded,
                    title: '性别',
                    value: user.gender.getName(context),
                    onTap: () async {
                      final selected = await showDialog(
                        context: context,
                        builder: (_) => const SetGenderDialog(),
                      );
                      if (selected != null) {
                        user.gender = selected;
                        await profileBloc.updateUser(user);
                      }
                    },
                  ),
                  _InfoRow(
                    palette: palette,
                    icon: Icons.directions_walk_rounded,
                    title: '日常活动水平',
                    value: user.pal.getName(context),
                    onTap: () async {
                      final selected = await showDialog(
                        context: context,
                        builder: (_) => const SetPALCategoryDialog(),
                      );
                      if (selected != null) {
                        user.pal = selected;
                        await profileBloc.updateUser(user);
                      }
                    },
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final AppPalette palette;
  final IconData icon;
  final String title;
  final String value;
  final VoidCallback onTap;

  const _InfoRow({
    required this.palette,
    required this.icon,
    required this.title,
    required this.value,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final text = Theme.of(context).textTheme;
    return ListTile(
      leading: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Icon(icon, color: accent, size: 19),
      ),
      title: Text(title, style: text.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value,
            style: text.bodyMedium?.copyWith(color: palette.textMuted),
          ),
          const SizedBox(width: 4),
          Icon(Icons.chevron_right_rounded, color: palette.textMuted, size: 20),
        ],
      ),
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
    );
  }
}
