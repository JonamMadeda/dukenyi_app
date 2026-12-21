import 'dart:math';

import '../../models/restock.dart';
import '../../models/sale.dart';
import '../../models/saleitem.dart';
import '../../models/userrole.dart';
import '../../models/expense.dart';
import 'sample_products.dart';
import 'shop_seed_source.dart';

class DemoShopSeedSource extends ShopSeedSource {
  final DateTime? today;
  const DemoShopSeedSource({this.today});

  @override
  ShopSeedData create() {
    final now = (today ?? DateTime.now()).toLocal();
    final random = Random(42);
    final products = sampleProducts();
    final balances = [for (final p in products) p.quantity];
    final sales = <Sale>[];
    final restocks = <Restock>[];
    // Popular staples appear more often in baskets.
    const choices = [
      0,
      0,
      1,
      2,
      2,
      3,
      3,
      4,
      4,
      5,
      5,
      6,
      7,
      8,
      9,
      9,
      10,
      11,
      12,
      13
    ];

    // Work backwards from the displayed stock balances. Each simulated
    // restock occurs before that day's sales and never creates negative stock.
    for (var offset = 0; offset < max(30, now.day); offset++) {
      final day = DateTime(now.year, now.month, now.day - offset);
      final number = 4 + random.nextInt(5) + (day.weekday >= 6 ? 2 : 0);
      final elapsed = now.difference(day).inMilliseconds;
      for (var index = 0; index < number; index++) {
        final indexes = <int>{};
        final lineCount = 1 + random.nextInt(3);
        while (indexes.length < lineCount) {
          indexes.add(choices[random.nextInt(choices.length)]);
        }
        final items = <SaleItem>[];
        for (final productIndex in indexes) {
          final p = products[productIndex];
          final quantity = 1 + random.nextInt(productIndex == 5 ? 6 : 3);
          balances[productIndex] += quantity;
          items.add(SaleItem(
            productId: p.id,
            productName: p.name,
            quantity: quantity,
            buyingPriceAtSale: p.buyingPrice,
            sellingPriceAtSale: p.sellingPrice,
          ));
        }
        final date = offset == 0
            ? day.add(Duration(
                milliseconds: elapsed > 0 ? random.nextInt(elapsed) : 0))
            : DateTime(day.year, day.month, day.day, 8 + random.nextInt(12),
                random.nextInt(60));
        sales.add(Sale(
          id: 'demo-sale-$offset-$index',
          shopId: 'dukenyi-001',
          createdAt: date,
          paymentMethod:
              random.nextBool() ? PaymentMethod.cash : PaymentMethod.mpesa,
          role: UserRole.attendant,
          items: items,
        ));
      }
      for (var index = 0; index < products.length; index++) {
        final p = products[index];
        final excess = balances[index] - p.quantity;
        if (excess < 18 || (excess < 45 && random.nextDouble() > .45)) continue;
        final quantity = min(excess, 20 + random.nextInt(26));
        balances[index] -= quantity;
        restocks.add(Restock(
          id: 'demo-restock-$offset-$index',
          productId: p.id,
          productName: p.name,
          quantity: quantity,
          buyingPrice: p.buyingPrice,
          createdAt: day,
        ));
      }
    }
    return ShopSeedData(
      products: products,
      sales: sales,
      restocks: restocks,
      expenses: upgradeExpenses(),
    );
  }

  @override
  List<Expense> upgradeExpenses() {
    final now = (today ?? DateTime.now()).toLocal();
    const rows = [
      ('Transport', 'Stock delivery transport', 450),
      ('Utilities', 'Electricity top-up', 800),
      ('Supplies', 'Packaging bags', 320),
      ('Transport', 'Supplier collection', 550),
    ];
    return [
      for (var offset = 2, index = 0;
          offset < max(30, now.day);
          offset += 4, index++)
        Expense(
          id: 'demo-expense-$offset',
          category: rows[index % rows.length].$1,
          description: rows[index % rows.length].$2,
          amount: rows[index % rows.length].$3,
          date: DateTime(now.year, now.month, now.day - offset, 8),
        ),
    ];
  }
}
