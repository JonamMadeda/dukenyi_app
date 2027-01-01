import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:dukenyi/main.dart';
import 'package:dukenyi/models/dailysummary.dart';
import 'package:dukenyi/models/product.dart';
import 'package:dukenyi/repositories/mock/mock_shop_store.dart';
import 'package:dukenyi/theme/dukenyicolors.dart';

void main() {
  testWidgets('Dukenyi opens on Home with the expected tab order',
      (tester) async {
    await tester.pumpWidget(const DukenyiApp());
    expect(find.text('Dukenyi'), findsOneWidget);
    // Owner Home carries its own greeting heading, like the
    // attendant Home, so there is no app-bar subtitle or "Overview".
    expect(find.text('Owner dashboard'), findsNothing);
    expect(find.text('Overview'), findsNothing);
    expect(
      find.textContaining(RegExp(r'^Good (morning|afternoon|evening)$')),
      findsOneWidget,
    );
    expect(find.byTooltip('Preview role'), findsOneWidget);
    // Shop tools and Account are under the app-bar hamburger menu,
    // not permanent icons.
    expect(find.byTooltip('Menu'), findsOneWidget);
    expect(find.byIcon(Icons.menu), findsOneWidget);
    expect(find.byIcon(Icons.more_vert), findsNothing);
    expect(find.byTooltip('Shop tools'), findsNothing);
    expect(find.byTooltip('Account'), findsNothing);
    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    expect(find.text('Shop tools'), findsOneWidget);
    // Menu item icons use the global palette, not the app bar's
    // white IconTheme (invisible on the light menu surface).
    expect(
      tester.widget<Icon>(find.byIcon(Icons.handyman_outlined)).color,
      DukenyiColors.primary,
    );
    expect(find.text('Account'), findsOneWidget);
    await tester.tap(find.text('Account'));
    await tester.pumpAndSettle();
    expect(find.text('Not signed in'), findsOneWidget);
    Navigator.of(tester.element(find.text('Not signed in'))).pop();
    await tester.pumpAndSettle();
    final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(bar.selectedIndex, 0);
    expect(
      bar.destinations.cast<NavigationDestination>().map((d) => d.label),
      ['Home', 'Sales', 'Stock', 'Chat'],
    );
    await tester.tap(find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text('Stock'),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Maize Flour 2kg'), findsOneWidget);
    expect(find.text('Stock Management'), findsOneWidget);
  });

  testWidgets('summary uses a period dropdown and clear financial hierarchy',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const DukenyiApp());
    await tester.pumpAndSettle();

    expect(find.byType(DropdownButtonFormField<SummaryPeriod>), findsOneWidget);
    expect(find.text('Report period'), findsOneWidget);
    expect(find.text('TOTAL SALES'), findsOneWidget);
    expect(find.text('NET PROFIT'), findsOneWidget);
    expect(find.text('GROSS MARGIN'), findsOneWidget);
  });

  testWidgets('stock health cards filter inventory and search narrows results',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const DukenyiApp());
    await tester.tap(find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text('Stock'),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Stock management'), findsOneWidget);
    expect(find.byType(DataTable), findsOneWidget);
    expect(tester.getSize(find.byType(DataTable)).width, greaterThan(328));
    expect(tester.getSize(find.byType(DataTable)).height, greaterThan(600));
    final table = tester.widget<DataTable>(find.byType(DataTable));
    expect(table.dataRowMinHeight, 50);
    expect(table.dataRowMaxHeight, 68);
    expect(table.columns.first.numeric, isFalse);
    expect((table.columns.first.label as SizedBox).width, 48);
    final serialCell = table.rows.first.cells.first.child as SizedBox;
    final serialText = (serialCell.child as Center).child as Text;
    expect(serialCell.width, 48);
    expect(serialText.textAlign, TextAlign.center);
    expect(find.text('Swipe sideways for more columns'), findsNothing);
    expect(find.text('#'), findsOneWidget);
    expect(find.text('ACTIONS'), findsOneWidget);
    expect(find.text('Restock'), findsWidgets);
    expect(find.text('Inventory'), findsOneWidget);
    await tester.tap(find.text('Low stock').first);
    await tester.pumpAndSettle();
    expect(find.text('Low-stock items'), findsOneWidget);
    expect(find.text('Maize Flour 2kg'), findsNothing);

    await tester.tap(find.text('Products').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Maize');
    await tester.pumpAndSettle();
    expect(find.text('Maize Flour 2kg'), findsOneWidget);
    expect(find.text('Inventory'), findsOneWidget);
  });

  testWidgets('large stock lists paginate and sort controls are available',
      (tester) async {
    final products = [
      for (var index = 0; index < 50; index++)
        Product(
          id: 'product-$index',
          name: 'Product $index',
          buyingPrice: 10,
          sellingPrice: 20,
          quantity: switch (index % 10) {
            0 => 0,
            1 => 2,
            2 => 4,
            3 => 5,
            _ => 20 + index % 10,
          },
          lowStockThreshold: 5,
        ),
    ];
    final store = MockShopStore.fromData(
      products: products,
      sales: const [],
      restocks: const [],
    );

    await tester.pumpWidget(DukenyiApp(store: store));
    await tester.tap(find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text('Stock'),
    ));
    await tester.pumpAndSettle();

    expect(find.text('50'), findsOneWidget);
    await tester.tap(find.text('Low stock').first);
    await tester.pumpAndSettle();
    expect(find.text('Low-stock items'), findsOneWidget);
    expect(find.text('15 items'), findsOneWidget);
    await tester.tap(find.text('Products').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Out of stock').first);
    await tester.pumpAndSettle();
    expect(find.text('5 items'), findsOneWidget);
    await tester.tap(find.text('Products').first);
    await tester.pumpAndSettle();
    // The whole page scrolls now, with pagination at the bottom.
    await tester.drag(find.byType(ListView).first, const Offset(0, -1200));
    await tester.pumpAndSettle();
    expect(find.text('1–15 of 50 products'), findsOneWidget);
    expect(find.text('Product 14'), findsNothing);
    await tester.tap(find.byTooltip('Next page'));
    await tester.pumpAndSettle();
    // Changing page returns to the top, so page 2 starts here.
    expect(find.text('16'), findsOneWidget);
    expect(find.text('Product 14'), findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, -1200));
    await tester.pumpAndSettle();
    expect(find.text('16–30 of 50 products'), findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, 1200));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Sort products'));
    await tester.pumpAndSettle();
    expect(find.text('Name A–Z'), findsOneWidget);
  });

  testWidgets('restock from the product list shows a preview and updates stock',
      (tester) async {
    await tester.pumpWidget(const DukenyiApp());
    await tester.tap(find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text('Stock'),
    ));
    await tester.pumpAndSettle();
    final restockAction = find.byTooltip('Restock Maize Flour 2kg');
    // The whole page scrolls now; bring the row into view by scrolling
    // the page itself (ensureVisible only scrolls the table's
    // horizontal scroller here).
    await tester.drag(find.byType(ListView).first, const Offset(0, -1200));
    await tester.pumpAndSettle();
    await tester.ensureVisible(restockAction);
    await tester.pumpAndSettle();
    await tester.tap(restockAction);
    await tester.pumpAndSettle();
    expect(find.text('Restock Maize Flour 2kg'), findsOneWidget);
    await tester.enterText(
        find.widgetWithText(TextField, 'Quantity brought in'), '3');
    await tester.pump();
    expect(find.text('24 → 27 units'), findsOneWidget);
    await tester.tap(find.text('Save restock'));
    await tester.pumpAndSettle();
    expect(find.text('27'), findsOneWidget);
    // Header scrolled away with the page; scroll back to the top for it.
    await tester.drag(find.byType(ListView).first, const Offset(0, 1200));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Stock history and tools'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restock history'));
    await tester.pumpAndSettle();
    expect(find.text('Recent restocks'), findsOneWidget);
  });

  testWidgets('mobile checkout records a sale with adjusted quantities',
      (tester) async {
    await tester.pumpWidget(const DukenyiApp());
    // POS no longer has a nav destination; it opens from Home.
    await tester.tap(find.text('Open POS'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Maize Flour 2kg'));
    await tester.pump();
    await tester.tap(find.text('Maize Flour 2kg'));
    await tester.pump();
    expect(find.text('2 items in basket'), findsOneWidget);
    await tester.tap(find.text('Review & pay'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remove one Maize Flour 2kg'));
    await tester.pump();
    await tester.tap(find.text('M-Pesa'));
    await tester.pump();
    await tester.enterText(
      find.widgetWithText(TextField, 'M-Pesa transaction reference (required)'),
      'TEST123456',
    );
    await tester.pump();
    await tester.tap(find.text('I confirmed the payment was received'));
    await tester.pump();
    await tester.tap(find.text('Record sale'));
    await tester.pumpAndSettle();
    expect(find.text('0 items in basket'), findsOneWidget);
    expect(find.text('Sale receipt'), findsOneWidget);
    await tester.tap(find.byTooltip('Close receipt'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stock'));
    await tester.pumpAndSettle();
    expect(find.text('23'), findsOneWidget);
  });

  testWidgets(
      'POS scans codes, shows low stock and hides zero stock by default',
      (tester) async {
    final store = MockShopStore.fromData(
      products: const [
        Product(
          id: 'cable',
          name: 'USB-C cable',
          buyingPrice: 100,
          sellingPrice: 200,
          quantity: 3,
          lowStockThreshold: 5,
          sku: 'CAB-01',
          barcode: '290000000001',
          category: 'Accessories',
        ),
        Product(
          id: 'charger',
          name: 'Wall charger',
          buyingPrice: 250,
          sellingPrice: 400,
          quantity: 0,
          lowStockThreshold: 2,
          sku: 'CHG-01',
          barcode: '290000000002',
          category: 'Accessories',
        ),
      ],
      sales: const [],
      restocks: const [],
    );
    addTearDown(store.dispose);
    await tester.pumpWidget(DukenyiApp(store: store));
    // POS no longer has a nav destination; it opens from Home.
    await tester.tap(find.text('Open POS'));
    await tester.pumpAndSettle();

    expect(find.text('USB-C cable'), findsOneWidget);
    expect(find.text('Wall charger'), findsNothing);
    expect(find.text('3 · Low stock'), findsOneWidget);

    final search = find.byType(TextField).first;
    await tester.enterText(search, '290000000001');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('1 item in basket'), findsOneWidget);
    expect(find.text('Wall charger'), findsNothing);

    final outOfStockChip = find.text('Out of stock (1)');
    await tester.ensureVisible(outOfStockChip);
    await tester.tap(outOfStockChip);
    await tester.pumpAndSettle();
    expect(find.text('Wall charger'), findsOneWidget);
  });

  testWidgets('cash checkout supports direct quantity entry and records change',
      (tester) async {
    const product = Product(
      id: 'cash-product',
      name: 'Cash product',
      buyingPrice: 100,
      sellingPrice: 200,
      quantity: 10,
      lowStockThreshold: 2,
    );
    final store = MockShopStore.fromData(
      products: const [product],
      sales: const [],
      restocks: const [],
    );
    addTearDown(store.dispose);
    await tester.pumpWidget(DukenyiApp(store: store));
    // POS no longer has a nav destination; it opens from Home.
    await tester.tap(find.text('Open POS'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(product.name));
    await tester.pump();
    await tester.tap(find.text('Review & pay'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '1'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Quantity'), '2');
    await tester.tap(find.text('Update'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Cash received (blank = exact amount)'),
      '${product.sellingPrice * 2 + 50}',
    );
    await tester.pump();
    expect(find.text('Change due · KSh 50'), findsOneWidget);
    await tester.tap(find.text('Record sale'));
    await tester.pumpAndSettle();
    expect(store.sales.single.items.single.quantity, 2);
    expect(store.sales.single.cashReceived, product.sellingPrice * 2 + 50);
    expect(store.sales.single.changeDue, 50);
  });

  testWidgets('dashboard records expenses and inventory shows movements',
      (tester) async {
    final store = MockShopStore();
    await tester.pumpWidget(DukenyiApp(store: store));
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
    await tester.tap(find.byTooltip('Stock history and tools'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stock movements'));
    await tester.pumpAndSettle();
    expect(find.text('Stock movements'), findsOneWidget);
    expect(find.textContaining('Restock ·'), findsWidgets);
  });

  testWidgets('attendant preview shows only POS and restock information',
      (tester) async {
    await tester.pumpWidget(const DukenyiApp());
    await tester.tap(find.byTooltip('Preview role'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Attendant'));
    await tester.pumpAndSettle();
    expect(find.text('Attendant dashboard'), findsNothing);
    expect(find.text('EXPECTED TO HAND OVER'), findsOneWidget);
    expect(find.text('Expenses'), findsNothing);
    expect(find.text('Total sales'), findsNothing);
    final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(bar.destinations.cast<NavigationDestination>().map((d) => d.label),
        ['Home', 'Sell', 'Stock', 'My sales']);
    await tester.tap(find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text('Stock'),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Stock & prices'), findsOneWidget);
    // Rows carry a restock-request action now, so scroll Milk (low
    // stock, below the first couple of rows) into view like a user.
    await tester.drag(find.byType(ListView).last, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(find.text('Milk 500ml'), findsOneWidget);
    expect(find.text('Edit'), findsNothing);
  });
}
