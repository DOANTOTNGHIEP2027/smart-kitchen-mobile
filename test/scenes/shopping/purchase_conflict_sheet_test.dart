import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:smart_kitchen_mobile/data/auth/token_storage.dart';
import 'package:smart_kitchen_mobile/data/network/api_exception.dart';
import 'package:smart_kitchen_mobile/data/network/dio_client.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/data/shopping_conflict_api.dart';
import 'package:smart_kitchen_mobile/scenes/shopping/widgets/purchase_conflict_sheet.dart';

import '../../helpers/pump_app.dart';

class _FakeConflictApi extends ShoppingConflictApi {
  _FakeConflictApi() : super(DioClient.build(tokenStorage: TokenStorage()));
  final List<String> dismissed = <String>[];
  ApiException? dismissError;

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
