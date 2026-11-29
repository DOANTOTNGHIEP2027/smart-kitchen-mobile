import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_kitchen_mobile/widgets/inputs/expiry_date_chip.dart';

import '../helpers/pump_app.dart';

void main() {
  testWidgets('ngày cũ hơn mốc đầu của lịch (hoá đơn cũ) → vẫn mở được lịch để sửa',
      (tester) async {
    DateTime? picked;
    await tester.pumpAppWidget(ExpiryDateChip(
      date: DateTime(2019, 3, 6),
      suggested: true,
      onChanged: (d) => picked = d,
    ));

    await tester.tap(find.byKey(const ValueKey<String>('expiry-date-chip')));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(DatePickerDialog), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(picked, DateTime(2019, 3, 6));
  });
}
