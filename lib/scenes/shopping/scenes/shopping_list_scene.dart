import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:get/get.dart';

import '../../../constants/app_colors.dart';
import '../../../constants/app_dimens.dart';
import '../../../data/network/api_exception.dart';
import '../../../domain/shared/food_category.dart';
import '../../../routing/app_routes.dart';
import '../../../services/connectivity_service.dart';
import '../../../stores/session_store.dart';
import '../../../utils/api_error_l10n.dart';
import '../../../utils/l10n_x.dart';
import '../../../utils/money_format.dart';
import '../../../utils/text_format.dart';
import '../../../widgets/app_scaffold.dart';
import '../../../widgets/dialogs/confirm_dialog.dart';
import '../../../widgets/inputs/chip_choice_group.dart';
import '../../../widgets/states/app_error_view.dart';
import '../../../widgets/states/view_state.dart';
import '../../inventory/domain/unit_option.dart';
import '../../profile/domain/household_roster.dart';
import '../../mealplan/stores/meal_plan_store.dart';
import '../domain/shopping_item.dart';
import '../domain/shopping_meal_groups.dart';
import '../stores/shopping_store.dart';
import '../widgets/assignee_widgets.dart';
import '../widgets/price_capture_sheet.dart';
import '../widgets/share_export_sheet.dart';
import '../../../widgets/feedback/app_toast.dart';
import '../../../utils/unit_label.dart';
import '../widgets/shopping_item_actions.dart';
import '../widgets/shopping_category_picker.dart';

enum ShoppingFilter { all, pending, completed }

/// Màn hình danh sách mua sắm — phong cách Tasty:
/// Sáng sủa, mềm mại, thoáng, solid-color cards với subtle shadow,
/// typography rõ ràng, phân vùng Cần mua / Đã mua, accent cam ấm áp (#FF7A45).
class ShoppingListScene extends StatefulWidget {
  const ShoppingListScene({super.key});

  @override
  State<ShoppingListScene> createState() => _ShoppingListSceneState();
}

class _ShoppingListSceneState extends State<ShoppingListScene> {
  ShoppingFilter _filter = ShoppingFilter.all;

  /// Filter "Của tôi" (#134) — giao với filter trạng thái bằng AND, lọc CỤC BỘ.
  bool _mineOnly = false;

  /// Chế độ chọn để xoá: checkbox từng món + checkbox tổng "Chọn tất cả".
  bool _selecting = false;
  final Set<String> _selectedIds = <String>{};

  /// Cờ bận tầng widget: đang xoá nhiều món / đang mở luồng sửa-xoá 1 món.
  bool _bulkDeleting = false;
  final Set<String> _busyItemIds = <String>{};

  /// Món xoá được — cùng điều kiện với nút ⋮ (đã đồng bộ, chưa vào kho).
  static bool _deletable(ShoppingItem item) =>
      !item.inInventory && item.syncStatus == ShoppingSyncStatus.synced;

  @override
  void initState() {
    super.initState();
    Get.find<ShoppingStore>().init();
    // Roster để hiện tên người được giao — chỉ nạp khi chưa có.
    final family = shoppingFamilyStore();
    if (family != null &&
        family.rosterState is! SuccessState<HouseholdRoster>) {
      family.loadRoster();
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = Get.find<ShoppingStore>();
    final theme = Theme.of(context);

    return AppScaffold(
      title: context.l10n.navShopping,
      actions: <Widget>[
        IconButton(
          key: const ValueKey<String>('shopping-refresh-button'),
          tooltip: context.l10n.refresh,
          // Tải lại = ẩn ngay cảnh báo tạm rồi đồng bộ.
          onPressed: store.refresh,
          icon: const Icon(Icons.refresh_rounded),
        ),
        // #69 — additive (Guard #10).
        IconButton(
          key: const ValueKey<String>('shopping-share'),
          tooltip: context.l10n.shoppingShareTooltip,
          onPressed: () => showModalBottomSheet<void>(
            context: context,
            backgroundColor: AppColors.surface,
            builder: (_) => ShareExportSheet(store: store),
          ),
          icon: const Icon(Icons.share_rounded),
        ),
        // #68 — additive: nút vào màn quét hoá đơn.
        IconButton(
          key: const ValueKey<String>('shopping-receipt-scan'),
          tooltip: context.l10n.receiptScanTooltip,
          onPressed: () => Get.toNamed<void>(AppRoutes.receiptScan),
          icon: const Icon(Icons.receipt_long_outlined),
        ),
      ],
      body: Column(
        children: <Widget>[
          // #55: thao tác thêm bị server từ chối vì cùng key nhưng khác nội
          // dung (offline-sync-contract.md §5) — báo người dùng.
          Observer(
            builder: (_) => store.error?.code == 'ERR_IDEMPOTENCY_KEY_REUSED'
                ? Material(
                    color: Colors.amber.shade100,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppDimens.md,
                        vertical: AppDimens.sm,
                      ),
                      child: Text(context.l10n.syncIdempotencyKeyReused),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          // Món thêm lúc offline bị server từ chối vĩnh viễn khi drain — row
          // đã bị gỡ, không được im lặng mất món (OD-23).
          Observer(
            builder: (_) {
              final name = store.rejectedCreateName;
              return name != null
                  ? Material(
                      key: const ValueKey<String>('shopping-add-rejected'),
                      color: Colors.amber.shade100,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppDimens.md,
                          vertical: AppDimens.sm,
                        ),
                        child: Text(context.l10n.shoppingAddRejected(capitalizeFirst(name))),
                      ),
                    )
                  : const SizedBox.shrink();
            },
          ),
          // AM-TB-4 (§12): toggle mang giá bị từ chối vì món đã đổi ở nơi khác
          // — giá người dùng nhập đã mất, không được im lặng.
          Observer(
            builder: (_) => store.priceNotSaved || store.priceLostItemDeleted || store.priceLostListClosed
                ? Material(
                    key: const ValueKey<String>('shopping-price-not-saved'),
                    color: Colors.amber.shade100,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppDimens.md,
                        vertical: AppDimens.sm,
                      ),
                      // 1 lần drain có thể bật CẢ HAI cờ (món A bị xoá, món B
                      // bị tick nơi khác) — hiện đủ cả hai câu, không che câu nào.
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          if (store.priceLostItemDeleted) Text(context.l10n.shoppingPriceLostItemDeleted),
                          if (store.priceLostListClosed) Text(context.l10n.shoppingPriceLostListClosed),
                          if (store.priceNotSaved) Text(context.l10n.shoppingPriceNotSaved),
                        ],
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          Expanded(child: Observer(
        builder: (_) {
          if (store.isLoading) {
            return const Center(child: CircularProgressIndicator());
          }

          final loadError = store.loadError;
          if (loadError != null && store.visibleItems.isEmpty) {
            return AppErrorView(
              message: apiErrorMessage(context.l10n, loadError),
              onRetry: store.retryLoad,
            );
          }

          final me = Get.find<SessionStore>().currentUser?.id;
          // Đọc trong Observer để chip assignee tự vẽ lại khi roster về.
          shoppingFamilyStore()?.rosterState;
          List<ShoppingItem> mine(List<ShoppingItem> l) => _mineOnly
              ? l.where((e) => e.isAssignedTo(me)).toList()
              : l;
          final allItems = mine(store.visibleItems);
          final pendingItems = mine(store.pending);
          final completedItems = mine(store.completed);
          final myCount = store.assignedToMeCount;

          if (store.visibleItems.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(AppDimens.xl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Container(
                      width: 80,
                      height: 80,
                      decoration: const BoxDecoration(
                        color: AppColors.primaryContainer,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.shopping_basket_outlined,
                        size: 40,
                        color: AppColors.primary,
                      ),
                    ),
                    const SizedBox(height: AppDimens.md),
                    Text(
                      context.l10n.shoppingEmptyTitle,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: AppDimens.xs),
                    Text(
                      context.l10n.shoppingEmptyBody,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: AppDimens.lg),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: AppColors.onPrimary,
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppDimens.lg,
                          vertical: AppDimens.md,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius:
                              BorderRadius.circular(AppDimens.radiusCard),
                        ),
                      ),
                      onPressed: () => _showAddDialog(context, store),
                      icon: const Icon(Icons.add_rounded),
                      label: Text(context.l10n.shoppingAddNeeded),
                    ),
                  ],
                ),
              ),
            );
          }

          final filteredItems = switch (_filter) {
            ShoppingFilter.all => allItems,
            ShoppingFilter.pending => pendingItems,
            ShoppingFilter.completed => completedItems,
          };
          // "Chọn tất cả" chỉ gồm món đang hiện trên màn (theo filter).
          final selectable = filteredItems.where(_deletable).toList();
          final selected = selectable
              .where((item) => _selectedIds.contains(item.id))
              .toList();

          // Kéo để tải lại: ẩn cảnh báo tạm rồi đồng bộ như nút làm mới.
          return RefreshIndicator(
            key: const ValueKey<String>('shopping-refresh'),
            onRefresh: store.refresh,
            child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(
              AppDimens.md,
              AppDimens.sm,
              AppDimens.md,
              AppDimens.xxl,
            ),
            children: <Widget>[
              // Summary card — "Của tôi" chỉ thu hẹp danh sách, KHÔNG đụng
              // progress/counter (§9).
              _buildSummaryCard(
                context,
                store.pending.length,
                store.completed.length,
              ),
              // #239: món đã mua chưa vào kho → mở màn xem lại & cất vào kho.
              if (store.completed.isNotEmpty) ...<Widget>[
                const SizedBox(height: AppDimens.sm),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    key: const ValueKey<String>('shopping-checkout-cta'),
                    onPressed: () => Get.toNamed<void>(AppRoutes.shoppingCheckout),
                    icon: const Icon(Icons.kitchen_outlined),
                    label: Text(context.l10n.shoppingCheckoutCta(
                        store.completed.length)),
                  ),
                ),
              ],
              const SizedBox(height: AppDimens.md),

              // Filter pills
              _buildFilterBar(
                context,
                store.pending.length,
                store.completed.length,
                myCount,
              ),
              const SizedBox(height: AppDimens.sm),
              _buildSelectionBar(context, store, selectable, selected),
              const SizedBox(height: AppDimens.sm),

              // Section views
              if (_filter == ShoppingFilter.all) ...<Widget>[
                // Khung bữa → món (từ thực đơn); đã mua gạch ngang tại chỗ.
                ..._buildMealGroups(context, filteredItems, store),
                if (_mineOnly &&
                    pendingItems.isEmpty &&
                    completedItems.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(AppDimens.xl),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Container(
                            width: 64,
                            height: 64,
                            decoration: const BoxDecoration(
                              color: AppColors.surfaceSubtle,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.person_outline_rounded,
                              size: 32,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: AppDimens.md),
                          Text(
                            context.l10n.shoppingMineEmpty,
                            key: const ValueKey<String>('shopping-mine-empty'),
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: AppColors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: AppDimens.md),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.primary,
                              side: const BorderSide(color: AppColors.primary),
                              shape: RoundedRectangleBorder(
                                borderRadius:
                                    BorderRadius.circular(AppDimens.radiusPill),
                              ),
                            ),
                            onPressed: () => setState(() {
                              _mineOnly = false;
                              _filter = ShoppingFilter.all;
                            }),
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: Text(context.l10n.shoppingFilterAll(store.visibleItems.length)),
                          ),
                        ],
                      ),
                    ),
                  ),
              ] else ...<Widget>[
                if (filteredItems.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(AppDimens.xl),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            _mineOnly
                                ? context.l10n.shoppingMineEmpty
                                : _filter == ShoppingFilter.pending
                                    ? context.l10n.shoppingAllBought
                                    : context.l10n.shoppingNoneBought,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: AppColors.textSecondary,
                            ),
                          ),
                          if (_mineOnly) ...<Widget>[
                            const SizedBox(height: AppDimens.md),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppColors.primary,
                                side: const BorderSide(color: AppColors.primary),
                                shape: RoundedRectangleBorder(
                                  borderRadius:
                                      BorderRadius.circular(AppDimens.radiusPill),
                                ),
                              ),
                              onPressed: () => setState(() {
                                _mineOnly = false;
                                _filter = ShoppingFilter.all;
                              }),
                              icon: const Icon(Icons.refresh_rounded, size: 18),
                              label: Text(context.l10n.shoppingFilterAll(store.visibleItems.length)),
                            ),
                          ],
                        ],
                      ),
                    ),
                  )
                else
                  ..._buildMealGroups(context, filteredItems, store),
              ],
            ],
          ),
          );
        },
      )),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        heroTag: 'shopping-list-fab',
        tooltip: context.l10n.shoppingAddItem,
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        elevation: 3,
        onPressed: () => _showAddDialog(context, store),
        child: const Icon(Icons.add_rounded),
      ),
    );
  }

  Widget _buildSummaryCard(
    BuildContext context,
    int pendingCount,
    int completedCount,
  ) {
    final theme = Theme.of(context);
    final total = pendingCount + completedCount;
    final percent = total == 0 ? 0 : (completedCount / total * 100).round();

    return Container(
      padding: const EdgeInsets.all(AppDimens.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppDimens.radiusCard),
        border: Border.all(color: AppColors.border, width: 1),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x06000000),
            blurRadius: 10,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    context.l10n.shoppingProgressTitle,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    context.l10n.shoppingProgressDetail(
                        completedCount, total, percent),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppDimens.sm,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: AppColors.primaryContainer,
                  borderRadius: BorderRadius.circular(AppDimens.radiusPill),
                ),
                child: Text(
                  context.l10n.shoppingPendingBadge(pendingCount),
                  style: const TextStyle(
                    color: AppColors.onPrimaryContainer,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppDimens.sm),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: total == 0 ? 0 : completedCount / total,
              minHeight: 6,
              backgroundColor: AppColors.surfaceSubtle,
              valueColor: const AlwaysStoppedAnimation<Color>(AppColors.primary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterBar(
    BuildContext context,
    int pendingCount,
    int completedCount,
    int myCount,
  ) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: <Widget>[
          _FilterChip(
            label: context.l10n
                .shoppingFilterAll(pendingCount + completedCount),
            isSelected: _filter == ShoppingFilter.all && !_mineOnly,
            onTap: () => setState(() {
              _filter = ShoppingFilter.all;
              _mineOnly = false;
            }),
          ),
          const SizedBox(width: AppDimens.xs),
          _FilterChip(
            label: context.l10n.shoppingPendingCount(pendingCount),
            isSelected: _filter == ShoppingFilter.pending && !_mineOnly,
            onTap: () => setState(() {
              _filter = ShoppingFilter.pending;
              _mineOnly = false;
            }),
          ),
          const SizedBox(width: AppDimens.xs),
          _FilterChip(
            label: context.l10n.shoppingCompletedCount(completedCount),
            isSelected: _filter == ShoppingFilter.completed && !_mineOnly,
            onTap: () => setState(() {
              _filter = ShoppingFilter.completed;
              _mineOnly = false;
            }),
          ),
          const SizedBox(width: AppDimens.xs),
          _FilterChip(
            key: const ValueKey<String>('shopping-filter-mine'),
            // Badge chỉ khi > 0 (§14).
            label: myCount > 0
                ? context.l10n.shoppingFilterMine(myCount)
                : context.l10n.shoppingFilterMineNoCount,
            isSelected: _mineOnly,
            onTap: () => setState(() {
              _mineOnly = !_mineOnly;
              if (!_mineOnly) {
                _filter = ShoppingFilter.all;
              }
            }),
          ),
        ],
      ),
    );
  }

  /// Thanh chọn để xoá: ngoài chế độ chọn chỉ có nút "Chọn để xoá"; trong chế
  /// độ chọn có checkbox tổng, nút "Xoá (n)" khi đã chọn ≥ 1 món, và "Huỷ".
  Widget _buildSelectionBar(
    BuildContext context,
    ShoppingStore store,
    List<ShoppingItem> selectable,
    List<ShoppingItem> selected,
  ) {
    final l10n = context.l10n;
    if (!_selecting) {
      return Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          key: const ValueKey<String>('shopping-select-mode'),
          onPressed: selectable.isEmpty
              ? null
              : () => setState(() {
                    _selecting = true;
                    _selectedIds.clear();
                  }),
          style: TextButton.styleFrom(
            foregroundColor: AppColors.error,
            visualDensity: VisualDensity.compact,
          ),
          icon: const Icon(Icons.checklist_rounded, size: 18),
          label: Text(l10n.shoppingSelectToDelete),
        ),
      );
    }
    final allSelected =
        selectable.isNotEmpty && selected.length == selectable.length;
    return Row(
      children: <Widget>[
        Checkbox(
          key: const ValueKey<String>('shopping-select-all'),
          tristate: true,
          value: allSelected ? true : (selected.isEmpty ? false : null),
          onChanged: selectable.isEmpty
              ? null
              : (_) => setState(() {
                    if (allSelected) {
                      _selectedIds.clear();
                    } else {
                      _selectedIds.addAll(selectable.map((e) => e.id));
                    }
                  }),
        ),
        Expanded(child: Text(l10n.shoppingSelectAll)),
        if (selected.isNotEmpty)
          FilledButton.icon(
            key: const ValueKey<String>('shopping-delete-selected'),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.error,
              visualDensity: VisualDensity.compact,
            ),
            onPressed: _bulkDeleting
                ? null
                : () => _deleteSelected(context, store, selected),
            icon: const Icon(Icons.delete_outline_rounded, size: 18),
            label: Text(l10n.shoppingDeleteSelected(selected.length)),
          ),
        TextButton(
          key: const ValueKey<String>('shopping-select-cancel'),
          onPressed: () => setState(() {
            _selecting = false;
            _selectedIds.clear();
          }),
          child: Text(l10n.cancel),
        ),
      ],
    );
  }

  /// Mở sheet sửa/xoá của 1 món; trong lúc sheet/xoá đang chạy nút `⋮` của
  /// món đó tắt để không mở chồng 2 luồng xoá.
  Future<void> _openItemActions(
    BuildContext context,
    ShoppingStore store,
    ShoppingItem item,
  ) async {
    if (!_busyItemIds.add(item.id)) return;
    setState(() {});
    try {
      await openShoppingItemActions(context, store, item);
    } finally {
      if (mounted) setState(() => _busyItemIds.remove(item.id));
    }
  }

  Future<void> _deleteSelected(
    BuildContext context,
    ShoppingStore store,
    List<ShoppingItem> selected,
  ) async {
    final l10n = context.l10n;
    final ok = await showConfirmDialog(
      context,
      title: l10n.shoppingDeleteSelectedConfirmTitle,
      message: l10n.shoppingDeleteSelectedConfirmMessage(selected.length),
      confirmLabel: l10n.delete,
      isDestructive: true,
    );
    if (!ok || !context.mounted || _bulkDeleting) return;
    setState(() => _bulkDeleting = true);
    final ({List<String> failed, ApiException? error}) outcome;
    try {
      outcome = await store.removeMany(selected);
    } finally {
      if (mounted) setState(() => _bulkDeleting = false);
    }
    if (!mounted) return;
    final failed = outcome.failed.toSet();
    setState(() {
      // Món chưa xoá được vẫn giữ trạng thái chọn để người dùng thử lại.
      _selectedIds.retainAll(failed);
      if (failed.isEmpty) _selecting = false;
    });
    if (!context.mounted) return;
    final deleted = selected.length - failed.length;
    final error = outcome.error;
    final message = error == null
        ? l10n.shoppingClearAllDone(deleted)
        : l10n.shoppingDeleteSelectedPartial(
            deleted,
            failed.length,
            error is NetworkException
                ? l10n.shoppingItemActionOffline
                : apiErrorMessage(l10n, error),
          );
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Khung bữa ăn (từ thực đơn) → khung món ăn → các dòng đi chợ; dòng không
  /// thuộc món nào vào khung "Khác" cuối danh sách.
  List<Widget> _buildMealGroups(
    BuildContext context,
    List<ShoppingItem> items,
    ShoppingStore store,
  ) {
    // Đọc trong Observer → thực đơn đổi thì khung tự vẽ lại.
    final planDishes = <String, ShoppingPlanDish>{};
    if (Get.isRegistered<MealPlanStore>()) {
      for (final slot in Get.find<MealPlanStore>().slots.values) {
        for (final dish in slot.dishes) {
          planDishes[dish.id] = (slot: slot, dish: dish);
        }
      }
    }
    final grouping = groupShoppingByMeal(items, lookup: (id) => planDishes[id]);
    Widget tile(ShoppingItem item) => _buildItemTile(
          context,
          item,
          item.status == ShoppingItemStatus.completed,
          store,
        );
    return <Widget>[
      for (final meal in grouping.meals) ...<Widget>[
        _buildSectionHeader(
          context,
          _mealGroupTitle(context, meal),
          Icons.restaurant_rounded,
        ),
        const SizedBox(height: AppDimens.xs),
        for (final dish in meal.dishes)
          _buildDishFrame(
            context,
            dish.recipeName ?? context.l10n.shoppingGroupUnnamedDish,
            dish.items.map(tile).toList(),
          ),
        const SizedBox(height: AppDimens.sm),
      ],
      if (grouping.other.isNotEmpty) ...<Widget>[
        _buildSectionHeader(
          context,
          context.l10n.shoppingGroupOther,
          Icons.shopping_basket_outlined,
        ),
        const SizedBox(height: AppDimens.xs),
        ...grouping.other.map(tile),
      ],
    ];
  }

  String _mealGroupTitle(BuildContext context, ShoppingMealGroup meal) {
    final l10n = context.l10n;
    final name = meal.slot?.label ??
        switch (meal.mealTime) {
          'BREAKFAST' => l10n.mealPlanBreakfast,
          'LUNCH' => l10n.mealPlanLunch,
          'DINNER' => l10n.mealPlanDinner,
          'SNACK' => l10n.nutritionMealSnack,
          final other => other ?? '',
        };
    final date = DateTime.tryParse(meal.slotDate ?? '');
    if (date == null) return name;
    return '$name · ${l10n.mealPlanDateShort(date.day, date.month)}';
  }

  Widget _buildDishFrame(
    BuildContext context,
    String title,
    List<Widget> tiles,
  ) {
    return Container(
      margin: const EdgeInsets.only(bottom: AppDimens.sm),
      padding: const EdgeInsets.fromLTRB(
        AppDimens.sm,
        AppDimens.sm,
        AppDimens.sm,
        AppDimens.xs,
      ),
      decoration: BoxDecoration(
        color: AppColors.surfaceSubtle,
        borderRadius: BorderRadius.circular(AppDimens.radiusCard),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: AppDimens.xs),
            child: Text(
              title,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
            ),
          ),
          ...tiles,
        ],
      ),
    );
  }

  Widget _buildSectionHeader(
    BuildContext context,
    String title,
    IconData icon, {
    Widget? trailing,
  }) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 4),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 16, color: AppColors.textSecondary),
          const SizedBox(width: AppDimens.xs),
          Expanded(
            child: Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: AppColors.textSecondary,
              ),
            ),
          ),
          if (trailing != null) trailing,
        ],
      ),
    );
  }

  Widget _buildItemTile(
    BuildContext context,
    ShoppingItem item,
    bool isCompleted,
    ShoppingStore store,
  ) {
    final theme = Theme.of(context);
    // Gọi trong Observer của danh sách → chip tự khoá/mở khi mạng đổi.
    final connectivity = Get.find<ConnectivityService>();
    final isOnline = connectivity.isOnlineNow;
    final selectable = _selecting && _deletable(item);
    final isSelected = selectable && _selectedIds.contains(item.id);
    void toggleSelected() => setState(() {
          if (!_selectedIds.remove(item.id)) _selectedIds.add(item.id);
        });

    return Container(
      margin: const EdgeInsets.only(bottom: AppDimens.xs),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppDimens.radiusCard),
        border: Border.all(color: AppColors.border, width: 1),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x04000000),
            blurRadius: 6,
            offset: Offset(0, 1),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppDimens.radiusCard),
        child: InkWell(
          // Đang PATCH gán thì không cho tick — 2 thao tác cùng version, bên
          // về sau sẽ ghi đè/ăn 409 làm mất lần tick (Guard #18).
          onTap: _selecting
              // Chế độ chọn: chạm dòng = chọn/bỏ chọn, không tick đã mua.
              ? (selectable ? toggleSelected : null)
              : item.inInventory
              // #239: kho đã có lô tương ứng — chỉ giải thích, không toggle.
              ? () =>
                  AppToast.show(context.l10n.shoppingInInventoryToggleBlocked)
              : item.canToggle && !store.isAssigning(item.id)
                  ? () => toggleShoppingItemWithPrice(context, store, item)
                  : null,
          borderRadius: BorderRadius.circular(AppDimens.radiusCard),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppDimens.md,
              vertical: AppDimens.sm,
            ),
            child: Row(
              children: <Widget>[
                if (_selecting)
                  SizedBox(
                    width: 24,
                    height: 24,
                    child: Checkbox(
                      key: ValueKey<String>('shopping-select-${item.id}'),
                      value: isSelected,
                      onChanged: selectable ? (_) => toggleSelected() : null,
                    ),
                  )
                else
                // Rounded Custom Checkbox
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: isCompleted ? AppColors.primary : Colors.transparent,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isCompleted ? AppColors.primary : AppColors.border,
                      width: 2,
                    ),
                  ),
                  child: isCompleted
                      ? const Icon(
                          Icons.check_rounded,
                          size: 16,
                          color: Colors.white,
                        )
                      : null,
                ),
                const SizedBox(width: AppDimens.md),

                // Name & Metadata
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        capitalizeFirst(item.name),
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: isCompleted
                              ? AppColors.textSecondary
                              : AppColors.textPrimary,
                          decoration: isCompleted
                              ? TextDecoration.lineThrough
                              : TextDecoration.none,
                        ),
                      ),
                      const SizedBox(height: AppDimens.xs),
                      Wrap(
                        spacing: 6,
                        runSpacing: AppDimens.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: <Widget>[
                          if (item.source == ShoppingItemSource.auto)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.primaryContainer,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                context.l10n.shoppingWeeklyMenuBadge,
                                style: const TextStyle(
                                  color: AppColors.onPrimaryContainer,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          if (item.inInventory)
                            Container(
                              key: ValueKey<String>('shopping-in-inventory-${item.id}'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.surfaceSubtle,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                context.l10n.shoppingInInventoryBadge,
                                style: const TextStyle(
                                  color: AppColors.textSecondary,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          if (item.category != null)
                            Text(
                              item.category!,
                              key: ValueKey<String>('shopping-category-${item.id}'),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: AppColors.textSecondary,
                                fontSize: 11,
                              ),
                            ),
                          // Có giá thì hiện; không giá thì KHÔNG nhắc gì (§9.4).
                          if (isCompleted && item.price != null)
                            Text(
                              formatVnd(item.price!),
                              key: ValueKey<String>('shopping-price-${item.id}'),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: AppColors.primaryDark,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          AssigneeChip(
                            item: item,
                            familyStore: shoppingFamilyStore(),
                            currentUserId:
                                Get.find<SessionStore>().currentUser?.id,
                            // Guard #18: chỉ gán khi row đã SYNCED; §9.5:
                            // ONLINE-ONLY → offline thì khoá ngay tại chip.
                            // #201: đã mua / đã vào kho thì không giao việc
                            // nữa (BE trả 409 ERR_SHOP_ITEM_ALREADY_IN_INVENTORY).
                            enabled: !_selecting &&
                                isOnline &&
                                !item.isPendingSync &&
                                !isCompleted &&
                                !item.inInventory &&
                                !store.isAssigning(item.id),
                            onDisabledTap: _selecting || isCompleted || item.inInventory
                                ? () {}
                                : !isOnline || item.isPendingSync
                                ? () async {
                                    // Kiểm lại mạng thật — isOnline() cập nhật
                                    // isOnlineNow nên chip tự mở nếu stream lỡ
                                    // sự kiện "có mạng lại".
                                    final offline = !isOnline &&
                                        !await connectivity.isOnline();
                                    if (!context.mounted) return;
                                    // Sau await đọc lại món mới nhất — có thể
                                    // vừa đồng bộ xong (OD-29).
                                    final current = store.items
                                        .where((i) => i.id == item.id)
                                        .firstOrNull;
                                    // Món đã bị gỡ trong lúc chờ → không mở
                                    // picker cho bản cũ.
                                    if (current == null) return;
                                    if (!offline &&
                                        !current.isPendingSync &&
                                        !store.isAssigning(current.id)) {
                                      // Mạng thật vẫn có → mở picker luôn,
                                      // không bắt bấm lại.
                                      openAssigneePicker(context, store, current,
                                          isOnline: connectivity.isOnline);
                                      return;
                                    }
                                    AppToast.show(offline
                                        ? context.l10n.shoppingAssignNeedsNetwork
                                        : context.l10n.shoppingAssignSyncing);
                                  }
                                : null,
                            onTap: () => openAssigneePicker(
                              context,
                              store,
                              item,
                              isOnline: connectivity.isOnline,
                            ),
                          ),
                          if (item.isPendingSync)
                            const Icon(
                              Icons.sync_rounded,
                              size: 13,
                              color: AppColors.warning,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),

                // Quantity badge
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppDimens.sm,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: isCompleted
                        ? AppColors.surfaceSubtle
                        : AppColors.primaryContainer,
                    borderRadius: BorderRadius.circular(AppDimens.radiusPill),
                  ),
                  child: Text(
                    formatQuantityWithUnitLabel(
                        context.l10n, item.displayQuantity, item.displayUnit),
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                      color: isCompleted
                          ? AppColors.textSecondary
                          : AppColors.onPrimaryContainer,
                    ),
                  ),
                ),
                // Sửa/xoá món thêm nhầm — chỉ món đã đồng bộ, chưa vào kho.
                if (!item.inInventory && !_selecting)
                  IconButton(
                    key: ValueKey<String>('shopping-item-menu-${item.id}'),
                    tooltip: context.l10n.shoppingItemActions,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.more_vert_rounded, size: 20),
                    onPressed: item.syncStatus == ShoppingSyncStatus.synced &&
                            isOnline &&
                            !store.isAssigning(item.id) &&
                            !_busyItemIds.contains(item.id)
                        ? () => _openItemActions(context, store, item)
                        : null,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showAddDialog(BuildContext context, ShoppingStore store) async {
    final name = TextEditingController();
    final quantity = TextEditingController(text: '1');
    String unit = unitOptions.first.value;
    // Bắt buộc có phân loại: mặc định "Khác", người dùng đổi nếu cần.
    String category = FoodCategory.other.label;
    // Lỗi bắt buộc của sheet — snackbar nằm sau sheet nên báo ngay dưới ô.
    String? nameError;
    String? quantityError;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (bottomSheetContext) => StatefulBuilder(
        // viewInsets phải đọc từ context CỦA SHEET — context màn ngoài không
        // thấy bàn phím nên sheet bị che. Cuộn được khi màn thấp.
        builder: (ctx, setModalState) => SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            AppDimens.lg,
            AppDimens.lg,
            AppDimens.lg,
            MediaQuery.viewInsetsOf(ctx).bottom + AppDimens.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: AppDimens.md),
              Text(
                context.l10n.shoppingAddSheetTitle,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    ),
              ),
              const SizedBox(height: AppDimens.md),
              TextField(
                controller: name,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: context.l10n.shoppingNameHint,
                  labelText: context.l10n.shoppingNameLabel,
                  errorText: nameError,
                  prefixIcon: const Icon(Icons.edit_note_rounded),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                  ),
                ),
              ),
              const SizedBox(height: AppDimens.sm),
              TextField(
                controller: quantity,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  hintText: '1',
                  labelText: context.l10n.shoppingQuantityLabel,
                  errorText: quantityError,
                  prefixIcon: const Icon(Icons.numbers_rounded),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                  ),
                ),
              ),
              const SizedBox(height: AppDimens.sm),
              // #201: đơn vị dạng chip dưới ô số lượng — nhãn dài không chật.
              ChipChoiceGroup<String>(
                groupKey: 'add-unit',
                title: context.l10n.shoppingUnitLabel,
                value: unit,
                allowDeselect: false,
                options: <ChipChoiceOption<String>>[
                  for (final o in unitOptions)
                    ChipChoiceOption<String>(o.value, o.label, o.value),
                ],
                onChanged: (v) {
                  if (v != null) setModalState(() => unit = v);
                },
              ),
              const SizedBox(height: AppDimens.sm),
              ShoppingCategoryPicker(
                groupKey: 'add-category',
                value: category,
                onChanged: (v) => setModalState(() => category = v),
              ),
              const SizedBox(height: AppDimens.lg),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: AppDimens.md),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppDimens.radiusCard),
                  ),
                ),
                onPressed: () async {
                  final text = name.text.trim();
                  final qty = double.tryParse(quantity.text.trim());
                  setModalState(() {
                    nameError =
                        text.isEmpty ? context.l10n.shoppingNameRequired : null;
                    quantityError = qty == null || qty <= 0
                        ? context.l10n.shoppingQuantityInvalid
                        : null;
                  });
                  if (nameError != null || quantityError != null) return;
                  await store.add(text, qty!, unit, category: category);
                  if (context.mounted) Navigator.pop(bottomSheetContext);
                },
                child: Text(
                  context.l10n.shoppingAddToList,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    super.key,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: isSelected ? AppColors.primary : AppColors.surface,
      borderRadius: BorderRadius.circular(AppDimens.radiusPill),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppDimens.radiusPill),
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppDimens.md,
            vertical: 8,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppDimens.radiusPill),
            border: Border.all(
              color: isSelected ? AppColors.primary : AppColors.border,
            ),
            boxShadow: isSelected
                ? const <BoxShadow>[
                    BoxShadow(
                      color: AppColors.primaryShadow,
                      blurRadius: 8,
                      offset: Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
              color: isSelected ? Colors.white : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
