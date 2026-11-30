import '../../mealplan/domain/meal_plan_slot.dart';
import 'shopping_item.dart';

/// Món + bữa trong thực đơn đang tải, tra theo `MealPlanDish.id`.
typedef ShoppingPlanDish = ({MealPlanSlot slot, MealPlanDish dish});

/// 1 món ăn trong khung bữa và các dòng đi chợ của nó.
class ShoppingDishGroup {
  ShoppingDishGroup({required this.dishId, this.recipeName, this.sortOrder});

  final String dishId;
  final String? recipeName;
  final int? sortOrder;
  final List<ShoppingItem> items = <ShoppingItem>[];
}

/// 1 khung bữa (ngày + bữa) chứa các món. Lấy từ thực đơn khi tra được
/// [slot], không thì từ `sourceRefs` của dòng đi chợ.
class ShoppingMealGroup {
  ShoppingMealGroup({this.slotDate, this.mealTime, this.slot});

  /// `yyyy-MM-dd`.
  final String? slotDate;
  final String? mealTime;
  final MealPlanSlot? slot;
  final List<ShoppingDishGroup> dishes = <ShoppingDishGroup>[];
}

/// Danh sách đi chợ chia theo bữa → món; dòng không thuộc món nào vào [other].
class ShoppingMealGrouping {
  const ShoppingMealGrouping({required this.meals, required this.other});

  final List<ShoppingMealGroup> meals;
  final List<ShoppingItem> other;
}

/// Chia [items] theo khung bữa → món ăn. Một dòng có nhiều nguồn xuất hiện
/// dưới mọi món liên quan. Thứ tự dòng trong món giữ như [items].
ShoppingMealGrouping groupShoppingByMeal(
  List<ShoppingItem> items, {
  ShoppingPlanDish? Function(String dishId)? lookup,
}) {
  final meals = <String, ShoppingMealGroup>{};
  final dishes = <String, ShoppingDishGroup>{};
  final other = <ShoppingItem>[];

  for (final item in items) {
    var placed = false;
    for (final ref in item.sourceRefs) {
      final plan = lookup?.call(ref.dishId);
      final slotDate =
          plan != null ? _isoDate(plan.slot.slotDate) : ref.slotDate;
      final mealTime = plan?.slot.mealTime ?? ref.mealTime;
      // Dòng tạo cục bộ chỉ biết dishId, không tra được bữa → "Khác".
      if (slotDate == null && mealTime == null) continue;
      final mealKey = '$slotDate|$mealTime';
      final meal = meals.putIfAbsent(
        mealKey,
        () => ShoppingMealGroup(
          slotDate: slotDate,
          mealTime: mealTime,
          slot: plan?.slot,
        ),
      );
      final dish = dishes.putIfAbsent('$mealKey|${ref.dishId}', () {
        final created = ShoppingDishGroup(
          dishId: ref.dishId,
          recipeName: plan?.dish.recipe?.recipeName ?? ref.recipeName,
          sortOrder: plan?.dish.sortOrder,
        );
        meal.dishes.add(created);
        return created;
      });
      if (!dish.items.any((e) => e.id == item.id)) dish.items.add(item);
      placed = true;
    }
    if (!placed) other.add(item);
  }

  final sortedMeals = meals.values.toList()..sort(_compareMeals);
  for (final meal in sortedMeals) {
    meal.dishes.sort(_compareDishes);
  }
  return ShoppingMealGrouping(meals: sortedMeals, other: other);
}

const List<String> _mealTimeOrder = <String>[
  'BREAKFAST',
  'LUNCH',
  'SNACK',
  'DINNER',
];

int _mealRank(String? mealTime) {
  final i = mealTime == null ? -1 : _mealTimeOrder.indexOf(mealTime);
  return i < 0 ? _mealTimeOrder.length : i;
}

int _compareMeals(ShoppingMealGroup a, ShoppingMealGroup b) {
  final da = a.slotDate, db = b.slotDate;
  if (da != db) {
    if (da == null) return 1;
    if (db == null) return -1;
    return da.compareTo(db);
  }
  final sa = a.slot?.sortOrder, sb = b.slot?.sortOrder;
  if (sa != null && sb != null && sa != sb) return sa.compareTo(sb);
  final ta = a.slot?.scheduledMinutes, tb = b.slot?.scheduledMinutes;
  if (ta != null && tb != null && ta != tb) return ta.compareTo(tb);
  return _mealRank(a.mealTime).compareTo(_mealRank(b.mealTime));
}

int _compareDishes(ShoppingDishGroup a, ShoppingDishGroup b) {
  final sa = a.sortOrder, sb = b.sortOrder;
  if (sa != null && sb != null && sa != sb) return sa.compareTo(sb);
  return (a.recipeName ?? '').compareTo(b.recipeName ?? '');
}

String _isoDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
