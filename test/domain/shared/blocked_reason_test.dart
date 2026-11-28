import 'package:flutter_test/flutter_test.dart';
import 'package:smart_kitchen_mobile/domain/shared/blocked_reason.dart';

void main() {
  test('bỏ mã kỹ thuật allergen_derivation khỏi lý do chặn', () {
    expect(
      displayBlockedReason(
          'Dị ứng chưa kiểm chứng (allergen_derivation=UNVERIFIED)'),
      'Dị ứng chưa kiểm chứng',
    );
  });

  test('giữ nguyên lý do bình thường', () {
    expect(displayBlockedReason('Vi phạm dị ứng: tôm (hải sản)'),
        'Vi phạm dị ứng: tôm (hải sản)');
  });

  test('rỗng hoặc null → null để dùng câu mặc định', () {
    expect(displayBlockedReason(null), isNull);
    expect(displayBlockedReason('  '), isNull);
  });
}
