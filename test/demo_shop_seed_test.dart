import 'package:flutter_test/flutter_test.dart';
import 'package:dukenyi/models/userrole.dart';
import 'package:dukenyi/repositories/seed/demo_shop_seed.dart';

void main() {
  test('electronics demo covers a year and key shop scenarios', () {
    final now = DateTime(2026, 12, 20, 14, 30);
    final data = DemoShopSeedSource(today: now).create();
    final days = {
      for (final sale in data.sales)
        DateTime(sale.createdAt.year, sale.createdAt.month, sale.createdAt.day),
    };
    expect(days.length, 365);
    expect(data.products.length, greaterThan(50));
    expect(
      data.products.every((product) =>
          product.name != 'Maize Flour 2kg' &&
          product.id.startsWith('electronics-')),
      isTrue,
    );
    expect(data.sales.length, greaterThan(1000));
    expect(data.restocks, isNotEmpty);
    expect(data.sales.every((s) => !s.createdAt.isAfter(now)), isTrue);
    expect(data.sales.map((s) => s.paymentMethod).toSet(),
        PaymentMethod.values.toSet());
    expect(data.products.any((p) => p.isLowStock), isTrue);
    expect(data.products.any((p) => p.quantity == 0), isTrue);
    expect(data.products.any((p) => p.quantity > 0 && p.isLowStock), isTrue);
    expect(data.products.any((p) => !p.isLowStock), isTrue);
    expect(data.sales.any((sale) => sale.discountAmount > 0), isTrue);
    expect(data.saleReturns, isNotEmpty);
    expect(data.purchaseOrders, isNotEmpty);
    expect(data.purchaseOrders.any((order) => order.isOpen), isTrue);
    expect(data.purchaseOrders.any((order) => order.cancelled), isTrue);
    expect(data.expenses.length, greaterThan(100));
    expect(data.expenses.any((expense) => expense.category == 'Rent'), isTrue);
    expect(
        data.expenses.every((expense) => !expense.date.isAfter(now)), isTrue);

    final balances = {for (final p in data.products) p.id: p.quantity};
    final events = [
      for (final s in data.sales) (s.createdAt, s, null),
      for (final r in data.restocks) (r.createdAt, null, r),
    ]..sort((a, b) => b.$1.compareTo(a.$1));
    for (final (_, sale, restock) in events) {
      if (sale != null) {
        for (final item in sale.items) {
          balances[item.productId] = balances[item.productId]! + item.quantity;
        }
      } else if (restock != null) {
        balances[restock.productId] =
            balances[restock.productId]! - restock.quantity;
        expect(balances[restock.productId], greaterThanOrEqualTo(0));
      }
    }
  });
}
