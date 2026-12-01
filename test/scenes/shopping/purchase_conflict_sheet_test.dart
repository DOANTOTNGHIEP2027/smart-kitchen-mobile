import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:smart_kitchen_mobile/data/auth/token_storage.dart';
import 'package:smart_kitchen_mobile/data/network/api_exception.dart';
import 'package:smart_kitchen_mobile/data/network/dio_client.dart';
import 'package:smart_kitchen_mobile/domain/auth/auth_refresh_usecase.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/domain/shopping_item.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/widgets/price_capture_sheet.dart';
import 'package:smart_kitchen_mobile/stores/session_store.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/data/shopping_conflict_api.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/widgets/purchase_conflict_sheet.dart';

import '../../helpers/pump_app.dart';

class _FakeConflictApi extends ShoppingConflictApi {
  _FakeConflictApi() : super(DioClient.build(tokenStorage: TokenStorage()));
  final List<String> dismissed = <String>[];
  ApiException? dismissError;
  final List<double?> purchasedPrices = <double?>[];

  @override
  Future<ShoppingItem> extraPurchase({
    required String householdId,
    required String name,
    required double quantity,
    required String unit,
    String? category,
    double? price,
    String? conflictId,
    String? firstBuyerId,
  }) async {
    purchasedPrices.add(price);
    return ShoppingItem(
      id: 'new', householdId: householdId, name: name, quantity: quantity, unit: unit,
      displayQuantity: quantity, displayUnit: unit, status: ShoppingItemStatus.completed,
      source: ShoppingItemSource.manual, version: 0, createdAt: DateTime.utc(2026, 11, 29),
      updatedAt: DateTime.utc(2026, 11, 29), syncStatus: ShoppingSyncStatus.synced,
    );
  }

  @override
  Future<void> dismiss(String conflictId) async {
    if (dismissError != null) throw dismissError!;
    dismissed.add(conflictId);
  }
}

void main() {
  setUp(Get.reset);

  const data = <String, String>{
    'conflictId': 'c1',
    'reason': 'REMOVED',
    'name': 'Sữa',
    'quantity': '1',
    'unit': 'PIECE',
  };

  testWidgets('thông báo đã xử lý → chỉ báo kết quả, không còn 2 nút', (tester) async {
    await tester.pumpAppWidget(
      PurchaseConflictSheet(data: data, resolution: kConflictBought, api: _FakeConflictApi()),
    );

    expect(find.byKey(const ValueKey('purchase-conflict-resolved')), findsOneWidget);
    expect(find.byKey(const ValueKey('purchase-conflict-bought')), findsNothing);
    expect(find.byKey(const ValueKey('purchase-conflict-not-bought')), findsNothing);
  });

  testWidgets('popup viết hoa tên trong thông báo, không đổi từ chứa chuỗi con', (tester) async {
    await tester.pumpAppWidget(PurchaseConflictSheet(
      data: const {
        'conflictId': 'c1',
        'reason': 'REMOVED',
        'name': 'cá',
        'quantity': '1',
        'unit': 'PIECE',
      },
      body: 'Mặt hàng cá đã bị xoá, các món còn lại vẫn giữ.',
      api: _FakeConflictApi(),
    ));
    expect(find.text('Mặt hàng Cá đã bị xoá, các món còn lại vẫn giữ.'), findsOneWidget);
  });

  testWidgets('món đã bị xoá: "đã lỡ mua" KHÔNG hỏi giá lại, dùng giá lúc offline, hiện popup đã thêm',
      (tester) async {
    Get.put<SessionStore>(
      SessionStore(TokenStorage(), AuthRefreshUseCase(Dio(BaseOptions(baseUrl: 'https://test.local'))))
        ..applyHouseholdContext(householdId: 'h1', role: 'MEMBER'),
    );
    final api = _FakeConflictApi();
    await tester.pumpAppWidget(Builder(
      builder: (context) => TextButton(
        onPressed: () => showModalBottomSheet<void>(
          context: context,
          builder: (_) => PurchaseConflictSheet(
            data: const <String, String>{...data, 'price': '25000'},
            api: api,
          ),
        ),
        child: const Text('open'),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('purchase-conflict-bought')));
    await tester.pumpAndSettle();

    expect(find.byType(PriceCaptureSheet), findsNothing);
    expect(api.purchasedPrices, <double?>[25000]);
    expect(find.byKey(const ValueKey('purchase-conflict-added')), findsOneWidget);
  });

  testWidgets('"Chưa mua" gửi dismiss theo conflictId', (tester) async {
    final api = _FakeConflictApi();
    await tester.pumpAppWidget(PurchaseConflictSheet(data: data, api: api));

    await tester.tap(find.byKey(const ValueKey('purchase-conflict-not-bought')));
    await tester.pumpAndSettle();

    expect(api.dismissed, <String>['c1']);
  });

  testWidgets('"Chưa mua" nhưng lần trước đã "đã lỡ mua" (409) → hiện đã xử lý', (tester) async {
    final api = _FakeConflictApi()
      ..dismissError = BusinessException('ERR_SHOP_CONFLICT_RESOLVED', 'resolved');
    await tester.pumpAppWidget(PurchaseConflictSheet(data: data, api: api));

    await tester.tap(find.byKey(const ValueKey('purchase-conflict-not-bought')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('purchase-conflict-resolved')), findsOneWidget);
    expect(find.byKey(const ValueKey('purchase-conflict-bought')), findsNothing);
  });
}
