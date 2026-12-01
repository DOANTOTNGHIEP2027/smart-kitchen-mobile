import 'package:dio/dio.dart';

import '../../../data/network/api_exception.dart';
import '../../../data/network/dio_client.dart';
import '../domain/meal_suggestion.dart';
import 'meal_plan_mapper.dart';

/// Lượng buổi nấu của một món trong thực đơn sẽ trừ kho (đã quy theo số người
/// ăn — cùng nguồn với bắt đầu nấu ở BE) + phần kho còn thiếu.
class DishCookingPreview {
  const DishCookingPreview({
    required this.servings,
    required this.scaled,
    required this.ingredients,
    required this.missing,
  });

  /// Số suất mà [ingredients] ứng với (số người ăn của bữa); null = không rõ.
  final int? servings;

  /// `true` = đã quy theo người ăn; `false` = lượng gốc công thức.
  final bool scaled;

  /// Đơn vị đã đổi sang literal kho/đi chợ dùng (`g`, `ml`, `quả`…).
  final List<IngredientItem> ingredients;

  /// Phần kho thiếu (lượng = phần thiếu).
  final List<IngredientItem> missing;

  factory DishCookingPreview.fromJson(Map<String, dynamic> json) {
    List<Map<String, dynamic>> rows(Object? raw) => (raw as List<dynamic>? ??
            const <dynamic>[])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    return DishCookingPreview(
      servings: (json['servings'] as num?)?.toInt(),
      scaled: json['scaled'] as bool? ?? false,
      ingredients: rows(json['ingredients'])
          .map((r) => IngredientItem(
                name: r['name'] as String? ?? '',
                quantity: (r['quantity'] as num?)?.toDouble() ?? 0,
                unit: MealPlanMapper.unitLabel(r['unit'] as String?),
                category: r['category'] as String?,
              ))
          .toList(growable: false),
      missing: rows(json['missingIngredients'])
          .map(MealPlanMapper.shortageFromJson)
          .toList(growable: false),
    );
  }
}

/// `GET /v1/meal-plans/dishes/{dishId}/cooking-preview`.
class CookingPreviewApi {
  CookingPreviewApi(this._client);
  final DioClient _client;

  Future<DishCookingPreview> get(String mealPlanDishId) async {
    try {
      final res = await _client.dio.get<Map<String, dynamic>>(
        '/api/v1/meal-plans/dishes/$mealPlanDishId/cooking-preview',
      );
      return DishCookingPreview.fromJson(
          res.data!['data'] as Map<String, dynamic>);
    } on DioException catch (e) {
      if (e.error is ApiException) throw e.error! as ApiException;
      throw NetworkException();
    }
  }
}
