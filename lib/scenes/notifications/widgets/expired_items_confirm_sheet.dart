import 'package:flutter/material.dart';

import '../../../constants/app_dimens.dart';
import '../../../utils/l10n_x.dart';

/// Xác nhận "Đã dùng hết / Bỏ hết" món đã hết hạn của một cảnh báo (#139):
/// liệt kê đúng các món sẽ bị xử lý, nhắc món sắp hết hạn giữ nguyên.
/// Trả `true` khi người dùng bấm xác nhận.
Future<bool> showExpiredItemsConfirmSheet(
  BuildContext context, {
  required String action,
  required List<String> names,
}) async {
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (_) => ExpiredItemsConfirmSheet(action: action, names: names),
  );
  return ok == true;
}

class ExpiredItemsConfirmSheet extends StatelessWidget {
  const ExpiredItemsConfirmSheet({
    super.key,
    required this.action,
    required this.names,
  });

  /// `MARK_USED` hoặc `DISCARD`.
  final String action;
  final List<String> names;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final textTheme = Theme.of(context).textTheme;
    final markUsed = action == 'MARK_USED';
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(AppDimens.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              markUsed
                  ? l10n.notificationExpiredConfirmMarkUsedTitle(names.length)
                  : l10n.notificationExpiredConfirmDiscardTitle(names.length),
              style: textTheme.titleMedium,
            ),
            const SizedBox(height: AppDimens.sm),
            ConstrainedBox(
              constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * 0.4),
              child: ListView(
                shrinkWrap: true,
                children: <Widget>[
                  for (final name in names)
                    Padding(
                      padding:
                          const EdgeInsets.symmetric(vertical: AppDimens.xs),
                      child: Text('• $name', style: textTheme.bodyMedium),
                    ),
                ],
              ),
            ),
            const SizedBox(height: AppDimens.sm),
            if (markUsed)
              Text(l10n.notificationExpiredConfirmMarkUsedNote,
                  style: textTheme.bodySmall),
            Text(l10n.notificationExpiredConfirmUntouched,
                key: const ValueKey<String>('expired-confirm-untouched'),
                style: textTheme.bodySmall),
            const SizedBox(height: AppDimens.md),
            Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton(
                    key: const ValueKey<String>('expired-confirm-cancel'),
                    onPressed: () => Navigator.of(context).pop(false),
                    child: Text(l10n.cancel),
                  ),
                ),
                const SizedBox(width: AppDimens.sm),
                Expanded(
                  child: FilledButton(
                    key: const ValueKey<String>('expired-confirm-ok'),
                    onPressed: () => Navigator.of(context).pop(true),
                    child: Text(l10n.commonConfirm),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
