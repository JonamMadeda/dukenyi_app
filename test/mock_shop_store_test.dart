import 'package:flutter_test/flutter_test.dart';
import 'package:nerea_shop/models/dailysummary.dart';
import 'package:nerea_shop/models/userrole.dart';
import 'package:nerea_shop/repositories/mock/mock_shop_store.dart';

void main() {
  late MockShopStore store;
  setUp(() => store = MockShopStore());
  tearDown(() => store.dispose());

  test('sale updates stock and summary and preserves price snapshots', () {
    final p = store.products.first;
    final before = store.summarize(SummaryPeriod.today);
    store.recordSale({p.id: 2}, PaymentMethod.cash, UserRole.attendant);
    final sale = store.sales.first;
    expect(store.products.first.quantity, p.quantity - 2);
    expect(
      store.summarize(SummaryPeriod.today).totalSales,
      before.totalSales + p.sellingPrice * 2,
    );
    store.saveProduct(
      store.products.first.copyWith(buyingPrice: 1, sellingPrice: 2),
    );
    expect(sale.items.first.buyingPriceAtSale, p.buyingPrice);
    expect(sale.items.first.sellingPriceAtSale, p.sellingPrice);
    store.voidSale(sale.id);
    expect(store.products.first.quantity, p.quantity);
    expect(store.summarize(SummaryPeriod.today).totalSales, before.totalSales);
    store.voidSale(sale.id);
    expect(store.products.first.quantity, p.quantity);
  });

  test('invalid sale is atomic', () {
    final a = store.products.first;
    final b = store.products[1];
    expect(
      () => store.recordSale(
        {a.id: 1, b.id: b.quantity + 1},
        PaymentMethod.mpesa,
        UserRole.owner,
      ),
      throwsArgumentError,
    );
    expect(store.products.first.quantity, a.quantity);
  });

  test('restock updates quantity, price and spend', () {
    final p = store.products.first;
    final before = store.summarize(SummaryPeriod.today).restockSpend;
    store.recordRestock(p.id, 3, 99);
    expect(store.products.first.quantity, p.quantity + 3);
    expect(store.products.first.buyingPrice, 99);
    expect(store.summarize(SummaryPeriod.today).restockSpend, before + 297);
  });
}
