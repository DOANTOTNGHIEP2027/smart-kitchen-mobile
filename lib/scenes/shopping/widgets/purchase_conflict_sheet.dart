import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../constants/app_dimens.dart';
import '../../../data/network/dio_client.dart';
import '../../../routing/app_routes.dart';
import '../../../stores/session_store.dart';
import '../../../utils/l10n_x.dart';
import '../../../widgets/buttons/app_button.dart';
import '../data/shopping_conflict_api.dart';
import 'price_capture_sheet.dart';

/// Thông báo `SHOPPING_PURCHASE_CONFLICT`: lần tick "đã mua" lúc offline bị mất
/// (người khác mua trước, hoặc món đã bị xoá). Hai lựa chọn:
/// - "Tôi đã lỡ mua" → nhập giá → BE tạo dòng ĐÃ MUA riêng (không đụng dòng
///   người mua trước) → mở checkout như thường (gợi ý hạn, cất vào kho).
/// - "Chưa mua, huỷ" → đóng.
///
/// [data] là data của thông báo — mang đủ tên/số lượng/đơn vị vì dòng gốc có
/// thể đã không còn.
Future<void> showPurchaseConflictSheet(
  BuildContext context,
  Map<String, String> data, {
  String? body,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => PurchaseConflictSheet(data: data, body: body),
  );
}

class PurchaseConflictSheet extends StatefulWidget {
  const PurchaseConflictSheet({super.key, required this.data, this.body, this.api});

  final Map<String, String> data;
  final String? body;

  /// Test inject; mặc định dựng từ `DioClient` đã đăng ký.
  final ShoppingConflictApi? api;

  @override
  State<PurchaseConflictSheet> createState() => _PurchaseConflictSheetState();
}

class _PurchaseConflictSheetState extends State<PurchaseConflictSheet> {
  bool _saving = false;
  String? _error;

  String get _name => widget.data['name'] ?? '';

  Future<void> _boughtAnyway() async {
    if (_saving) return;
    final enteredPrice = await showModalBottomSheet<double>(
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
      final api = widget.api ?? ShoppingConflictApi(Get.find<DioClient>());
      await api.extraPurchase(
        householdId: householdId,
        name: _name,
        quantity: quantity,
        unit: unit.toLowerCase(),
        category: widget.data['category'],
        // Giá vừa nhập; bỏ qua thì dùng giá đã nhập lúc tick offline (nếu có).
        price: enteredPrice ?? double.tryParse(widget.data['price'] ?? ''),
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      // Dòng mới là ĐÃ MUA chưa cất kho → checkout preview có nó, kèm gợi ý hạn.
      Get.toNamed(AppRoutes.shoppingCheckout);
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
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(AppDimens.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.shoppingConflictTitle, style: theme.textTheme.titleMedium),
            const SizedBox(height: AppDimens.sm),
            Text(widget.body ?? _name, style: theme.textTheme.bodyMedium),
            if (_error != null) ...[
              const SizedBox(height: AppDimens.sm),
              Text(
                _error!,
                key: const ValueKey('purchase-conflict-error'),
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
              ),
            ],
            const SizedBox(height: AppDimens.md),
            AppButton(
              key: const ValueKey('purchase-conflict-bought'),
              label: l10n.shoppingConflictBoughtAnyway,
              isLoading: _saving,
              onPressed: _saving ? null : _boughtAnyway,
            ),
            const SizedBox(height: AppDimens.sm),
            TextButton(
              key: const ValueKey('purchase-conflict-not-bought'),
              onPressed: _saving ? null : () => Navigator.of(context).pop(),
              child: Text(l10n.shoppingConflictNotBought),
            ),
          ],
        ),
      ),
    );
  }
}
