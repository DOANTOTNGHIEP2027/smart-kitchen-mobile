import 'package:dio/dio.dart';

import '../network/api_exception.dart';
import '../network/api_response.dart';
import '../network/dio_client.dart';

class InventoryQuickActionResult {
  const InventoryQuickActionResult({
    required this.itemId,
    required this.itemName,
    required this.action,
    required this.applied,
    this.transactionReason,
  });

  final String itemId;
  final String itemName;
  final String action;
  final bool applied;
  final String? transactionReason;
}

InventoryQuickActionResult inventoryQuickActionResultFromJson(
  Map<String, dynamic> data,
) {
  return InventoryQuickActionResult(
    itemId: data['itemId'] as String,
    itemName: data['itemName'] as String,
    action: data['action'] as String,
    applied: data['applied'] as bool,
    transactionReason: data['transactionReason'] as String?,
  );
}

/// Kết quả "Đã dùng hết / Bỏ hết" món đã hết hạn của một thông báo (#139).
class ExpiredQuickActionResult {
  const ExpiredQuickActionResult({
    required this.action,
    required this.appliedNames,
    required this.skippedCount,
    required this.remainingExpiringCount,
  });

  final String action;

  /// Tên các món lần bấm này thực sự xử lý (rỗng khi bấm lại).
  final List<String> appliedNames;

  /// Món đã không còn trong kho từ trước (xử lý rồi / không thuộc hộ).
  final int skippedCount;

  /// Món chưa hết hạn trong thông báo — KHÔNG bị xử lý, vẫn trong kho.
  final int remainingExpiringCount;
}

ExpiredQuickActionResult expiredQuickActionResultFromJson(
  Map<String, dynamic> data,
) {
  final applied = (data['applied'] as List<dynamic>? ?? const <dynamic>[])
      .map((raw) => (raw as Map)['itemName']?.toString() ?? '')
      .where((name) => name.isNotEmpty)
      .toList(growable: false);
  return ExpiredQuickActionResult(
    action: data['action'] as String,
    appliedNames: applied,
    skippedCount: (data['skippedCount'] as num?)?.toInt() ?? 0,
    remainingExpiringCount:
        (data['remainingExpiringCount'] as num?)?.toInt() ?? 0,
  );
}

abstract interface class QuickActionApi {
  /// [notificationId] (uuid hộp thư) → server đánh dấu thông báo đó đã xử lý.
  Future<InventoryQuickActionResult> apply({
    required String itemId,
    required String action,
    String? notificationId,
  });
}

/// `POST /api/v1/inventory-items/expired-quick-action` (#139): xử lý mọi món
/// ĐÃ hết hạn trong thông báo [notificationId]; món sắp hết hạn không bị đụng.
abstract interface class ExpiredQuickActionApi {
  Future<ExpiredQuickActionResult> applyExpired({
    required String notificationId,
    required String action,
  });
}

class QuickActionApiImpl implements QuickActionApi, ExpiredQuickActionApi {
  QuickActionApiImpl(DioClient client) : _dio = client.dio;

  /// Isolate nền (Amendment #134 A3): Dio tối giản, KHÔNG `DioClient.build()`
  /// (TokenRefreshInterceptor dùng GetX).
  QuickActionApiImpl.withDio(Dio dio) : _dio = dio;

  final Dio _dio;

  /// [options] mang header `Authorization` + timeout phụ, [cancelToken] cắt
  /// ngân sách tổng — chỉ isolate nền truyền (A3/A4).
  @override
  Future<InventoryQuickActionResult> apply({
    required String itemId,
    required String action,
    String? notificationId,
    Options? options,
    CancelToken? cancelToken,
  }) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/api/v1/inventory-items/$itemId/quick-action',
        data: <String, dynamic>{
          'action': action,
          if (notificationId != null) 'notificationId': notificationId,
        },
        options: options,
        cancelToken: cancelToken,
      );
      final envelope = ApiResponse<Map<String, dynamic>>.fromJson(
        response.data ?? const <String, dynamic>{},
        (Object? value) => Map<String, dynamic>.from(value! as Map),
      );
      if (!envelope.success || envelope.data == null) {
        throw ServerException('ERR_UNKNOWN', 'Invalid success envelope');
      }
      final data = envelope.data!;
      return inventoryQuickActionResultFromJson(data);
    } on DioException catch (error) {
      final mapped = error.error;
      throw mapped is ApiException
          ? mapped
          : ServerException('ERR_UNKNOWN', 'Unexpected response');
    }
  }

  @override
  Future<ExpiredQuickActionResult> applyExpired({
    required String notificationId,
    required String action,
  }) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/api/v1/inventory-items/expired-quick-action',
        data: <String, dynamic>{
          'notificationId': notificationId,
          'action': action,
        },
      );
      final envelope = ApiResponse<Map<String, dynamic>>.fromJson(
        response.data ?? const <String, dynamic>{},
        (Object? value) => Map<String, dynamic>.from(value! as Map),
      );
      if (!envelope.success || envelope.data == null) {
        throw ServerException('ERR_UNKNOWN', 'Invalid success envelope');
      }
      return expiredQuickActionResultFromJson(envelope.data!);
    } on DioException catch (error) {
      final mapped = error.error;
      throw mapped is ApiException
          ? mapped
          : ServerException('ERR_UNKNOWN', 'Unexpected response');
    }
  }
}
