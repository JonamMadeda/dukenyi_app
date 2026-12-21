import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nerea_shop/models/userrole.dart';
import 'package:nerea_shop/models/dailysummary.dart';
import 'package:nerea_shop/repositories/persistent_shop_store.dart';
import 'package:nerea_shop/repositories/seed/sample_products.dart';
import 'package:nerea_shop/repositories/seed/shop_seed_source.dart';
import 'package:sembast/sembast_io.dart';

void main() {
  test('sales and stock survive reopening the local database', () async {
    final directory = await Directory.systemTemp.createTemp('nerea_test_');
    final path = '${directory.path}/shop.db';
    try {
      final store = await PersistentShopStore.openDatabase(
        await databaseFactoryIo.openDatabase(path),
        seedSource: const _TestCatalog(),
      );
      expect(store.sales, isEmpty);
      final product = store.products.first;
      store.recordRestock(product.id, 3, 99);
      store.recordSale({product.id: 2}, PaymentMethod.mpesa, UserRole.owner);
      store.recordExpense('Transport', 'Delivery', 250, DateTime.now());
      store.adjustStock(product.id, product.quantity, reason: 'Damaged');
      final sale = store.sales.single;
      await store.flush();
      await store.close();
      store.dispose();

      final reopened = await PersistentShopStore.openDatabase(
        await databaseFactoryIo.openDatabase(path),
      );
      expect(reopened.sales.single.id, sale.id);
      expect(reopened.sales.single.paymentMethod, PaymentMethod.mpesa);
      expect(reopened.sales.single.items.single.buyingPriceAtSale, 99);
      expect(reopened.products.first.quantity, product.quantity);
      expect(reopened.restocks.single.quantity, 3);
      expect(reopened.expenses.single.amount, 250);
      expect(reopened.summarize(SummaryPeriod.today).expenses, 250);
      expect(
          reopened.stockMovements
              .any((m) => m.detail == 'Damaged' && m.delta == -1),
          isTrue);
      await reopened.close();
      reopened.dispose();
    } finally {
      await directory.delete(recursive: true);
    }
  });
}

class _TestCatalog extends ShopSeedSource {
  const _TestCatalog();
  @override
  ShopSeedData create() => ShopSeedData(products: sampleProducts());
}
