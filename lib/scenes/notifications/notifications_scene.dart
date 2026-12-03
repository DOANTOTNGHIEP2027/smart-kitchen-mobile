import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:get/get.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../constants/app_colors_extension.dart';
import '../../constants/app_dimens.dart';
import '../../data/network/api_exception.dart';
import '../../data/notification/app_notification.dart';
import '../../data/notification/notification_routing.dart';
import '../../data/notification/push_gateway.dart';
import '../../l10n/app_localizations.dart';
import '../../stores/notification_store.dart';
import '../../utils/l10n_x.dart';
import '../../widgets/app_scaffold.dart';
import '../../widgets/cards/app_card.dart';
import '../../widgets/feature_banner.dart';
import '../../widgets/states/app_state_view.dart';
import '../../widgets/states/view_state.dart';
import '../mealplan/widgets/daily_attendance_sheet.dart';
import '../shopping/widgets/purchase_conflict_sheet.dart';
import 'notification_navigation.dart';
import 'widgets/expired_items_confirm_sheet.dart';

/// Hộp thư thông báo (fcm-notification-flow.md §8, N4; #201 đọc từ server).
class NotificationsScene extends StatefulWidget {
  const NotificationsScene({super.key});

  @override
  State<NotificationsScene> createState() => _NotificationsSceneState();
}

class _NotificationsSceneState extends State<NotificationsScene> {
  late final NotificationStore _store = Get.find<NotificationStore>();

  @override
  void initState() {
    super.initState();
    unawaited(_store.refresh());
  }

  void _open(AppNotification notification) {
    unawaited(_store.markRead(notification.id));
    final invite = notification.target == NotificationTarget.attendanceInvite
        ? attendanceInviteOf(notification.data)
        : null;
    if (invite != null) {
      unawaited(showDailyAttendanceSheet(context,
          planId: invite.planId, date: invite.date));
      return;
    }
    if (notification.target == NotificationTarget.purchaseConflict) {
      unawaited(showPurchaseConflictSheet(context, notification.data,
          body: notification.body, resolution: notification.resolution));
      return;
    }
    if (notification.target != NotificationTarget.notifications) {
      openNotificationTarget(notification.target,
          data: notification.data, type: notification.type);
    }
  }

  /// "Đã dùng"/"Bỏ đi" ngay trong hộp thư; lỗi → snackbar, nút vẫn còn.
  Future<void> _quickAction(AppNotification notification, String action) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final error = await _store.applyQuickAction(notification.id, action);
    if (error == null) return;
    messenger.showSnackBar(SnackBar(
      content: Text(error is NetworkException
          ? l10n.notificationNoNetwork
          : l10n.notificationActionFailed),
    ));
  }

  /// "Đã dùng hết / Bỏ hết" món đã hết hạn (#139): xác nhận danh sách trước,
  /// thành công → snackbar tóm tắt đúng các món server đã xử lý.
  Future<void> _expiredQuickAction(
      AppNotification notification, String action, List<String> names) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final confirmed = await showExpiredItemsConfirmSheet(context,
        action: action, names: names);
    if (!confirmed) return;
    final outcome =
        await _store.applyExpiredQuickAction(notification.id, action);
    final error = outcome.error;
    final result = outcome.result;
    final String message;
    if (error != null) {
      message = error is NetworkException
          ? l10n.notificationNoNetwork
          : l10n.notificationActionFailed;
    } else if (result == null) {
      return;
    } else if (result.appliedNames.isEmpty) {
      message = l10n.notificationExpiredNothing;
    } else {
      final count = result.appliedNames.length;
      final listed = result.appliedNames.join(', ');
      final done = action == 'MARK_USED'
          ? l10n.notificationExpiredDoneMarkUsed(count, listed)
          : l10n.notificationExpiredDoneDiscard(count, listed);
      message = result.skippedCount == 0
          ? done
          : '$done. ${l10n.notificationExpiredSkipped(result.skippedCount)}';
    }
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final store = _store;
    final l10n = context.l10n;
    return AppScaffold(
      title: l10n.notificationsTitle,
      actions: <Widget>[
        Observer(
          builder: (_) => TextButton(
            key: const ValueKey<String>('notifications-mark-all-read'),
            onPressed: store.unreadCount == 0
                ? null
                : () => unawaited(store.markAllRead()),
            child: Text(l10n.notificationsMarkAllRead),
          ),
        ),
      ],
      body: Observer(builder: (_) {
        final state = store.listState;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            NotificationPermissionBanner(store: store),
            if (store.registrationError != null)
              FeatureBanner(
                key: const ValueKey<String>('notifications-registration-error'),
                message: l10n.notificationRegistrationFailed,
                isError: false,
                margin: const EdgeInsets.fromLTRB(
                    AppDimens.md, AppDimens.sm, AppDimens.md, 0),
              ),
            // Có dữ liệu cũ/lạc quan mà tải lại lỗi → banner, không thay list.
            if (state is SuccessState<List<AppNotification>> &&
                store.inboxError != null)
              FeatureBanner(
                key: const ValueKey<String>('notifications-load-error'),
                message: l10n.notificationsLoadFailed,
                margin: const EdgeInsets.fromLTRB(
                    AppDimens.md, AppDimens.sm, AppDimens.md, 0),
              ),
            if (store.actionError != null)
              FeatureBanner(
                key: const ValueKey<String>('notifications-action-error'),
                message: l10n.notificationsMarkReadFailed,
                margin: const EdgeInsets.fromLTRB(
                    AppDimens.md, AppDimens.sm, AppDimens.md, 0),
              ),
            Expanded(
              child: AppStateView<List<AppNotification>>(
                state: state,
                onRetry: () => unawaited(store.refresh()),
                emptyIcon: Icons.notifications_none_rounded,
                emptyMessage: l10n.notificationsEmpty,
                successBuilder: (_, items) => RefreshIndicator(
                  // Kéo để tải lại: ẩn ngay lỗi đánh dấu đã đọc.
                  onRefresh: () {
                    store.clearTransientWarnings();
                    return store.refresh();
                  },
                  child: ListView.separated(
                      key: const ValueKey<String>('notifications-list'),
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(AppDimens.md),
                      itemCount: items.length + (store.hasMore ? 1 : 0),
                      separatorBuilder: (_, __) =>
                          const SizedBox(height: AppDimens.sm),
                      itemBuilder: (_, i) => i == items.length
                          ? _LoadMoreFooter(store: store)
                          : _NotificationTile(
                              notification: items[i],
                              onTap: () => _open(items[i]),
                              store: store,
                              onQuickAction: (action) =>
                                  unawaited(_quickAction(items[i], action)),
                              onExpiredAction: (action, names) => unawaited(
                                  _expiredQuickAction(
                                      items[i], action, names)),
                            ),
                  ),
                ),
              ),
            ),
          ],
        );
      }),
    );
  }
}

/// Cuối danh sách: đang tải trang kế / lỗi + thử lại.
class _LoadMoreFooter extends StatelessWidget {
  const _LoadMoreFooter({required this.store});

  final NotificationStore store;

  @override
  Widget build(BuildContext context) => Observer(builder: (_) {
        if (store.loadMoreError == null) {
          // Footer chỉ được dựng khi cuộn gần cuối (ListView lười) → tải trang
          // kế ngay khi nó xuất hiện.
          if (!store.isLoadingMore) {
            WidgetsBinding.instance
                .addPostFrameCallback((_) => unawaited(store.loadMore()));
          }
          return const Padding(
            padding: EdgeInsets.all(AppDimens.md),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        return Column(
          key: const ValueKey<String>('notifications-load-more-error'),
          children: <Widget>[
            Text(context.l10n.notificationsLoadMoreFailed,
                textAlign: TextAlign.center),
            TextButton(
              onPressed: () => unawaited(store.loadMore()),
              child: Text(context.l10n.commonRetry),
            ),
          ],
        );
      });
}

/// Banner trạng thái quyền (§7.2).
class NotificationPermissionBanner extends StatelessWidget {
  const NotificationPermissionBanner({
    super.key,
    required this.store,
    this.openSettings = openAppSettings,
  });

  final NotificationStore store;

  /// Inject được để test nhánh "mở Cài đặt" (review #48 M3).
  final Future<bool> Function() openSettings;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Observer(builder: (_) {
      final (String? message, String? action, VoidCallback? onAction) =
          switch (store.permissionStatus) {
        NotificationPermissionStatus.granted => (null, null, null),
        NotificationPermissionStatus.notDetermined => (
            l10n.notificationPermissionNotDeterminedBanner,
            l10n.notificationPermissionEnable,
            store.requestPermission,
          ),
        NotificationPermissionStatus.denied => (
            l10n.notificationPermissionDeniedBanner,
            l10n.notificationPermissionEnable,
            () async {
              await store.requestPermission();
              // Vẫn `denied` = OS không hiện dialog (Android < 13) → mở Cài
              // đặt. `permanentlyDenied` = người dùng vừa bấm "Không cho
              // phép" → KHÔNG đẩy ngay vào Cài đặt (review v2 N-LOW-1).
              if (store.permissionStatus == NotificationPermissionStatus.denied) {
                await openSettings();
              }
            },
          ),
        NotificationPermissionStatus.permanentlyDenied => (
            l10n.notificationPermissionDeniedBanner,
            l10n.notificationOpenSettings,
            openSettings,
          ),
        NotificationPermissionStatus.unsupported => (
            l10n.notificationPermissionUnsupported,
            null,
            null,
          ),
      };
      if (message == null) return const SizedBox.shrink();
      final colors = context.appColors;
      return Container(
        key: ValueKey<String>('notifications-permission-${store.permissionStatus.name}'),
        margin: const EdgeInsets.fromLTRB(AppDimens.md, AppDimens.md, AppDimens.md, 0),
        padding: const EdgeInsets.symmetric(
            horizontal: AppDimens.md, vertical: AppDimens.sm),
        decoration: BoxDecoration(
          color: colors.warningSurface,
          borderRadius: BorderRadius.circular(AppDimens.radiusMd),
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(message,
                  style: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(color: colors.textPrimary)),
            ),
            if (action != null)
              TextButton(
                key: const ValueKey<String>('notifications-permission-action'),
                onPressed: store.isLoading ? null : onAction,
                child: Text(action),
              ),
          ],
        ),
      );
    });
  }
}

class _NotificationTile extends StatelessWidget {
  const _NotificationTile({
    required this.notification,
    required this.onTap,
    required this.store,
    required this.onQuickAction,
    required this.onExpiredAction,
  });

  final AppNotification notification;
  final VoidCallback onTap;
  final NotificationStore store;
  final ValueChanged<String> onQuickAction;

  /// (action, tên các món đã hết hạn sẽ xử lý) — nút hàng loạt (#139).
  final void Function(String action, List<String> names) onExpiredAction;

  /// Nhãn "đã xử lý": nói rõ đã xử lý món nào, không chung chung (#139).
  String _resolvedLabel(AppLocalizations l10n) {
    final name = notification.actionItemName;
    return switch (notification.resolution) {
      kResolutionMarkUsedAll => l10n.notificationResolvedMarkUsedAll,
      kResolutionDiscardAll => l10n.notificationResolvedDiscardAll,
      'MARK_USED' when name != null =>
        l10n.notificationResolvedMarkUsedItem(name),
      'DISCARD' when name != null => l10n.notificationResolvedDiscardItem(name),
      _ => l10n.notificationResolvedLabel,
    };
  }

  /// Cảnh báo còn món khác ngoài món vừa xử lý → mở Kho lọc sắp hết hạn.
  bool get _hasOtherItems =>
      notification.isBulkResolved ||
      (int.tryParse(notification.data['itemCount'] ?? '') ?? 0) > 1;

  Widget _quickActions(BuildContext context, AppLocalizations l10n) =>
      Observer(builder: (_) {
        final busy = store.isQuickActionBusy(notification.id);
        final expired = store.expiredItemNamesOf(notification);
        if (expired.isNotEmpty) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                spacing: AppDimens.sm,
                children: <Widget>[
                  OutlinedButton(
                    key: ValueKey<String>(
                        'notification-mark-used-all-${notification.id}'),
                    onPressed: busy
                        ? null
                        : () => onExpiredAction('MARK_USED', expired),
                    child: Text(
                        l10n.notificationActionMarkUsedAll(expired.length)),
                  ),
                  OutlinedButton(
                    key: ValueKey<String>(
                        'notification-discard-all-${notification.id}'),
                    onPressed:
                        busy ? null : () => onExpiredAction('DISCARD', expired),
                    child:
                        Text(l10n.notificationActionDiscardAll(expired.length)),
                  ),
                ],
              ),
              Text(l10n.notificationExpiredScopeHint(expired.length),
                  key: ValueKey<String>(
                      'notification-expired-hint-${notification.id}'),
                  style: Theme.of(context).textTheme.labelSmall),
            ],
          );
        }
        if (!notification.canQuickAction) return const SizedBox.shrink();
        final name = notification.actionItemName;
        return Wrap(
          spacing: AppDimens.sm,
          children: <Widget>[
            OutlinedButton(
              key: ValueKey<String>(
                  'notification-mark-used-${notification.id}'),
              onPressed: busy ? null : () => onQuickAction('MARK_USED'),
              child: Text(name == null
                  ? l10n.notificationActionMarkUsed
                  : l10n.notificationActionMarkUsedItem(name)),
            ),
            OutlinedButton(
              key: ValueKey<String>('notification-discard-${notification.id}'),
              onPressed: busy ? null : () => onQuickAction('DISCARD'),
              child: Text(name == null
                  ? l10n.notificationActionDiscard
                  : l10n.notificationActionDiscardItem(name)),
            ),
          ],
        );
      });

  IconData get _icon => switch (notification.target) {
        NotificationTarget.inventory => Icons.kitchen_outlined,
        NotificationTarget.mealPlan ||
        NotificationTarget.attendanceInvite =>
          Icons.restaurant_menu_rounded,
        NotificationTarget.shopping ||
        NotificationTarget.purchaseConflict =>
          Icons.shopping_cart_outlined,
        NotificationTarget.household => Icons.group_outlined,
        NotificationTarget.notifications => Icons.notifications_none_rounded,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final textTheme = Theme.of(context).textTheme;
    final unread = !notification.read;
    return AppCard(
      onTap: onTap,
      highlighted: unread,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(_icon,
              color: unread
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(context).colorScheme.onSurfaceVariant),
          const SizedBox(width: AppDimens.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  notification.title ?? l10n.notificationUntitled,
                  style: textTheme.bodyLarge?.copyWith(
                      fontWeight: unread ? FontWeight.w700 : FontWeight.w500),
                ),
                if (notification.body != null)
                  _ExpandableBody(
                      id: notification.id,
                      text: notification.body!,
                      style: textTheme.bodyMedium),
                Text(relativeTime(context, notification.receivedAt),
                    style: textTheme.labelSmall),
                // Thông báo chọn một lần (xung đột mua) đã xử lý.
                if (notification.isResolved)
                  Text(_resolvedLabel(l10n),
                      key: ValueKey<String>(
                          'notification-resolved-${notification.id}'),
                      style: textTheme.labelSmall?.copyWith(
                          color: Theme.of(context).colorScheme.primary,
                          fontWeight: FontWeight.w600)),
                // Hàng loạt chỉ đụng món đã hết hạn: nói rõ phần còn lại.
                if (notification.isBulkResolved)
                  Text(l10n.notificationBulkUntouchedNote,
                      key: ValueKey<String>(
                          'notification-untouched-${notification.id}'),
                      style: textTheme.labelSmall),
                if (notification.type == 'INVENTORY_EXPIRY_ALERT' &&
                    notification.isResolved &&
                    _hasOtherItems)
                  TextButton(
                    key: ValueKey<String>(
                        'notification-open-inventory-${notification.id}'),
                    onPressed: () => openNotificationTarget(
                        NotificationTarget.inventory,
                        data: notification.data,
                        type: notification.type),
                    child: Text(l10n.notificationOpenInventory),
                  ),
                // Sắp hết hạn: xử lý mặt hàng ngay tại hộp thư.
                if (notification.type == 'INVENTORY_EXPIRY_ALERT' &&
                    !notification.isResolved)
                  _quickActions(context, l10n),
              ],
            ),
          ),
          // Chấm chưa đọc — kèm chữ đậm + thẻ nổi để không chỉ dựa vào màu.
          if (unread)
            Container(
              key: ValueKey<String>('notification-unread-${notification.id}'),
              width: AppDimens.sm,
              height: AppDimens.sm,
              margin: const EdgeInsets.only(left: AppDimens.sm, top: AppDimens.xs),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary,
                shape: BoxShape.circle,
              ),
            ),
        ],
      ),
    );
  }
}

/// Nội dung thông báo: gọn 2 dòng, dài hơn thì có "Xem thêm" / "Thu gọn" để
/// đọc hết ngay tại danh sách (không phải thông báo nào cũng mở ra màn khác).
class _ExpandableBody extends StatefulWidget {
  const _ExpandableBody({required this.id, required this.text, this.style});

  static const int collapsedLines = 2;

  final String id;
  final String text;
  final TextStyle? style;

  @override
  State<_ExpandableBody> createState() => _ExpandableBodyState();
}

class _ExpandableBodyState extends State<_ExpandableBody> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final painter = TextPainter(
            text: TextSpan(text: widget.text, style: widget.style),
            maxLines: _ExpandableBody.collapsedLines,
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          )..layout(maxWidth: constraints.maxWidth);
          final overflows = painter.didExceedMaxLines;
          painter.dispose();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                widget.text,
                key: ValueKey<String>('notification-body-${widget.id}'),
                maxLines: _expanded ? null : _ExpandableBody.collapsedLines,
                overflow:
                    _expanded ? TextOverflow.visible : TextOverflow.ellipsis,
                style: widget.style,
              ),
              if (overflows || _expanded)
                InkWell(
                  key: ValueKey<String>('notification-expand-${widget.id}'),
                  onTap: () => setState(() => _expanded = !_expanded),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(vertical: AppDimens.xs),
                    child: Text(
                      _expanded
                          ? context.l10n.notificationShowLess
                          : context.l10n.notificationShowMore,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: Theme.of(context).colorScheme.primary,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
            ],
          );
        },
      );
}

/// "Vừa xong" / "x phút trước" / "x giờ trước" / ngày.
String relativeTime(BuildContext context, DateTime at, {DateTime? now}) {
  final l10n = context.l10n;
  final diff = (now ?? DateTime.now()).difference(at);
  if (diff.inMinutes < 1) return l10n.notificationJustNow;
  if (diff.inHours < 1) return l10n.notificationMinutesAgo(diff.inMinutes);
  if (diff.inDays < 1) return l10n.notificationHoursAgo(diff.inHours);
  return MaterialLocalizations.of(context).formatShortDate(at);
}
