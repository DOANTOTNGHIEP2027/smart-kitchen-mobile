import 'package:flutter_test/flutter_test.dart';
import 'package:smart_kitchen_mobile/utils/recipe_images.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(loadKbRecipeImages);

  test('món KB có ảnh theo tên, không phân biệt hoa thường', () {
    expect(recipeImageUrl(recipeId: 'kb-x', recipeName: '  Ếch Xào Sả Ớt '),
        startsWith('https://'));
  });

  test('ảnh backend và ảnh seed vẫn được ưu tiên', () {
    expect(
        recipeImageUrl(
            recipeId: 'kb-x',
            recipeName: 'Ếch xào sả ớt',
            thumbnailUrl: 'https://example.com/real.jpg'),
        'https://example.com/real.jpg');
    expect(
        recipeImageUrl(
            recipeId: 'de300000-0000-4000-8000-000000001001',
            recipeName: 'Ếch xào sả ớt'),
        contains('b16118a3e3258d1d'));
  });

  test('món lạ không có ảnh', () {
    expect(recipeImageUrl(recipeId: 'x', recipeName: 'Món chưa biết'), isNull);
  });
}
