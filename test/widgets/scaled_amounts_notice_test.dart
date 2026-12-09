import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_kitchen_mobile/widgets/scaled_amounts_notice.dart';

import '../helpers/pump_app.dart';

void main() {
  testWidgets('hiện khi số người khác công thức gốc', (tester) async {
    await tester.pumpAppWidget(const ScaledAmountsNotice(servings: 6, base: 4));
    expect(
        find.text('Lượng đã tính cho 6 người (công thức gốc 4 người). '
            'Gia vị, nước và dầu nên nêm, chỉnh lại theo thực tế.'),
        findsOneWidget);
  });

  testWidgets('không hiện khi chưa quy hoặc thiếu số liệu', (tester) async {
    for (final pair in <List<int?>>[<int?>[4, 4], <int?>[null, 4], <int?>[6, null]]) {
      await tester.pumpAppWidget(ScaledAmountsNotice(servings: pair[0], base: pair[1]));
      expect(find.byKey(const ValueKey<String>('scaled-amounts-notice')), findsNothing);
    }
  });
}
