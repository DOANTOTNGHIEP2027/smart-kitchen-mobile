import 'package:flutter_test/flutter_test.dart';
import 'package:smart_kitchen_mobile/scenes/recipe/scenes/recipe_detail_scene.dart';

/// Số liệu màn chi tiết món: lượng không lẻ dài, g/ml lớn đổi về kg/l.
void main() {
  group('formatRecipeQuantity', () {
    test('≥ 10 làm tròn số nguyên, nhỏ hơn giữ 1 chữ số lẻ', () {
      expect(formatRecipeQuantity(266.6667, 'g'), '267 g');
      expect(formatRecipeQuantity(1.3333, 'quả'), '1.3 quả');
      expect(formatRecipeQuantity(2, 'quả'), '2 quả');
      expect(formatRecipeQuantity(0.25, null), '0.3');
    });

    test('g / ml ≥ 1000 đổi về kg / l', () {
      expect(formatRecipeQuantity(1500, 'GRAM'), '1.5 kg');
      expect(formatRecipeQuantity(2000, 'ml'), '2 l');
      expect(formatRecipeQuantity(999, 'g'), '999 g');
    });

    test('đơn vị khác kg/l đi qua hàm dịch', () {
      expect(formatRecipeQuantity(3, 'PIECE', localize: (_) => 'quả'), '3 quả');
      expect(formatRecipeQuantity(1200, 'g', localize: (_) => 'gam'), '1.2 kg');
    });
  });
}
