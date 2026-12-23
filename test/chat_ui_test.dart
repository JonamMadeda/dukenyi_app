import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:dukenyi/main.dart';

void main() {
  testWidgets('chat tab shows UI and echoes with placeholder reply', (tester) async {
    await tester.pumpWidget(const DukenyiApp());
    await tester.tap(find.text('Chat'));
    await tester.pumpAndSettle();

    expect(find.text('Dukenyi AI'), findsOneWidget);
    expect(find.text('AI assistant'), findsOneWidget); // app-bar subtitle
    expect(find.textContaining("Hi! I'm Dukenyi AI"), findsOneWidget);
    expect(find.text('How did we sell today?'), findsOneWidget);

    // Send via suggestion chip.
    await tester.tap(find.text('How did we sell today?'));
    await tester.pump();
    expect(find.text('How did we sell today?'), findsWidgets);
    expect(find.text('•••'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    expect(find.textContaining("I'm not connected to the AI service yet"), findsOneWidget);

    // Send via text field + send button.
    await tester.enterText(find.byType(TextField).first, "What's low in stock?");
    await tester.pump();
    await tester.tap(find.byTooltip('Send message'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    expect(find.textContaining("What's low in stock?"), findsWidgets);
    expect(find.text('Dukenyi AI'), findsOneWidget);
  });
}
