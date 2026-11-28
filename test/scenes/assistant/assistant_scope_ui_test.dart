import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_kitchen_mobile/scenes/assistant/data/assistant_mapper.dart';
import 'package:smart_kitchen_mobile/scenes/assistant/domain/assistant_models.dart';
import 'package:smart_kitchen_mobile/scenes/assistant/widgets/assistant_chat_view.dart';
import 'package:smart_kitchen_mobile/scenes/assistant/widgets/assistant_message_widgets.dart';

import '../../helpers/pump_app.dart';

/// MA-11c (agent-assistant.md §4.1.6): chip gợi ý kèm câu từ chối, bong bóng
/// "đang suy nghĩ", nhãn tiến trình theo tên tool thật.
void main() {
  Map<String, dynamic> reply(Object? prompts) => <String, dynamic>{
        'turnId': 't1',
        'answer': 'Câu này nằm ngoài phạm vi của mình rồi.',
        'agent': 'cooking',
        'suspectedDishes': <Object>[],
        'needsInput': false,
        'fallback': false,
        if (prompts != null) 'suggestedPrompts': prompts,
      };

  group('mapper suggestedPrompts', () {
    test('giữ chuỗi khác rỗng, tối đa 3', () {
      final r = mapAssistantReply(
          reply(<Object?>['Hết me thì sao?', '', 5, null, 'B', 'C', 'D']));
      expect(r.suggestedPrompts, <String>['Hết me thì sao?', 'B', 'C']);
    });

    test('lượt cũ không có trường ⇒ rỗng', () {
      expect(mapAssistantReply(reply(null)).suggestedPrompts, isEmpty);
    });
  });

  group('chip gợi ý', () {
    final message = AssistMessage(
      role: AssistRole.assistant,
      text: 'Câu này nằm ngoài phạm vi của mình rồi.',
      reply: mapAssistantReply(
          reply(<String>['Hết me thì thay bằng gì?', 'Bước 1 làm thế nào?'])),
    );

    testWidgets('chạm chip ⇒ gửi đúng câu', (tester) async {
      final sent = <String>[];
      await tester.pumpAppWidget(
          AssistantReplyView(message: message, onAnswer: sent.add));
      expect(find.widgetWithText(ActionChip, 'Bước 1 làm thế nào?'),
          findsOneWidget);
      await tester.tap(find.text('Hết me thì thay bằng gì?'));
      expect(sent, <String>['Hết me thì thay bằng gì?']);
    });

    testWidgets('tin cũ (onAnswer null) ⇒ chip hiện nhưng không bấm được',
        (tester) async {
      await tester.pumpAppWidget(AssistantReplyView(message: message));
      final chip = tester.widget<ActionChip>(
          find.widgetWithText(ActionChip, 'Hết me thì thay bằng gì?'));
      expect(chip.onPressed, isNull);
    });
  });

  group('bong bóng đang suy nghĩ', () {
    testWidgets('hiện nhãn + chú thích, ba chấm chuyển động', (tester) async {
      await tester.pumpAppWidget(const AssistantThinkingBubble(
          label: 'Trợ lý đang suy nghĩ, bạn chờ chút nhé',
          footnote: 'Câu hỏi này cần thêm chút thời gian'));
      expect(find.text('Trợ lý đang suy nghĩ, bạn chờ chút nhé'), findsOneWidget);
      expect(find.text('Câu hỏi này cần thêm chút thời gian'), findsOneWidget);
      // Độ nhấc (trục y) của chấm đầu: 0 lúc bắt đầu, âm (nhấc lên) sau 150 ms.
      double lift() => tester
          .widget<Transform>(find
              .descendant(
                  of: find.byType(AssistantThinkingBubble),
                  matching: find.byType(Transform))
              .first)
          .transform
          .getTranslation()
          .y;
      expect(lift(), 0);
      await tester.pump(const Duration(milliseconds: 150));
      expect(lift(), lessThan(0));
      expect(tester.hasRunningAnimations, isTrue);
    });

    testWidgets('giảm chuyển động ⇒ chấm đứng yên', (tester) async {
      await tester.pumpAppWidget(const MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: AssistantThinkingBubble(label: 'x'),
      ));
      expect(tester.hasRunningAnimations, isFalse);
      await tester.pumpAndSettle();
    });
  });

  testWidgets('nhãn tiến trình theo tên tool thật', (tester) async {
    late BuildContext ctx;
    await tester.pumpAppWidget(Builder(builder: (c) {
      ctx = c;
      return const SizedBox();
    }));
    String label(String? tool) => assistantProgressText(ctx, tool);
    expect(label('substitute_ingredient'), 'đang tìm nguyên liệu thay thế…');
    expect(label('answer_step_question'), 'đang đọc công thức…');
    expect(label('get_recipe'), 'đang đọc công thức…');
    expect(label('scale_recipe'), 'đang tính khẩu phần…');
    expect(label('assess_allergen_risk'), 'đang kiểm dị ứng…');
    expect(label('search_candidates'), 'đang tìm món…');
    expect(label('compose_menu'), 'đang tìm món…');
    expect(label(null), 'Trợ lý đang suy nghĩ, bạn chờ chút nhé');
    expect(label('plan_view'), 'Trợ lý đang suy nghĩ, bạn chờ chút nhé');
  });
}
