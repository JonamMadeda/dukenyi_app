import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nerea_shop/models/sale.dart';
import 'package:nerea_shop/repositories/mock/mock_shop_store.dart';
import 'package:nerea_shop/screens/sales_history_screen.dart';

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
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SalesHistoryScreen(store: store)),
    ));
    expect(find.text('2 sales'), findsOneWidget);
    await tester.tap(find.text('Day'));
    await tester.pumpAndSettle();
    expect(find.text('1 sale'), findsOneWidget);
    await tester.tap(find.byType(InkWell).last);
    await tester.pumpAndSettle();
    expect(find.text('Sale details'), findsOneWidget);
    Navigator.of(tester.element(find.text('Sale details'))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Previous period'));
    await tester.pumpAndSettle();
    expect(find.text('No sales in this period'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    store.dispose();
  });
}
