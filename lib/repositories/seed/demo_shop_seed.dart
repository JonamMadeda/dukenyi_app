import 'dart:math';

import '../../models/expense.dart';
import '../../models/product.dart';
import '../../models/purchase_order.dart';
import '../../models/restock.dart';
import '../../models/sale.dart';
import '../../models/sale_return.dart';
import '../../models/saleitem.dart';
import '../../models/userrole.dart';
import 'electronics_products.dart';
import 'shop_seed_source.dart';

class DemoShopSeedSource extends ShopSeedSource {
  final DateTime? today;
  const DemoShopSeedSource({this.today});

  @override
  ShopSeedData create() {
    final now = (today ?? DateTime.now()).toLocal();
    final random = Random(42);
    final products = electronicsProducts();
    final balances = [for (final product in products) product.quantity];
    final sales = <Sale>[];
    final restocks = <Restock>[];

    final choices = [
      ...List<int>.generate(products.length, (index) => index),
      12,
      12,
      15,
      15,
      20,
      20,
      26,
      26,
      32,
      38,
      42,
      46,
      55,
      58,
      65,
    ];

    for (var offset = 0; offset < 365; offset++) {
      final day = DateTime(now.year, now.month, now.day - offset);
      final number = 2 + random.nextInt(5) + (day.weekday >= 6 ? 1 : 0);
      final elapsed = now.difference(day).inMilliseconds;

      for (var index = 0; index < number; index++) {
        final indexes = <int>{};
        final lineCount = 1 + random.nextInt(3);
        while (indexes.length < lineCount) {
          indexes.add(choices[random.nextInt(choices.length)]);
        }

        final items = <SaleItem>[];
        for (final productIndex in indexes) {
          final product = products[productIndex];
          final quantity = product.sellingPrice >= 10000
              ? 1
              : 1 + random.nextInt(productIndex < 28 ? 4 : 2);
          balances[productIndex] += quantity;
          final gross = product.sellingPrice * quantity;
          final discount = random.nextInt(10) == 0 ? gross ~/ 25 : 0;
          items.add(SaleItem(
            productId: product.id,
            productName: product.name,
            quantity: quantity,
            buyingPriceAtSale: product.buyingPrice,
            sellingPriceAtSale: product.sellingPrice,
            discountAmount: discount,
          ));
        }

        final paymentMethod =
            random.nextBool() ? PaymentMethod.cash : PaymentMethod.mpesa;
        final saleDate = offset == 0
            ? day.add(Duration(
                milliseconds: elapsed > 0 ? random.nextInt(elapsed) : 0))
            : DateTime(day.year, day.month, day.day, 8 + random.nextInt(12),
                random.nextInt(60));
        final operatorIndex = random.nextInt(4);
        final role = operatorIndex == 0 ? UserRole.owner : UserRole.attendant;
        sales.add(Sale(
          id: 'electronics-sale-$offset-$index',
          shopId: 'dukenyi-001',
          createdAt: saleDate,
          paymentMethod: paymentMethod,
          role: role,
          operatorId: 'demo-operator-$operatorIndex',
          operatorName: operatorIndex == 0
              ? 'Shop owner'
              : 'Sales attendant $operatorIndex',
          paymentReference: paymentMethod == PaymentMethod.mpesa
              ? 'DEMO${(offset * 100 + index).toString().padLeft(6, '0')}'
              : null,
          items: items,
        ));
      }

      // Today's sales are placed relative to the actual current time. Start
      // reverse ledger generation on prior days so every restock precedes
      // the sales it supplies, including when the app is opened early.
      if (offset == 0) continue;
      for (var index = 0; index < products.length; index++) {
        final product = products[index];
        final excess = balances[index] - product.quantity;
        if (excess < 18 || (excess < 45 && random.nextDouble() > .45)) {
          continue;
        }
        final quantity = min(excess, 20 + random.nextInt(26));
        balances[index] -= quantity;
        restocks.add(Restock(
          id: 'electronics-restock-$offset-$index',
          productId: product.id,
          productName: product.name,
          quantity: quantity,
          buyingPrice: product.buyingPrice,
          createdAt: DateTime(day.year, day.month, day.day, 6),
          actorRole: 'owner',
        ));
      }
    }

    return ShopSeedData(
      products: products,
      sales: sales,
      saleReturns: _returns(sales, now),
      restocks: restocks,
      purchaseOrders: _purchaseOrders(products, now),
      expenses: _expenses(now),
    );
  }

  List<SaleReturn> _returns(List<Sale> sales, DateTime now) {
    final candidates = sales
        .where((sale) =>
            sale.createdAt.isBefore(now.subtract(const Duration(days: 7))))
        .toList();
    if (candidates.length < 6) return const [];
    const reasons = [
      'Incorrect accessory supplied',
      'Intermittent charging fault',
      'Customer changed phone model',
      'Packaging damaged before handover',
      'Audio connection issue',
      'Duplicate item returned',
    ];
    return [
      for (var index = 0; index < reasons.length; index++)
        _returnFor(
          candidates[(index + 1) * candidates.length ~/ (reasons.length + 1)],
          index,
          reasons[index],
        ),
    ];
  }

  SaleReturn _returnFor(Sale sale, int index, String reason) {
    final item = sale.items.first;
    final unitRefund = max(1, item.total ~/ item.quantity);
    return SaleReturn(
      id: 'electronics-return-$index',
      saleId: sale.id,
      createdAt: sale.createdAt.add(const Duration(hours: 2)),
      refundMethod: index.isEven ? PaymentMethod.mpesa : PaymentMethod.cash,
      reason: reason,
      actorRole: UserRole.owner,
      actorName: 'Shop owner',
      actorId: 'demo-operator-0',
      items: [
        SaleReturnItem(
          productId: item.productId,
          productName: item.productName,
          quantity: 1,
          refundAmount: unitRefund,
          costAmount: item.buyingPriceAtSale,
          restocked: false,
        ),
      ],
    );
  }

  List<PurchaseOrder> _purchaseOrders(List<Product> products, DateTime now) {
    final lowStock = products.where((product) => product.isLowStock).toList();
    final orderProducts = lowStock.take(5).toList();
    return [
      for (var index = 0; index < orderProducts.length; index++)
        PurchaseOrder(
          id: 'electronics-order-$index',
          productId: orderProducts[index].id,
          productName: orderProducts[index].name,
          supplier: const [
            'Nairobi Electronics Supply',
            'City Centre Digital Wholesale',
            'Eastlands Accessories Distributor',
          ][index % 3],
          quantity: max(
            4,
            orderProducts[index].reorderTarget - orderProducts[index].quantity,
          ),
          receivedQuantity: 0,
          buyingPrice: orderProducts[index].buyingPrice,
          createdAt: now.subtract(Duration(days: 2 + index * 6)),
          expectedAt: now.add(Duration(days: index.isEven ? 3 : -index)),
          cancelled: index == orderProducts.length - 1,
          actorRole: 'owner',
        ),
    ];
  }

  List<Expense> _expenses(DateTime now) {
    final random = Random(84);
    const rows = [
      ('Transport', 'Supplier collection and delivery', 450, 1800),
      ('Utilities', 'Electricity and shop lighting', 900, 2600),
      ('Internet', 'Shop internet bundle', 1200, 2500),
      ('Packaging', 'Small bags, labels and protective wrap', 350, 1400),
      ('Repairs', 'Shop equipment and display repairs', 500, 3200),
      ('Payment fees', 'Mobile money transaction charges', 100, 900),
      ('Supplies', 'Cleaning and counter supplies', 250, 1000),
      ('Marketing', 'Local promotion and printed notices', 400, 1800),
    ];
    final expenses = <Expense>[];
    var offset = 0;
    var index = 0;
    while (offset < 365) {
      final row = rows[index % rows.length];
      final candidateDate = DateTime(
        now.year,
        now.month,
        now.day - offset,
        8 + random.nextInt(10),
      );
      final date = candidateDate.isAfter(now) ? now : candidateDate;
      expenses.add(Expense(
        id: 'electronics-expense-$offset',
        category: row.$1,
        description: row.$2,
        amount: row.$3 + random.nextInt(row.$4 - row.$3 + 1),
        date: date,
      ));

      if (offset % 30 == 0) {
        final rentDate = DateTime(date.year, date.month, 1, 9);
        expenses.add(Expense(
          id: 'electronics-rent-$offset',
          category: 'Rent',
          description: 'Monthly shop rent',
          amount: 18000,
          date: rentDate.isAfter(now) ? now : rentDate,
        ));
      }
      offset += 2 + random.nextInt(3);
      index++;
    }
    return expenses;
  }

  @override
  List<Expense> upgradeExpenses() =>
      _expenses((today ?? DateTime.now()).toLocal());
}
