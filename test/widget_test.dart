import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nerea_shop/main.dart';
import 'package:nerea_shop/models/dailysummary.dart';
import 'package:nerea_shop/repositories/mock/mock_shop_store.dart';

void main() {
  testWidgets('Nerea Shop opens on Summary with the expected tab order',
      (tester) async {
    await tester.pumpWidget(const NereaShopApp());
    expect(find.text('Nerea Shop'), findsOneWidget);
    expect(find.text('Owner dashboard'), findsWidgets);
    final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(bar.selectedIndex, 0);
    expect(
      bar.destinations.cast<NavigationDestination>().map((d) => d.label),
      ['Summary', 'POS', 'Sales', 'Stock'],
    );
    await tester.tap(find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text('Stock'),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Maize Flour 2kg'), findsOneWidget);
    expect(find.text('Stock Management'), findsOneWidget);
  });

  testWidgets('restock from the product list shows a preview and updates stock',
      (tester) async {
    await tester.pumpWidget(const NereaShopApp());
    await tester.tap(find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text('Stock'),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restock').first);
    await tester.pumpAndSettle();
    expect(find.text('Restock Maize Flour 2kg'), findsOneWidget);
    await tester.enterText(
        find.widgetWithText(TextField, 'Quantity brought in'), '3');
    await tester.pump();
    expect(find.text('24 → 27 units'), findsOneWidget);
    await tester.tap(find.text('Save restock'));
    await tester.pumpAndSettle();
    expect(find.text('27 in stock'), findsOneWidget);
    await tester.tap(find.text('Restock history'));
    await tester.pumpAndSettle();
    expect(find.text('Recent restocks'), findsOneWidget);
  });

  testWidgets('mobile checkout records a sale with adjusted quantities',
      (tester) async {
    await tester.pumpWidget(const NereaShopApp());
    await tester.tap(find.text('POS'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Maize Flour 2kg'));
    await tester.pump();
    await tester.tap(find.text('Maize Flour 2kg'));
    await tester.pump();
    expect(find.text('2 items in basket'), findsOneWidget);
    await tester.tap(find.text('Checkout'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remove one Maize Flour 2kg'));
    await tester.pump();
    await tester.tap(find.text('M-Pesa'));
    await tester.pump();
    await tester.tap(find.text('Record sale'));
    await tester.pumpAndSettle();
    expect(find.text('0 items in basket'), findsOneWidget);
    await tester.tap(find.text('Stock'));
    await tester.pumpAndSettle();
    expect(find.text('23 in stock'), findsOneWidget);
  });

  testWidgets('dashboard records expenses and inventory shows movements',
      (tester) async {
    final store = MockShopStore();
    await tester.pumpWidget(NereaShopApp(store: store));
    await tester.tap(find.text('Expenses'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Record expense'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Description'), 'Delivery');
    await tester.enterText(
        find.widgetWithText(TextField, 'Amount (KSh)'), '250');
    await tester.tap(find.text('Save expense'));
    await tester.pumpAndSettle();
    expect(find.text('Delivery'), findsOneWidget);
    expect(store.summarize(SummaryPeriod.today).expenses, 250);
    Navigator.of(tester.element(find.text('Delivery'))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: find.byType(NavigationBar), matching: find.text('Stock')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Stock movements'));
    await tester.pumpAndSettle();
    expect(find.text('Stock movements'), findsOneWidget);
    expect(find.textContaining('Restock ·'), findsWidgets);
  });

  testWidgets('attendant preview shows only POS and restock information',
      (tester) async {
    await tester.pumpWidget(const NereaShopApp());
    await tester.tap(find.byTooltip('Preview role'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Attendant'));
    await tester.pumpAndSettle();
    expect(find.text('Attendant dashboard'), findsWidgets);
    expect(find.text('Expenses'), findsNothing);
    expect(find.text('Total sales'), findsNothing);
    final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(bar.destinations.cast<NavigationDestination>().map((d) => d.label),
        ['Summary', 'POS', 'Restock list']);
    await tester.tap(find.text('Restock list'));
    await tester.pumpAndSettle();
    expect(find.text('Milk 500ml'), findsOneWidget);
    expect(find.text('Edit'), findsNothing);
  });
}
