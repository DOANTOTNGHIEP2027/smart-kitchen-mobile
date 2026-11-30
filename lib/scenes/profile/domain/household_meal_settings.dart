/// `GET/PATCH /households/me/meal-settings` → `MealSettingsResponse`
/// (household-meal-extras.md §4): bữa trưa/tối gợi ý thêm tráng miệng, đồ uống.
class HouseholdMealSettings {
  const HouseholdMealSettings({
    required this.suggestDessert,
    required this.suggestDrink,
  });

  final bool suggestDessert;
  final bool suggestDrink;

  factory HouseholdMealSettings.fromJson(Map<String, dynamic> json) =>
      HouseholdMealSettings(
        suggestDessert: json['suggestDessert'] as bool? ?? false,
        suggestDrink: json['suggestDrink'] as bool? ?? false,
      );
}
