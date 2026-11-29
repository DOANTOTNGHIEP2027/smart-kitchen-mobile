import 'meal_suggestion.dart';

/// 1 dị ứng của người ăn trùng với công thức (`allergens[]` của recipe-check).
class RecipeCheckAllergen {
  const RecipeCheckAllergen({this.id, required this.name});

  final String? id;
  final String name;
}

/// 1 người ăn bữa này bị dị ứng với công thức định chọn.
class RecipeAllergenConflict {
  const RecipeAllergenConflict({
    required this.personType,
    this.personId,
    required this.name,
    required this.allergens,
    this.attendance,
  });

  /// `MEMBER` | `DEPENDENT` | `GUEST`.
  final String personType;
  final String? personId;
  final String name;
  final List<RecipeCheckAllergen> allergens;

  /// Vote ăn của thành viên cho bữa: `ATTENDING` | `NOT_ATTENDING` |
  /// `UNKNOWN`; `null` với người phụ thuộc/khách hoặc server cũ.
  final String? attendance;

  /// Đã báo "không ăn" — BE vẫn kiểm vì người đó có thể vẫn ăn.
  bool get notAttending => attendance == 'NOT_ATTENDING';
}

/// Kết quả `GET .../slots/{slotId}/recipe-check?recipeId=` — kiểm tra TRƯỚC
/// khi gán món tay (chỉ đọc, không tạo dish).
class RecipeCheckResult {
  const RecipeCheckResult({
    required this.recipeId,
    required this.allergenConflicts,
    required this.allergenVerified,
    required this.missingIngredients,
  });

  final String recipeId;
  final List<RecipeAllergenConflict> allergenConflicts;

  /// `false` ⇒ dữ liệu dị ứng của công thức chưa được kiểm chứng.
  final bool allergenVerified;

  /// Nguyên liệu kho đang thiếu (cùng shape `missingIngredients` của dish).
  final List<IngredientItem> missingIngredients;
}

/// Gom các món chạm dị ứng của người đã vote "không ăn": tên người → tên món
/// (giữ thứ tự món). [checksByDishName] là kết quả recipe-check theo tên món.
/// [fallbackName] dùng khi BE không trả tên người.
Map<String, List<String>> absentAllergenDishes(
  Map<String, RecipeCheckResult> checksByDishName, {
  required String fallbackName,
}) {
  final out = <String, List<String>>{};
  checksByDishName.forEach((dishName, check) {
    for (final person in check.allergenConflicts) {
      if (!person.notAttending) continue;
      final name = person.name.isEmpty ? fallbackName : person.name;
      final dishes = out.putIfAbsent(name, () => <String>[]);
      if (!dishes.contains(dishName)) dishes.add(dishName);
    }
  });
  return out;
}
