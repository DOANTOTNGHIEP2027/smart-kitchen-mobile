import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:get/get.dart';

import '../../../constants/app_colors.dart';
import '../../../constants/app_colors_extension.dart';
import '../../../constants/app_dimens.dart';
import '../../../domain/shared/blocked_reason.dart';
import '../../../utils/l10n_x.dart';
import '../../profile/widgets/allergen_label.dart';
import '../../../utils/api_error_l10n.dart';
import '../../../widgets/app_scaffold.dart';
import '../../../widgets/buttons/app_button.dart';
import '../../../widgets/feedback/app_toast.dart';
import '../../../widgets/states/app_empty_view.dart';
import '../data/meal_composition_api.dart';
import '../domain/meal_composition.dart';
import '../domain/meal_suggestion.dart';
import '../domain/shopping_list_sink.dart';
import '../../shopping/scenes/shopping_list_binding.dart';
import '../stores/meal_plan_store.dart';
import '../stores/suggestion_store.dart';
import '../widgets/suggestion_card.dart';

/// Chi tiết gợi ý đã lưu của một món, độc lập với trạng thái attendance.
/// Hiển thị: SuggestionCard đầy đủ + AllergenBanner + nút Accept/Reject/Re-roll.
class MealSuggestionDetailScene extends StatefulWidget {
  const MealSuggestionDetailScene({super.key});

  @override
  State<MealSuggestionDetailScene> createState() =>
      _MealSuggestionDetailSceneState();
}

class _MealSuggestionDetailSceneState extends State<MealSuggestionDetailScene>
    with WidgetsBindingObserver {
  late final SuggestionStore _store;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final slotId = Get.parameters['slotId']!;
    final dishId = Get.parameters['dishId']!;
    _store = SuggestionStore(
      slotId: slotId,
      dishId: dishId,
      mealPlanStore: Get.find<MealPlanStore>(),
      shoppingSink: _shoppingSink(),
    );
    _store.load();
    _loadDiners(slotId);
  }

  /// §15.3 — người ăn của bữa (tên + id) cho dòng "Không hợp chế độ ăn của…"
  /// và ô "Gợi ý theo hồ sơ của". Không tải được ⇒ ẩn hai phần đó.
  List<CompositionDiner> _diners = const [];
  Set<String>? _dietTargets;

  Future<void> _loadDiners(String slotId) async {
    final pid = Get.find<MealPlanStore>().currentPlanId;
    if (pid == null || !Get.isRegistered<MealCompositionApi>()) return;
    try {
      final context = await Get.find<MealCompositionApi>().context(pid, slotId);
      if (mounted) setState(() => _diners = context.diners);
    } catch (_) {/* Không có thông tin người ăn: bỏ qua. */}
  }

  /// Dòng "Không hợp chế độ ăn của …" của món đang xem.
  Widget _dietNotFit(BuildContext context, MealSuggestion suggestion) {
    final fit = suggestion.dietFitDinerIds.toSet();
    if (_diners.isEmpty || fit.isEmpty) return const SizedBox.shrink();
    final notFit =
        _diners.where((d) => !fit.contains(d.id)).map((d) => d.name).toList();
    if (notFit.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: AppDimens.sm),
      child: Text(
        context.l10n.mealDietNotFit(notFit.join(', ')),
        key: const ValueKey<String>('suggestion-diet-not-fit'),
        style: TextStyle(color: context.appColors.textSecondary),
      ),
    );
  }

  /// Ô "Gợi ý theo hồ sơ của" ở ĐẦU màn, có cả khi chưa có gợi ý, kèm nút gợi ý
  /// lại theo lựa chọn (test trên app 12-02: ô nằm cuối trang, không có nút).
  Widget _dietSection(BuildContext context) {
    if (_diners.isEmpty) return const SizedBox.shrink();
    final targets = _dietTargets ??= _diners.map((d) => d.id).toSet();
    return Padding(
      padding: const EdgeInsets.only(top: AppDimens.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.l10n.mealSuggestFor),
          Wrap(
            spacing: AppDimens.xs,
            children: [
              for (final d in _diners)
                FilterChip(
                  key: ValueKey<String>('suggest-for-${d.id}'),
                  label: Text(d.name),
                  selected: targets.contains(d.id),
                  onSelected: (v) => setState(() {
                    if (v) {
                      targets.add(d.id);
                    } else {
                      targets.remove(d.id);
                    }
                  }),
                ),
            ],
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const ValueKey<String>('suggest-for-regenerate'),
              icon: const Icon(Icons.auto_awesome, size: 18),
              label: Text(context.l10n.mealSuggestForRegenerate),
              onPressed: _store.canWrite &&
                      _store.actionStatus == SuggestionActionStatus.idle
                  ? () => _store.refreshSuggestions(dietTargets: _chosenTargets)
                  : null,
            ),
          ),
        ],
      ),
    );
  }

  /// Ô "Gợi ý theo hồ sơ của" đang khác cả nhà ⇒ gợi ý lại theo lựa chọn.
  List<String>? get _chosenTargets {
    final t = _dietTargets;
    if (t == null || _diners.every((d) => t.contains(d.id))) return null;
    return _diners.map((d) => d.id).where(t.contains).toList();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _store.load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _store.dispose();
    super.dispose();
  }

  /// Món đang xem đã được báo "bị loại" qua toast — mỗi món chỉ báo 1 lần.
  String? _notifiedBlockedKey;

  /// Báo món bị loại bằng thông báo ứng dụng (toast) thay vì dòng chữ trên
  /// màn; trả widget rỗng để đặt được trong danh sách con.
  Widget _notifyBlocked(BuildContext context, MealSuggestion suggestion) {
    final key = suggestion.id ?? suggestion.recipeId;
    if (key != _notifiedBlockedKey) {
      _notifiedBlockedKey = key;
      AppToast.show(context.l10n.planningCandidateBlocked(displayBlockedReason(
              suggestion.blockedReason,
              allergenName: (n) => allergenLabel(context.l10n, n)) ??
          context.l10n.planningCandidateBlockedUnknown));
    }
    return const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) => AppScaffold(
        title: context.l10n.mealplanSuggestionsTitle,
        actions: <Widget>[
          Observer(
            builder: (_) =>
                _store.actionStatus == SuggestionActionStatus.rerolling
                    ? const Padding(
                        padding: EdgeInsets.symmetric(horizontal: AppDimens.sm),
                        child: Center(
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
          ),
          Observer(builder: (_) => _moreMenu(context)),
        ],
        body: Observer(builder: (_) {
          final suggestion = _store.currentSuggestion;
          return SingleChildScrollView(
            padding: const EdgeInsets.all(AppDimens.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_store.outcomeUnknown) _recovery(context),
                if (_store.isReading) const LinearProgressIndicator(),
                _dietSection(context),
                if (_store.actionError != null && !_store.outcomeUnknown)
                  Padding(
                    padding: const EdgeInsets.all(AppDimens.sm),
                    child: Text(
                      _store.actionError?.code ==
                              'ERR_PLAN_SUGGESTION_NOT_FOUND'
                          ? context.l10n.mealplanSuggestionsChanged
                          : apiErrorMessage(context.l10n, _store.actionError),
                      style: const TextStyle(color: AppColors.error),
                    ),
                  ),
                if (suggestion == null && !_store.loading)
                  AppEmptyView(
                    icon: _store.suggestionsUnavailable
                        ? Icons.cloud_off
                        : Icons.restaurant_menu,
                    message: _store.suggestionsUnavailable
                        ? context.l10n.mealplanSuggestionsUnavailable
                        : context.l10n.mealplanSuggestionsExhausted,
                  ),
                if (suggestion == null &&
                    !_store.loading &&
                    !_store.outcomeUnknown) ...[
                  const SizedBox(height: AppDimens.md),
                  AppButton(
                    label: context.l10n.mealPlanGenerateSuggestions,
                    icon: Icons.auto_awesome,
                    isLoading:
                        _store.actionStatus == SuggestionActionStatus.rerolling,
                    onPressed: _store.canWrite
                        ? () => _store.refreshSuggestions(
                            dietTargets: _chosenTargets)
                        : null,
                  ),
                ],
                if (suggestion != null) ...[
                  // AllergenBanner (đỏ/vàng) đã nói lý do dị ứng — chỉ toast
                  // khi banner ẩn, tránh báo trùng.
                  if (suggestion.isBlocked && suggestion.isAllergenCleared)
                    _notifyBlocked(context, suggestion),
                  GestureDetector(
                    onHorizontalDragEnd: (details) {
                      if (_store.actionStatus != SuggestionActionStatus.idle) {
                        return;
                      }
                      final velocity = details.primaryVelocity ?? 0;
                      if (velocity <= -240) _store.viewNext();
                      if (velocity >= 240) _store.viewPrevious();
                    },
                    child: SuggestionCard(suggestion: suggestion),
                  ),
                  _dietNotFit(context, suggestion),
                ],
              ],
            ),
          );
        }),
        // Pager + "Bỏ qua"/"Chọn món" cố định ở đáy: không trôi theo độ dài card.
        bottomNavigationBar: Observer(builder: (_) {
          final suggestion = _store.currentSuggestion;
          if (suggestion == null) return const SizedBox.shrink();
          final idle = _store.actionStatus == SuggestionActionStatus.idle;
          return DecoratedBox(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              border: Border(top: BorderSide(color: context.appColors.border)),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                    AppDimens.md, AppDimens.sm, AppDimens.md, AppDimens.md),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _SuggestionPager(
                      current: _store.index + 1,
                      total: _store.suggestionCount,
                      canGoPrevious: _store.hasPrevious && idle,
                      canGoNext: _store.hasNext && idle,
                      onPrevious: _store.viewPrevious,
                      onNext: _store.viewNext,
                    ),
                    const SizedBox(height: AppDimens.sm),
                    Row(children: [
                      Expanded(
                          child: AppButton(
                        label: context.l10n.skip,
                        variant: AppButtonVariant.outline,
                        onPressed:
                            _store.actionStatus == SuggestionActionStatus.idle
                                ? _store.rejectSuggestion
                                : null,
                      )),
                      const SizedBox(width: AppDimens.sm),
                      Expanded(
                          flex: 2,
                          child: AppButton(
                            label: context.l10n.mealplanChooseDish,
                            icon: Icons.check,
                            isLoading: _store.actionStatus ==
                                SuggestionActionStatus.accepting,
                            onPressed: _store.canWrite && !suggestion.isBlocked
                                ? () async {
                                    // Đồ thiếu đẩy khi "Hoàn thành thêm món" của bữa.
                                    final ok = await _store.acceptSuggestion();
                                    if (!ok || !context.mounted) return;
                                    Get.back<void>();
                                  }
                                : null,
                          )),
                    ]),
                  ],
                ),
              ),
            ),
          );
        }),
      );

  /// Hành động phụ gom vào ⋮ để màn chỉ còn pager + "Chọn món" / "Bỏ qua".
  /// "Đọc lại" ẩn khi recovery card đang hiện (card đã có nút riêng).
  Widget _moreMenu(BuildContext context) {
    final l10n = context.l10n;
    return PopupMenuButton<_DetailAction>(
      key: const ValueKey<String>('suggestion-more-actions'),
      icon: const Icon(Icons.more_vert),
      onSelected: (action) {
        switch (action) {
          case _DetailAction.reload:
            _store.load();
          case _DetailAction.regenerate:
            _store.refreshSuggestions(dietTargets: _chosenTargets);
        }
      },
      itemBuilder: (_) => <PopupMenuEntry<_DetailAction>>[
        if (!_store.outcomeUnknown)
          PopupMenuItem<_DetailAction>(
            value: _DetailAction.reload,
            enabled: !_store.isReading,
            child: _menuRow(Icons.sync, l10n.mealplanReadAgain),
          ),
        PopupMenuItem<_DetailAction>(
          value: _DetailAction.regenerate,
          enabled: _store.canWrite &&
              _store.actionStatus != SuggestionActionStatus.rerolling,
          child: _menuRow(Icons.refresh, l10n.mealPlanGenerateSuggestions),
        ),
      ],
    );
  }

  Widget _menuRow(IconData icon, String label) => Row(
        children: <Widget>[
          Icon(icon, size: 20),
          const SizedBox(width: AppDimens.md),
          Flexible(child: Text(label)),
        ],
      );

  Widget _recovery(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(AppDimens.md),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(context.l10n.mealplanOutcomeUnknown),
            if (_store.readError != null) ...[
              const SizedBox(height: AppDimens.xs),
              Text(apiErrorMessage(context.l10n, _store.readError),
                  style: const TextStyle(color: AppColors.error)),
            ],
            const SizedBox(height: AppDimens.md),
            AppButton(
              label: context.l10n.mealplanReadAgain,
              variant: AppButtonVariant.secondary,
              isLoading: _store.isReading,
              onPressed: _store.isReading ? null : _store.recheck,
            ),
            const SizedBox(height: AppDimens.sm),
            AppButton(
              label: context.l10n.mealplanContinueSnapshot,
              onPressed:
                  _store.canContinue ? _store.continueFromSnapshot : null,
            ),
          ]),
        ),
      );

  ShoppingListSink _shoppingSink() {
    // Suggestion detail cũng có thể được mở trực tiếp qua deep-link, không chỉ
    // từ IndexedStack shell. Binding bảo đảm luôn có sink thật trong cả hai.
    ShoppingListBinding().dependencies();
    return Get.find<ShoppingListSink>();
  }
}

enum _DetailAction { reload, regenerate }

class _SuggestionPager extends StatelessWidget {
  const _SuggestionPager({
    required this.current,
    required this.total,
    required this.canGoPrevious,
    required this.canGoNext,
    required this.onPrevious,
    required this.onNext,
  });

  final int current;
  final int total;
  final bool canGoPrevious;
  final bool canGoNext;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          _PagerButton(
            icon: Icons.chevron_left_rounded,
            enabled: canGoPrevious,
            onPressed: onPrevious,
          ),
          Semantics(
            label: '$current/$total',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                for (var i = 1; i <= total; i++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: i == current ? 18 : 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: i == current
                          ? AppColors.primary
                          : context.appColors.border,
                      borderRadius: BorderRadius.circular(AppDimens.radiusPill),
                    ),
                  ),
              ],
            ),
          ),
          _PagerButton(
            icon: Icons.chevron_right_rounded,
            enabled: canGoNext,
            onPressed: onNext,
          ),
        ],
      );
}

class _PagerButton extends StatelessWidget {
  const _PagerButton({
    required this.icon,
    required this.enabled,
    required this.onPressed,
  });

  final IconData icon;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
        visualDensity: VisualDensity.compact,
        onPressed: enabled ? onPressed : null,
        icon: Icon(icon),
        color: AppColors.primaryDark,
        disabledColor: context.appColors.textDisabled,
      );
}
