import 'package:flutter_test/flutter_test.dart';
import 'package:nerea_shop/models/userrole.dart';
import 'package:nerea_shop/repositories/seed/demo_shop_seed.dart';

void main() {
  test('demo covers a month with consistent stock and dated transactions', () {
    final now = DateTime(2026, 12, 20, 14, 30);
    final data = DemoShopSeedSource(today: now).create();
    final days = {
      for (final sale in data.sales)
        DateTime(sale.createdAt.year, sale.createdAt.month, sale.createdAt.day),
    };
    expect(days.length, 30);
    expect(data.sales.length, greaterThan(150));
    expect(data.restocks, isNotEmpty);
    expect(data.sales.every((s) => !s.createdAt.isAfter(now)), isTrue);
    expect(data.sales.map((s) => s.paymentMethod).toSet(),
        PaymentMethod.values.toSet());
    expect(data.products.any((p) => p.isLowStock), isTrue);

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
