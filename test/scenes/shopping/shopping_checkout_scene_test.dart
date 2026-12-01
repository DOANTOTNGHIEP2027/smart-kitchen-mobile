import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:smart_kitchen_mobile/scenes/inventory/data/inventory_batch_api.dart';
import 'package:smart_kitchen_mobile/scenes/inventory/domain/inventory_item.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/data/checkout_api.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/domain/checkout_preview_item.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/scenes/shopping_checkout_scene.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/stores/shopping_checkout_store.dart';

import '../../helpers/pump_app.dart';
import '../inventory/fake_connectivity_service.dart';

class _CheckoutApi implements CheckoutApi {
  int calls = 0;

  @override
  Future<List<CheckoutPreviewItem>> preview() async {
    calls++;
    return [
      CheckoutPreviewItem.fromJson({
        'shoppingItemId': 'a',
        'version': 3,
        'name': 'cà rốt',
        'category': 'Rau củ',
        'quantity': 1,
        'unit': 'kg',
      }),
    ];
  }
}

class _BatchApi implements InventoryBatchApi {
  final payloads = <List<Map<String, dynamic>>>[];

  @override
  Future<List<InventoryItemModel>> batchCreate(
    List<Map<String, dynamic>> items, {
    required String idempotencyKey,
  }) async {
    payloads.add(items);
    return [];
  }
}

void main() {
  late _CheckoutApi api;
  late _BatchApi batch;
  late FakeConnectivityService connectivity;
  late ShoppingCheckoutStore store;

  setUp(() {
    api = _CheckoutApi();
    batch = _BatchApi();
    connectivity = FakeConnectivityService();
    store = ShoppingCheckoutStore(
      api: api,
      batchApi: batch,
      connectivity: connectivity,
    );
    Get.put<ShoppingCheckoutStore>(store);
  });

  tearDown(() async {
    Get.reset();
    await connectivity.dispose();
  });

  Future<void> showCheckout(WidgetTester tester) async {
    await tester.pumpAppWidget(const ShoppingCheckoutScene(),
        wrapInScaffold: false);
    await tester.pumpAndSettle();
  }

  Future<void> openQuantity(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey<String>('checkout-qty-a')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
  }

  final input = find.byKey(const ValueKey<String>('checkout-qty-input'));
  final ok = find.descendant(
      of: find.byType(AlertDialog), matching: find.byType(FilledButton));

  testWidgets(
      'sửa số lượng rồi OK khi ô nhập đang focus: đóng popup không lỗi, mở lại được',
      (tester) async {
    await showCheckout(tester);
    for (final quantity in ['2,5', '3.75']) {
      await openQuantity(tester);
      await tester.enterText(input, quantity);
      await tester.tap(ok);
      // Vẽ cả frame popup đang đóng, trước khi route bị tháo khỏi cây widget.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsNothing);
      expect(store.items.single.quantity,
          double.parse(quantity.replaceAll(',', '.')));
    }
    expect(api.calls, 1);
    expect(batch.payloads, isEmpty);
    await store.submit();
    expect(batch.payloads.single.single['quantity'], 3.75);
    expect(batch.payloads.single.single['unit'], 'kg');
    expect(batch.payloads.single.single['sourceShoppingItemVersion'], 3);
  });

  testWidgets(
      'đổi đơn vị rồi bàn phím làm popup dựng lại: giữ đơn vị đã chọn khi OK',
      (tester) async {
    addTearDown(tester.view.resetViewInsets);
    await showCheckout(tester);
    await openQuantity(tester);
    await tester.tap(find.widgetWithText(TextButton, 'kg'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('g (gram)'));
    await tester.pumpAndSettle();
    await tester.enterText(input, '250');
    tester.view.viewInsets = const FakeViewPadding(bottom: 200);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextButton, 'g'), findsOneWidget);
    await tester.tap(ok);
    await tester.pump();
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(store.items.single.quantity, 250);
    expect(store.items.single.unit, 'g');
    expect(batch.payloads, isEmpty);
  });

  for (final closeWithBack in [false, true]) {
    testWidgets(
        'huỷ sửa số lượng bằng ${closeWithBack ? 'Back' : 'nút Huỷ'}: không lỗi, giữ dữ liệu',
        (tester) async {
      await showCheckout(tester);
      await openQuantity(tester);
      await tester.enterText(input, '99');
      if (closeWithBack) {
        Navigator.of(tester.element(input)).pop();
      } else {
        final cancel =
            MaterialLocalizations.of(tester.element(input)).cancelButtonLabel;
        await tester.tap(find.widgetWithText(TextButton, cancel));
      }
      await tester.pump();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(store.items.single.quantity, 1);
      expect(batch.payloads, isEmpty);
      await openQuantity(tester);
      expect(tester.widget<TextField>(input).controller!.text, '1');
      Navigator.of(tester.element(input)).pop();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
