import 'package:flutter/material.dart';

import '../constants/app_dimens.dart';
import '../utils/l10n_x.dart';

/// Một dòng nhắc cố định khi lượng (nguyên liệu và lời bước) đã được BE quy từ
/// công thức gốc sang số người nấu: lượng nhân tuyến tính, nên gia vị/nước/dầu
/// cần người nấu chỉnh lại. Không hiện khi chưa quy hoặc thiếu số liệu.
class ScaledAmountsNotice extends StatelessWidget {
  const ScaledAmountsNotice({super.key, required this.servings, required this.base});

  final int? servings;
  final int? base;

  static bool shows(int? servings, int? base) =>
      servings != null && base != null && servings != base;

  @override
  Widget build(BuildContext context) {
    if (!shows(servings, base)) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      key: const ValueKey<String>('scaled-amounts-notice'),
      padding: const EdgeInsets.symmetric(vertical: AppDimens.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.info_outline, size: 16, color: theme.colorScheme.primary),
          const SizedBox(width: AppDimens.xs),
          Expanded(
            child: Text(context.l10n.scaledAmountsNotice(servings!, base!),
                style: theme.textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}
