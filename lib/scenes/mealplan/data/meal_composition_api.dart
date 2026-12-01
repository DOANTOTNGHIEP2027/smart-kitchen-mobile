import 'package:dio/dio.dart';

import '../../../data/network/api_exception.dart';
import '../../../data/network/dio_client.dart';
import '../domain/meal_composition.dart';

class MealCompositionApi {
  MealCompositionApi(this._client);
  final DioClient _client;
  String _base(String pid, String sid) => '/api/v1/meal-plans/$pid/slots/$sid';
  Future<CompositionContext> context(String pid, String sid) =>
      _unwrap(() async {
        final res = await _client.dio.get<Map<String, dynamic>>(
          '${_base(pid, sid)}/menu-context',
        );
        return CompositionContext.fromJson(
          res.data!['data'] as Map<String, dynamic>,
        );
      });

  /// Id người phụ thuộc + khách đã bỏ khỏi bữa (lưu ở server, dùng chung cho
  /// recipe-check, gợi ý món và bộ lọc dị ứng).
  Future<Set<String>> dinerExclusions(String pid, String sid) =>
      _unwrap(() async {
        final res = await _client.dio.get<Map<String, dynamic>>(
          '${_base(pid, sid)}/diner-exclusions',
        );
        final data = res.data!['data'] as Map<String, dynamic>;
        return {
          ...(data['excludedDependentIds'] as List? ?? const [])
              .map((e) => '$e'),
          ...(data['excludedGuestIds'] as List? ?? const []).map((e) => '$e'),
        };
      });
  Future<void> saveDinerExclusions(
    String pid,
    String sid, {
    required List<String> dependents,
    required List<String> guests,
  }) =>
      _unwrap(() async {
        await _client.dio.put<Map<String, dynamic>>(
          '${_base(pid, sid)}/diner-exclusions',
          data: <String, dynamic>{
            'excludedDependentIds': dependents,
            'excludedGuestIds': guests,
          },
        );
      });
  Future<CompositionReceipt> read(String pid, String sid, String requestId) =>
      _unwrap(() async {
        final res = await _client.dio.get<Map<String, dynamic>>(
          '${_base(pid, sid)}/menu-generations/$requestId',
        );
        return CompositionReceipt.fromJson(
          res.data!['data'] as Map<String, dynamic>,
        );
      });
  Future<CompositionReceipt> generate(
    String pid,
    String sid, {
    required String requestId,
    required int version,
    required bool replaceExisting,
    required List<String> dependents,
    required List<String> guests,
    List<String>? dietTargets,
  }) =>
      _unwrap(() async {
        final res = await _client.dio.post<Map<String, dynamic>>(
          '${_base(pid, sid)}/menu-generations',
          options: Options(receiveTimeout: const Duration(seconds: 25)),
          data: <String, dynamic>{
            'requestId': requestId,
            'expectedMenuVersion': version,
            'replaceExisting': replaceExisting,
            'dependentIds': dependents,
            'guestIds': guests,
            if (dietTargets != null) 'dietTargetDinerIds': dietTargets,
          },
        );
        return CompositionReceipt.fromJson(
          res.data!['data'] as Map<String, dynamic>,
        );
      });
  Future<T> _unwrap<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on DioException catch (e) {
      if (e.error is ApiException) throw e.error! as ApiException;
      throw NetworkException();
    }
  }
}
