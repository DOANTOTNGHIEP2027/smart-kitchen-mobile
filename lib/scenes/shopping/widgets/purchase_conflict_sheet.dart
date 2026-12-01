import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../constants/app_dimens.dart';
import '../../../data/network/api_exception.dart';
import '../../../data/network/dio_client.dart';
import '../../../data/notification/notification_routing.dart';
import '../../../routing/app_routes.dart';
import '../../../stores/notification_store.dart';
import '../../../stores/session_store.dart';
import '../../../utils/l10n_x.dart';
import '../../../utils/text_format.dart';
import '../../../widgets/buttons/app_button.dart';
import '../../notifications/notification_navigation.dart';
import '../data/shopping_conflict_api.dart';
import 'price_capture_sheet.dart';

/// Kết quả chọn của thông báo xung đột (khớp `user_notifications.resolution`).
const String kConflictBought = 'BOUGHT';
const String kConflictNotBought = 'NOT_BOUGHT';

/// Thông báo `SHOPPING_PURCHASE_CONFLICT`: lần tick "đã mua" lúc offline bị mất
/// (người khác mua trước, món đã bị xoá, hoặc danh sách tuần đã đóng). Hai
/// lựa chọn, mỗi thông báo chỉ chọn được MỘT lần (BE chặn theo `conflictId`):
/// - "Tôi đã lỡ mua" → BE tạo dòng ĐÃ MUA riêng (không đụng dòng người mua
///   trước). Người khác mua trước → nhập giá → mở checkout như thường (gợi ý
///   hạn, cất kho). Món đã bị xoá / danh sách đã đóng → KHÔNG hỏi giá lại
///   (dùng giá đã nhập lúc offline) → popup "đã thêm vào danh sách đi chợ" +
///   OK → tab Đi chợ.
/// - "Chưa mua, huỷ" → ghi kết quả, đóng.
///
/// [data] là data của thông báo — mang đủ tên/số lượng/đơn vị vì dòng gốc có
/// thể đã không còn. [resolution]: kết quả đã chọn (từ hộp thư), nếu có.
Future<void> showPurchaseConflictSheet(
  BuildContext context,
  Map<String, String> data, {
  String? body,
  String? resolution,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) =>
        PurchaseConflictSheet(data: data, body: body, resolution: resolution),
  );
}

class PurchaseConflictSheet extends StatefulWidget {
  const PurchaseConflictSheet({
    super.key,
    required this.data,
    this.body,
    this.resolution,
    this.api,
  });

  final Map<String, String> data;
  final String? body;
  final String? resolution;

  /// Test inject; mặc định dựng từ `DioClient` đã đăng ký.
  final ShoppingConflictApi? api;

  @override
  State<PurchaseConflictSheet> createState() => _PurchaseConflictSheetState();
}

class _PurchaseConflictSheetState extends State<PurchaseConflictSheet> {
  bool _saving = false;
  String? _error;
  String? _resolution;

  String get _name => widget.data['name'] ?? '';
  String get _displayBody {
    final body = widget.body;
    if (body == null) return capitalizeFirst(_name);
    if (_name.isEmpty) return body;
    // Chỉ định dạng tên hàng, không đổi các từ khác trong thông báo.
    final name = RegExp(
      r'(?<![\p{L}\p{M}\p{N}])' +
          RegExp.escape(_name) +
          r'(?![\p{L}\p{M}\p{N}])',
      caseSensitive: false,
      unicode: true,
    );
    return body.replaceAllMapped(name, (match) => capitalizeFirst(match[0]!));
  }
  String? get _conflictId => widget.data['conflictId'];

  /// Món không còn trong danh sách (bị xoá / tuần đã đóng) → sau khi lưu chỉ
  /// báo "đã thêm", không mở checkout.
  bool get _itemGone {
    final reason = widget.data['reason'];
    return reason == 'REMOVED' || reason == 'LIST_CLOSED';
  }

  ShoppingConflictApi get _api =>
      widget.api ?? ShoppingConflictApi(Get.find<DioClient>());

  @override
  void initState() {
    super.initState();
    final conflictId = _conflictId;
    _resolution = widget.resolution ??
        (conflictId != null && Get.isRegistered<NotificationStore>()
            ? Get.find<NotificationStore>().resolutionOf(conflictId)
            : null);
  }

  void _markResolved(String resolution) {
    final conflictId = _conflictId;
    if (conflictId != null && Get.isRegistered<NotificationStore>()) {
      Get.find<NotificationStore>().markResolved(conflictId, resolution);
    }
  }

  Future<void> _boughtAnyway() async {
    if (_saving || _resolution != null) return;
    // Món đã bị xoá / danh sách đã đóng: không hỏi giá lại — dùng giá đã nhập
    // lúc tick offline (data.price), người dùng đã nhập một lần rồi.
    final enteredPrice = _itemGone
        ? null
        : await showModalBottomSheet<double>(
            context: context,
            isScrollControlled: true,
            builder: (_) => PriceCaptureSheet(itemName: _name),
          );
    if (!mounted) return;
    final householdId = Get.isRegistered<SessionStore>()
        ? Get.find<SessionStore>().householdId
        : null;
    final quantity = double.tryParse(widget.data['quantity'] ?? '');
    final unit = widget.data['unit'];
    if (householdId == null || quantity == null || unit == null || _name.isEmpty) {
      setState(() => _error = context.l10n.shoppingConflictSaveFailed);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _api.extraPurchase(
        householdId: householdId,
        name: _name,
        quantity: quantity,
        unit: unit.toLowerCase(),
        category: widget.data['category'],
        // Giá vừa nhập; bỏ qua thì dùng giá đã nhập lúc tick offline (nếu có).
        price: enteredPrice ?? double.tryParse(widget.data['price'] ?? ''),
        conflictId: _conflictId,
        firstBuyerId: widget.data['completedBy'],
      );
      _markResolved(kConflictBought);
      if (!mounted) return;
      final navigator = Navigator.of(context);
      navigator.pop();
      if (_itemGone) {
        await _showAddedDialog(navigator.context);
      } else {
        // Dòng mới là ĐÃ MUA chưa cất kho → checkout preview có nó, kèm gợi ý hạn.
        Get.toNamed(AppRoutes.shoppingCheckout);
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.code == 'ERR_SHOP_CONFLICT_RESOLVED') {
        // Đã chọn "chưa mua" ở lần trước / máy khác.
        _markResolved(kConflictNotBought);
        setState(() {
          _saving = false;
          _resolution = kConflictNotBought;
        });
        return;
      }
      setState(() {
        _saving = false;
        _error = context.l10n.shoppingConflictSaveFailed;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = context.l10n.shoppingConflictSaveFailed;
        });
      }
    }
  }

  /// Popup trên màn (không phải thông báo): món đã được thêm vào danh sách đi
  /// chợ dưới dạng đã mua → OK → tab Đi chợ.
  Future<void> _showAddedDialog(BuildContext hostContext) async {
    if (!hostContext.mounted) return;
    final l10n = hostContext.l10n;
    await showDialog<void>(
      context: hostContext,
      builder: (dialogContext) => AlertDialog(
        key: const ValueKey('purchase-conflict-added'),
        title: Text(l10n.shoppingConflictAddedTitle),
        content: Text(l10n.shoppingConflictAddedBody(capitalizeFirst(_name))),
        actions: [
          TextButton(
            key: const ValueKey('purchase-conflict-added-ok'),
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(l10n.shoppingConflictOk),
          ),
        ],
      ),
    );
    openNotificationTarget(NotificationTarget.shopping);
  }

  Future<void> _notBought() async {
    if (_saving) return;
    final conflictId = _conflictId;
    if (conflictId == null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _api.dismiss(conflictId);
      _markResolved(kConflictNotBought);
      if (mounted) Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.code == 'ERR_SHOP_CONFLICT_RESOLVED') {
        // Lần trước đã chọn "đã lỡ mua".
        _markResolved(kConflictBought);
        setState(() {
          _saving = false;
          _resolution = kConflictBought;
        });
        return;
      }
      setState(() {
        _saving = false;
        _error = context.l10n.shoppingConflictSaveFailed;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = context.l10n.shoppingConflictSaveFailed;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final resolution = _resolution;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(AppDimens.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.shoppingConflictTitle, style: theme.textTheme.titleMedium),
            const SizedBox(height: AppDimens.sm),
            Text(_displayBody, style: theme.textTheme.bodyMedium),
            if (_error != null) ...[
              const SizedBox(height: AppDimens.sm),
              Text(
                _error!,
                key: const ValueKey('purchase-conflict-error'),
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
              ),
            ],
            const SizedBox(height: AppDimens.md),
            if (resolution != null) ...[
              // Mỗi thông báo chỉ chọn được một lần — đã chọn thì chỉ báo kết quả.
              Text(
                resolution == kConflictBought
                    ? l10n.shoppingConflictResolvedBought
                    : l10n.shoppingConflictResolvedNotBought,
                key: const ValueKey('purchase-conflict-resolved'),
                style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: AppDimens.sm),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(l10n.shoppingConflictOk),
              ),
            ] else ...[
              AppButton(
                key: const ValueKey('purchase-conflict-bought'),
                label: l10n.shoppingConflictBoughtAnyway,
                isLoading: _saving,
                onPressed: _saving ? null : _boughtAnyway,
              ),
              const SizedBox(height: AppDimens.sm),
              TextButton(
                key: const ValueKey('purchase-conflict-not-bought'),
                onPressed: _saving ? null : _notBought,
                child: Text(l10n.shoppingConflictNotBought),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
