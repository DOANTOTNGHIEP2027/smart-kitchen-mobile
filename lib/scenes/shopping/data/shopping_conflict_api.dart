import 'package:dio/dio.dart';

import '../../../data/network/api_exception.dart';
import '../../../data/network/dio_client.dart';
import '../domain/shopping_item.dart';
import 'shopping_mapper.dart';

/// Xung đột tick "đã mua" lúc offline: ai đồng bộ trước thắng, người sau được
/// hỏi "đã lỡ mua / chưa mua". Tách khỏi `ShoppingApi` vì đây là luồng phụ.
class ShoppingConflictApi {
  ShoppingConflictApi(this._client);
  final DioClient _client;

  /// Báo lần tick bị mất → BE ghi hộp thư + push cho chính mình.
  /// [reason]: `TAKEN` (người khác mua trước) | `REMOVED` (món đã bị xoá).
  Future<void> report(Map<String, dynamic> payload) => _unwrap(() async {
        await _client.dio.post<void>(
          '/api/v1/shopping/purchase-conflicts',
          data: payload,
        );
      });

  /// "Đã lỡ mua": tạo dòng ĐÃ MUA riêng của mình (giá của mình) — không đụng
  /// dòng người mua trước. Sau đó checkout như thường để cất kho.
  Future<ShoppingItem> extraPurchase({
    required String householdId,
    required String name,
    required double quantity,
    required String unit,
    String? category,
    double? price,
  }) =>
      _unwrap(() async {
        final response = await _client.dio.post<Map<String, dynamic>>(
          '/api/v1/shopping/items/extra-purchase',
          data: <String, dynamic>{
            'name': name,
            'quantity': quantity,
            'unit': unit,
            if (category != null) 'category': category,
            if (price != null) 'price': price,
            if (price != null) 'currency': 'VND',
          },
        );
        final data = response.data?['data'];
        if (data is! Map) {
          throw ServerException('ERR_UNKNOWN', 'Invalid success envelope');
        }
        return shoppingItemFromJson(Map<String, dynamic>.from(data), householdId);
      });

  Future<T> _unwrap<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on DioException catch (e) {
      throw e.error as ApiException? ??
          ServerException('ERR_UNKNOWN', 'Unexpected response');
    }
  }
}
