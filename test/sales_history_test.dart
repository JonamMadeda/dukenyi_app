import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:dukenyi/models/sale.dart';
import 'package:dukenyi/models/dailysummary.dart';
import 'package:dukenyi/repositories/mock/mock_shop_store.dart';
import 'package:dukenyi/screens/sales_history_screen.dart';

void main() {
  testWidgets('history filters dates and opens transaction details',
      (tester) async {
    final seed = MockShopStore();
    final template = seed.sales.first;
    final now = DateTime.now();
    final store = MockShopStore.fromData(
      products: seed.products,
      restocks: [],
      sales: [
        for (final date in [now, DateTime(now.year - 1, 1, 1)])
          Sale(
            id: date.toIso8601String(),
            shopId: template.shopId,
            createdAt: date,
            paymentMethod: template.paymentMethod,
            role: template.role,
            items: template.items,
          ),
      ],
    );
    seed.dispose();
    var openedPos = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SalesHistoryScreen(
          store: store,
          onOpenPos: () => openedPos = true,
        ),
      ),
    ));
    expect(find.text('Sales history'), findsOneWidget);
    expect(find.textContaining('2 sales'), findsOneWidget);
    await tester.tap(find.text('New sale'));
    expect(openedPos, isTrue);
    await tester.tap(find.byTooltip('Choose date range'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Today'));
    await tester.pumpAndSettle();
    expect(find.textContaining('1 sale'), findsOneWidget);
    await tester.tap(find.byType(InkWell).last);
    await tester.pumpAndSettle();
    expect(find.text('Sale details'), findsOneWidget);
    Navigator.of(tester.element(find.text('Sale details'))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Previous period'));
    await tester.pumpAndSettle();
    expect(find.text('No transactions in this period.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    store.dispose();
  });

  testWidgets('owner can record a partial return from sale history',
      (tester) async {
    final seed = MockShopStore();
    final sale = seed.sales.first;
    final store = MockShopStore.fromData(
      products: seed.products,
      restocks: [],
      sales: [sale],
    );
    seed.dispose();
    final beforeTotal = store.summarize(SummaryPeriod.today).totalSales;
    final beforeQuantity = store.products
        .firstWhere((product) => product.id == sale.items.first.productId)
        .quantity;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SalesHistoryScreen(store: store)),
    ));

    // History is a table now: open the sale via its View action.
    await tester.tap(find.byTooltip('View sale ${sale.reference}'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -320));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Record return'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.add_circle_outline).first);
    await tester.enterText(
      find.byType(TextField).last,
      'Damaged packaging',
    );
    await tester.pump();
    await tester.tap(find.text('Save return'));
    await tester.pumpAndSettle();

    expect(store.saleReturns, hasLength(1));
    expect(store.saleReturns.single.reason, 'Damaged packaging');
    expect(
      store.summarize(SummaryPeriod.today).totalSales,
      beforeTotal - store.saleReturns.single.refundTotal,
    );
    expect(
      store.products
          .firstWhere((product) => product.id == sale.items.first.productId)
          .quantity,
      beforeQuantity + 1,
    );
    expect(find.textContaining('Return ·'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    store.dispose();
  });
}
