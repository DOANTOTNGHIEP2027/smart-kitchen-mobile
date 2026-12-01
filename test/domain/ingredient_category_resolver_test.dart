import 'package:flutter_test/flutter_test.dart';
import 'package:smart_kitchen_mobile/domain/shared/food_category.dart';
import 'package:smart_kitchen_mobile/domain/shared/ingredient_category_resolver.dart';

void main() {
  test('giữ mọi danh mục hợp lệ được cung cấp, kể cả Khác', () {
    for (final category in FoodCategory.values) {
      expect(
        resolveIngredientCategory('thịt bò', category: category.label),
        category,
      );
    }
  });

  test('ưu tiên danh mục nguồn trước dữ liệu đã lưu và luật tên', () {
    expect(
      resolveIngredientCategory('đậu',
          category: 'Đồ khô & ngũ cốc',
          knownItems: [
            (name: 'đậu', category: 'Rau củ'),
          ]),
      FoodCategory.dryGoods,
    );
  });

  test('kế thừa danh mục đã lưu khi tên trùng, bỏ qua nhãn rỗng/Khác/lạ', () {
    expect(
      resolveIngredientCategory('  ĐẬU   ĐỎ ', knownItems: [
        (name: 'đậu đỏ', category: null),
        (name: 'đậu đỏ', category: 'Khác'),
        (name: 'đậu đỏ', category: 'nhãn lạ'),
        (name: 'đậu đỏ', category: 'Đồ khô & ngũ cốc'),
        (name: 'đậu xanh', category: 'Rau củ'),
      ]),
      FoodCategory.dryGoods,
    );
  });

  test('các lô cùng tên có danh mục mâu thuẫn thì không tự chọn', () {
    expect(
      resolveIngredientCategory('đậu', knownItems: [
        (name: 'đậu', category: 'Rau củ'),
        (name: 'ĐẬU', category: 'Đồ khô & ngũ cốc'),
      ]),
      FoodCategory.other,
    );
  });

  const cases = <String, FoodCategory>{
    'rau sống': FoodCategory.vegetables,
    'NẤM ĐÙI GÀ': FoodCategory.vegetables,
    'rau diếp cá': FoodCategory.vegetables,
    'cà chua': FoodCategory.vegetables,
    'đậu bắp': FoodCategory.vegetables,
    'đùi gà': FoodCategory.meat,
    'sườn heo': FoodCategory.meat,
    'bắp bò': FoodCategory.meat,
    'cá hồi': FoodCategory.seafood,
    'tôm sú': FoodCategory.seafood,
    'trứng gà': FoodCategory.eggsDairy,
    'sữa đậu nành': FoodCategory.eggsDairy,
    'bơ lạt': FoodCategory.eggsDairy,
    'nước mắm': FoodCategory.spices,
    'bột ngọt': FoodCategory.spices,
    'hạt tiêu': FoodCategory.spices,
    'dầu đậu nành': FoodCategory.spices,
    'gạo': FoodCategory.dryGoods,
    'bánh phở': FoodCategory.dryGoods,
    'bột phô mai': FoodCategory.dryGoods,
    'đậu phộng': FoodCategory.dryGoods,
    'xoài': FoodCategory.fruits,
    'quả bơ': FoodCategory.fruits,
    'cà phê': FoodCategory.drinks,
    'nước ép cam': FoodCategory.drinks,
    'bơ': FoodCategory.other,
    'hoành thánh chiên chay': FoodCategory.other,
    'thịt bò chay': FoodCategory.other,
    'cá chay': FoodCategory.other,
    'món chưa biết': FoodCategory.other,
    // Không khớp chuỗi con: "ca"/"camel" không phải cá/cam.
    'camel': FoodCategory.other,
    '': FoodCategory.other,
  };
  for (final entry in cases.entries) {
    test('thiếu danh mục: ${entry.key} → ${entry.value.label}', () {
      expect(resolveIngredientCategory(entry.key), entry.value);
    });
  }
}
