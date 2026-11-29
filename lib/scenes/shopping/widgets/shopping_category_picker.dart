import 'package:flutter/material.dart';

import '../../../domain/shared/food_category.dart';
import '../../../utils/l10n_x.dart';
import '../../../widgets/inputs/chip_choice_group.dart';

/// Chọn phân loại KHÔNG bắt buộc cho món đi chợ — gợi ý theo bộ tên chuẩn
/// [FoodCategory] (dùng chung với kho) để cất vào kho khớp phân loại. Bấm lại
/// chip đang chọn = bỏ chọn (`null`). Tên ngoài bộ chuẩn (dữ liệu cũ) vẫn hiện
/// thành chip riêng để sửa không làm mất.
class ShoppingCategoryPicker extends StatelessWidget {
  const ShoppingCategoryPicker({
    super.key,
    required this.groupKey,
    required this.value,
    required this.onChanged,
  });

  final String groupKey;
  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final custom = value != null && !FoodCategory.labels.contains(value);
    return ChipChoiceGroup<String>(
      groupKey: groupKey,
      title: context.l10n.shoppingCategoryOptionalLabel,
      value: value,
      options: <ChipChoiceOption<String>>[
        for (final c in FoodCategory.values)
          ChipChoiceOption<String>(c.label, c.label, c.name),
        if (custom) ChipChoiceOption<String>(value!, value!, 'custom'),
      ],
      onChanged: onChanged,
    );
  }
}
