import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:opennutritracker/core/domain/usecase/delete_all_user_data_usecase.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';

Future<void> showResetProfileDialog(BuildContext context) async {
  HapticFeedback.mediumImpact();
  var busy = false;
  var failed = false;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (context, setState) => PopScope(
        canPop: !busy,
        child: AlertDialog(
          scrollable: true,
          title: const Text('重置当前档案'),
          content: Text(
            '将永久删除当前档案的个人资料、目标、饮食、运动、体重、饮水、断食、收藏和日记记录。'
            '重置后需重新填写资料。\n\n'
            '同时会清除本机所有档案共用的 AI 凭据和赞赏标记，并关闭每日提醒。\n\n'
            '其他档案的个人记录、共享食谱、自定义食物和运动模板，以及主题、语言和单位偏好会保留。'
            '此操作无法撤销，建议先导出备份。'
            '${failed ? '\n\n重置未完成，部分数据可能已删除，请重试。' : ''}',
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            Semantics(
              identifier: 'settings-reset-profile-confirm',
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(ctx).colorScheme.error,
                  foregroundColor: Theme.of(ctx).colorScheme.onError,
                ),
                onPressed: busy
                    ? null
                    : () async {
                        if (busy) return;
                        setState(() => busy = true);
                        final navigator = Navigator.of(ctx);
                        try {
                          await locator<DeleteAllUserDataUsecase>().deleteAll();
                        } catch (_) {
                          if (!context.mounted) return;
                          setState(() {
                            busy = false;
                            failed = true;
                          });
                          return;
                        }
                        if (!navigator.mounted) return;
                        navigator.pushNamedAndRemoveUntil(
                          NavigationOptions.onboardingRoute,
                          (_) => false,
                        );
                      },
                child: Text(busy ? '正在重置…' : '确认重置'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
