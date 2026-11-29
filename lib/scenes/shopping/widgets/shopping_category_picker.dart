import 'package:flutter/material.dart';

import '../../../domain/shared/food_category.dart';
import '../../../utils/l10n_x.dart';
import '../../../widgets/inputs/chip_choice_group.dart';

/// Chọn phân loại BẮT BUỘC cho món đi chợ — bộ tên chuẩn [FoodCategory] (dùng
/// chung với kho) để cất vào kho khớp phân loại. Luôn có đúng một chip được
/// chọn, mặc định [FoodCategory.other] ("Khác"); bấm lại chip đang chọn không
/// bỏ chọn. Tên ngoài bộ chuẩn (dữ liệu cũ) vẫn hiện thành chip riêng để sửa
/// không làm mất.
class ShoppingCategoryPicker extends StatelessWidget {
  const ShoppingCategoryPicker({
    super.key,
    required this.groupKey,
    required this.value,
    required this.onChanged,
  });

  final String groupKey;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final custom = !FoodCategory.labels.contains(value);
    return ChipChoiceGroup<String>(
      groupKey: groupKey,
      title: context.l10n.shoppingCategoryLabel,
      value: value,
      allowDeselect: false,
      options: <ChipChoiceOption<String>>[
        for (final c in FoodCategory.values)
          ChipChoiceOption<String>(c.label, c.label, c.name),
        if (custom) ChipChoiceOption<String>(value, value, 'custom'),
      ],
      onChanged: (v) {
        if (v != null) onChanged(v);
      },
    );
  }
}
