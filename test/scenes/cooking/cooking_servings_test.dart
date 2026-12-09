import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_kitchen_mobile/data/network/api_exception.dart';
import 'package:smart_kitchen_mobile/scenes/cooking/data/cooking_progress_store.dart';
import 'package:smart_kitchen_mobile/scenes/cooking/data/cooking_session_mapper.dart';
import 'package:smart_kitchen_mobile/scenes/cooking/domain/cooking_session.dart';
import 'package:smart_kitchen_mobile/scenes/cooking/domain/cooking_session_step.dart';
import 'package:smart_kitchen_mobile/scenes/cooking/stores/cooking_session_store.dart';
import 'package:smart_kitchen_mobile/scenes/cooking/widgets/cooking_ingredients_sheet.dart';
import 'package:smart_kitchen_mobile/scenes/recipe/domain/recipe.dart';

import '../../helpers/pump_app.dart';
import 'cooking_session_store_test.dart' show MemoryProgressStore;
import 'fake_cooking_api.dart';

/// W1 — số người nấu (cooking-session-screen.md §15.5).
void main() {
  CookingSession session(
          {int? target = 2,
          int? base = 4,
          double qty = 400,
          List<CookingSessionStep>? scaledSteps}) =>
      CookingSession(
        id: 's1',
        householdId: 'h1',
        recipeId: 'r1',
        recipeName: 'Canh chua',
        startedBy: 'u1',
        status: CookingSessionStatusWire.inProgress,
        totalSteps: 3,
        startedAt: DateTime.parse('2026-11-29T07:00:00Z'),
        servingsTarget: target,
        servingsBase: base,
        scaledIngredients: <RecipeIngredient>[
          RecipeIngredient(name: 'Cá lóc', quantity: qty, unit: 'g'),
        ],
        stepsSnapshot: const <CookingSessionStep>[
          CookingSessionStep(stepNumber: 1, instruction: 'Sơ chế'),
          CookingSessionStep(stepNumber: 2, instruction: 'Nấu'),
          CookingSessionStep(stepNumber: 3, instruction: 'Nêm'),
        ],
        scaledSteps: scaledSteps,
      );

  List<CookingSessionStep> litres(int n) => <CookingSessionStep>[
        CookingSessionStep(stepNumber: 1, instruction: 'Đun $n lít nước'),
        const CookingSessionStep(stepNumber: 2, instruction: 'Nấu'),
        const CookingSessionStep(stepNumber: 3, instruction: 'Nêm'),
      ];

  group('mapper', () {
    Map<String, dynamic> wire() => <String, dynamic>{
          'id': 's1',
          'householdId': 'h1',
          'recipeId': 'r1',
          'recipeName': 'Canh chua',
          'startedBy': 'u1',
          'status': 'IN_PROGRESS',
          'totalSteps': 3,
          'startedAt': '2026-11-29T07:00:00Z',
        };

    test('field vắng ⇒ null / rỗng / false', () {
      final s = mapCookingSession(wire());
      expect(s.servingsTarget, isNull);
      expect(s.servingsBase, isNull);
      expect(s.scaledIngredients, isEmpty);
      expect(s.displayIngredients, isEmpty);
      expect(s.servingsCapped, isFalse);
    });

    test('đọc servingsTarget/Snapshot, scaledIngredients ưu tiên snapshot', () {
      final s = mapCookingSession(wire()
        ..addAll(<String, dynamic>{
          'servingsSnapshot': 4,
          'servingsTarget': 2,
          'servingsCapped': true,
          'ingredientsSnapshot': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'Cá lóc', 'quantity': 800, 'unit': 'g'},
          ],
          'scaledIngredients': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'Cá lóc', 'quantity': 400, 'unit': 'g'},
          ],
        }));
      expect(s.servingsTarget, 2);
      expect(s.servingsBase, 4);
      expect(s.servingsCapped, isTrue);
      expect(s.displayIngredients.single.quantity, 400);
    });

    test('recipeServings là số suất gốc, ưu tiên hơn servingsSnapshot', () {
      final s = mapCookingSession(wire()
        ..addAll(<String, dynamic>{
          'servingsSnapshot': 6,
          'servingsTarget': 6,
          'recipeServings': 4,
        }));
      expect(s.servingsBase, 4);
    });

    test('scaledSteps ưu tiên hơn stepsSnapshot; vắng ⇒ dùng snapshot', () {
      Map<String, dynamic> step(String text) =>
          <String, dynamic>{'stepNumber': 1, 'instruction': text};
      final base = wire()
        ..['stepsSnapshot'] = <Map<String, dynamic>>[step('Đun 2 lít nước')];
      expect(mapCookingSession(base).displaySteps!.single.instruction,
          'Đun 2 lít nước');
      final scaled = Map<String, dynamic>.of(base)
        ..['scaledSteps'] = <Map<String, dynamic>>[step('Đun 3 lít nước')];
      expect(mapCookingSession(scaled).displaySteps!.single.instruction,
          'Đun 3 lít nước');
    });
  });

  group('CookingSessionStore — số người', () {
    late FakeCookingApi api;

    CookingSessionStore build({int? initialServings}) => CookingSessionStore(
          cookingApi: api,
          recipeApi: FakeRecipeApi(),
          progressStore: CookingProgressCoordinator(MemoryProgressStore()),
          userId: 'u1',
          entryMode: CookingEntryMode.start,
          recipeId: 'r1',
          initialServings: initialServings,
        );

    setUp(() {
      api = FakeCookingApi()..onStart = (_) async => session();
    });

    Future<void> waitDebounce() => Future<void>.delayed(
        CookingSessionStore.servingsDebounce + const Duration(milliseconds: 50));

    test('start gửi servings khi có, không gửi khi không', () async {
      await build().init();
      await build(initialServings: 6).init();
      expect(api.startServings, <int?>[null, 6]);
    });

    test('bước 1: bấm liên tiếp ⇒ một PATCH với giá trị cuối', () async {
      api.onUpdateServings = (_, n) async => session(target: n, qty: 200.0 * n);
      final store = build();
      await store.init();
      expect(store.canEditServings, isTrue);

      store.changeServings(3);
      store.changeServings(4);
      store.changeServings(5);
      expect(store.servings, 5, reason: 'hiện ngay số vừa chọn');
      await waitDebounce();

      expect(api.updateServingsCalls, <int>[5]);
      expect(store.session!.displayIngredients.single.quantity, 1000);
      expect(store.servings, 5);
      store.dispose();
    });

    test('màn nấu hiện lời bước đã quy, đổi số người thì quy lại', () async {
      api.onStart = (_) async => session(scaledSteps: litres(1));
      api.onUpdateServings = (_, n) async => session(target: n, scaledSteps: litres(n));
      final store = build();
      await store.init();
      expect(store.steps.first.instruction, 'Đun 1 lít nước');

      store.changeServings(6);
      await waitDebounce();
      expect(store.steps.first.instruction, 'Đun 6 lít nước');
      expect(store.steps, hasLength(3));
      store.dispose();
    });

    test('quay về đúng số server ⇒ không gọi PATCH', () async {
      final store = build();
      await store.init();
      store.changeServings(3);
      store.changeServings(2);
      await waitDebounce();
      expect(api.updateServingsCalls, isEmpty);
      store.dispose();
    });

    test('lỗi ⇒ giữ số của server + servingsError', () async {
      api.onUpdateServingsError = NetworkException();
      final store = build();
      await store.init();
      store.changeServings(3);
      await waitDebounce();
      expect(store.servings, 2);
      expect(store.servingsError, isA<NetworkException>());
      store.dispose();
    });

    test('từ bước 2 ⇒ không sửa được, không gọi PATCH', () async {
      final store = build();
      await store.init();
      await store.advanceOrComplete();
      expect(store.currentStep, 2);
      expect(store.canEditServings, isFalse);
      store.changeServings(3);
      await waitDebounce();
      expect(api.updateServingsCalls, isEmpty);
      expect(store.servings, 2);
      store.dispose();
    });

    test('công thức không ghi số suất ⇒ không sửa được', () async {
      api.onStart = (_) async => session(target: null, base: null);
      final store = build();
      await store.init();
      expect(store.canEditServings, isFalse);
      expect(store.servings, isNull);
      store.dispose();
    });
  });

  group('CookingIngredientsSheet', () {
    late FakeCookingApi api;
    late CookingSessionStore store;

    setUp(() async {
      api = FakeCookingApi()..onStart = (_) async => session();
      store = CookingSessionStore(
        cookingApi: api,
        recipeApi: FakeRecipeApi(),
        progressStore: CookingProgressCoordinator(MemoryProgressStore()),
        userId: 'u1',
        entryMode: CookingEntryMode.start,
        recipeId: 'r1',
      );
    });
    tearDown(() => store.dispose());

    testWidgets('bước 1: bộ chọn + "cho 2 người" + lượng từ response',
        (tester) async {
      await tester.runAsync(store.init);
      await tester.pumpAppWidget(CookingIngredientsSheet(store: store));

      expect(find.byKey(const ValueKey<String>('servings-increase')),
          findsOneWidget);
      expect(find.text('Cho 2 người'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('scaled-amounts-notice')),
          findsOneWidget);
      expect(
          find.textContaining('Lượng đã tính cho 2 người (công thức gốc 4 người)'),
          findsOneWidget);
      expect(find.text('Cá lóc'), findsOneWidget);
      expect(find.textContaining('400'), findsOneWidget);
    });

    testWidgets('bước 2: chỉ xem, không có bộ chọn', (tester) async {
      await tester.runAsync(() async {
        await store.init();
        await store.advanceOrComplete();
      });
      await tester.pumpAppWidget(CookingIngredientsSheet(store: store));

      expect(find.byKey(const ValueKey<String>('servings-increase')),
          findsNothing);
      expect(find.byKey(const ValueKey<String>('servings-readonly')),
          findsOneWidget);
      expect(find.text('Cho 2 người'), findsOneWidget);
    });
  });
}
