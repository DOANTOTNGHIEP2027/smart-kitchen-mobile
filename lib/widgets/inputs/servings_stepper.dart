import 'package:flutter/material.dart';

import '../../constants/app_colors.dart';
import '../../utils/l10n_x.dart';

/// Bộ chọn số người − N + (1–50) dùng ở chi tiết món và sheet nguyên liệu màn
/// nấu (cooking-session-screen.md §15). Chỉ báo giá trị mới qua [onChanged];
/// gọi API / debounce là việc của store.
class ServingsStepper extends StatelessWidget {
  const ServingsStepper({
    super.key,
    required this.value,
    required this.onChanged,
    this.busy = false,
    this.min = 1,
    this.max = 50,
  });

  final int value;
  final ValueChanged<int> onChanged;

  /// Đang tải lại lượng — vẫn cho bấm tiếp (store gom bằng debounce), chỉ hiện
  /// vòng quay để người dùng biết lượng sắp đổi.
  final bool busy;
  final int min;
  final int max;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        IconButton(
          key: const ValueKey<String>('servings-decrease'),
          tooltip: l10n.servingsFewer,
          onPressed: value > min ? () => onChanged(value - 1) : null,
          icon: const Icon(Icons.remove_circle_outline_rounded),
        ),
        Text(
          l10n.servingsFor(value),
          key: const ValueKey<String>('servings-value'),
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
        IconButton(
          key: const ValueKey<String>('servings-increase'),
          tooltip: l10n.servingsMore,
          onPressed: value < max ? () => onChanged(value + 1) : null,
          icon: const Icon(Icons.add_circle_outline_rounded),
        ),
        if (busy)
          const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
      ],
    );
  }
}
