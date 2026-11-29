import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:smart_kitchen_mobile/scenes/cooking/widgets/start_cooking_guard.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/domain/inventory_shortfall.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/domain/meal_shopping_sync.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/domain/meal_suggestion.dart';
import 'package:smart_kitchen_mobile/scenes/mealplan/domain/shopping_list_sink.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/data/shopping_api.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/stores/shopping_store.dart';

import '../../helpers/pump_app.dart';

class _ShoppingApi extends Mock implements ShoppingApi {}

class _ShoppingStore extends Mock implements ShoppingStore {}

class _Sink implements ShoppingListSink {
  final List<List<IngredientItem>> added = <List<IngredientItem>>[];

  @override
  Future<int> addItems(List<IngredientItem> items) async {
    added.add(items);
    return items.length;
  }
}

class _Sync implements MealShoppingSync {
  final List<(String, List<IngredientItem>)> added =
      <(String, List<IngredientItem>)>[];

  @override
  Future<int> addForDish(String dishId, List<IngredientItem> items) async {
    added.add((dishId, items));
    return items.length;
  }

  @override
  Future<List<SlotShoppingLine>?> linesOfSlot(
          DateTime slotDate, String mealTime) async =>
      const <SlotShoppingLine>[];

  @override
  Future<int> remove(List<String> ids) async => 0;
}

/// Trước khi nấu: kho thiếu mà đi chợ không còn dòng chưa mua (vd. lỡ xoá)
/// vẫn phải được nhắc; thiếu đã có trong đi chợ thì không nhắc trùng.
void main() {
  const tom = IngredientItem(name: 'Tôm sú', quantity: 200, unit: 'g');
  const hanh = IngredientItem(name: 'Hành lá', quantity: 1, unit: 'cái');

  group('shortagesNotInShopping', () {
    test('bỏ món đã có dòng chưa mua trong đi chợ (khớp bỏ dấu, chứa nhau)',
        () {
      expect(
        shortagesNotInShopping(<IngredientItem>[tom, hanh], <String>['tom']),
        <IngredientItem>[hanh],
      );
    });

    test('đã có dòng (chưa mua hoặc đã mua chưa cất kho) → không tạo lại', () {
      // "Tôm" chưa mua, "Hành" đã mua chưa cất: cả hai đều không thêm lại.
      expect(
        shortagesNotInShopping(
            <IngredientItem>[tom, hanh], <String>['Tôm sú', 'hanh la']),
        isEmpty,
      );
    });

    test('đi chợ trống (đã xoá hết) → giữ toàn bộ phần kho thiếu', () {
      expect(
        shortagesNotInShopping(<IngredientItem>[tom, hanh], const <String>[]),
        <IngredientItem>[tom, hanh],
      );
    });
  });

  testWidgets('chỉ kho thiếu → tiêu đề kho, liệt kê lượng thiếu',
      (tester) async {
    await tester.pumpAppWidget(const PendingShoppingDialog(
      items: [],
      shortages: <IngredientItem>[tom],
    ));

    expect(find.text('Kho chưa đủ nguyên liệu'), findsOneWidget);
    expect(find.text('Vẫn còn thực phẩm chưa mua'), findsNothing);
    expect(find.textContaining('• Tôm sú — 200'), findsOneWidget);
    expect(find.text('Vẫn nấu'), findsOneWidget);
  });

  group('addShortagesToShopping', () {
    late _Sink sink;
    late _Sync sync;
    setUp(() {
      sink = _Sink();
      sync = _Sync();
      Get.put<ShoppingApi>(_ShoppingApi());
      Get.put<ShoppingStore>(_ShoppingStore());
      Get.put<ShoppingListSink>(sink);
      Get.put<MealShoppingSync>(sync);
    });
    tearDown(Get.reset);

    test('nấu từ món thực đơn → thêm gắn với món', () async {
      await addShortagesToShopping(<IngredientItem>[tom, hanh], 'dish-1');
      expect(sync.added.single.$1, 'dish-1');
      expect(sync.added.single.$2, <IngredientItem>[tom, hanh]);
      expect(sink.added, isEmpty);
    });

    test('nấu từ công thức → thêm dòng đi chợ thường', () async {
      await addShortagesToShopping(<IngredientItem>[tom], null);
      expect(sink.added.single, <IngredientItem>[tom]);
      expect(sync.added, isEmpty);
    });

    test('không thiếu gì → không thêm', () async {
      await addShortagesToShopping(const <IngredientItem>[], 'dish-1');
      expect(sync.added, isEmpty);
      expect(sink.added, isEmpty);
    });
  });
}
