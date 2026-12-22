import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:dukenyi/models/userrole.dart';
import 'package:dukenyi/models/dailysummary.dart';
import 'package:dukenyi/models/purchase_order.dart';
import 'package:dukenyi/models/sale.dart';
import 'package:dukenyi/models/sale_return.dart';
import 'package:dukenyi/models/saleitem.dart';
import 'package:dukenyi/repositories/persistent_shop_store.dart';
import 'package:dukenyi/repositories/seed/sample_products.dart';
import 'package:dukenyi/repositories/seed/shop_seed_source.dart';
import 'package:sembast/sembast_io.dart';

void main() {
  test('seeded returns and purchase orders survive reopening', () async {
    final directory = await Directory.systemTemp.createTemp('dukenyi_seed_');
    final path = '${directory.path}/demo.db';
    final now = DateTime(2026, 12, 20, 12);
    final product = sampleProducts().first;
    final sale = Sale(
      id: 'seed-sale',
      shopId: 'seed-shop',
      createdAt: now,
      paymentMethod: PaymentMethod.cash,
      role: UserRole.owner,
      items: [
        SaleItem(
          productId: product.id,
          productName: product.name,
          quantity: 1,
          buyingPriceAtSale: product.buyingPrice,
          sellingPriceAtSale: product.sellingPrice,
        ),
      ],
    );
    final seed = _HistorySeed(ShopSeedData(
      products: [product],
      sales: [sale],
      saleReturns: [
        SaleReturn(
          id: 'seed-return',
          saleId: sale.id,
          createdAt: now.add(const Duration(hours: 1)),
          refundMethod: PaymentMethod.cash,
          reason: 'Opened in error',
          actorRole: UserRole.owner,
          items: [
            SaleReturnItem(
              productId: product.id,
              productName: product.name,
              quantity: 1,
              refundAmount: product.sellingPrice,
              costAmount: product.buyingPrice,
              restocked: false,
            ),
          ],
        ),
      ],
      purchaseOrders: [
        PurchaseOrder(
          id: 'seed-order',
          productId: product.id,
          productName: product.name,
          supplier: 'Test supplier',
          quantity: 4,
          receivedQuantity: 0,
          buyingPrice: product.buyingPrice,
          createdAt: now,
        ),
      ],
    ));

    try {
      final store = await PersistentShopStore.openDatabase(
        await databaseFactoryIo.openDatabase(path),
        seedSource: seed,
      );
      await store.flush();
      await store.close();
      store.dispose();

      final reopened = await PersistentShopStore.openDatabase(
        await databaseFactoryIo.openDatabase(path),
      );
      expect(reopened.saleReturns.single.id, 'seed-return');
      expect(reopened.purchaseOrders.single.id, 'seed-order');
      await reopened.close();
      reopened.dispose();
    } finally {
      await directory.delete(recursive: true);
    }
  });

  test('sales and stock survive reopening the local database', () async {
    final directory = await Directory.systemTemp.createTemp('dukenyi_test_');
    final path = '${directory.path}/shop.db';
    try {
      final store = await PersistentShopStore.openDatabase(
        await databaseFactoryIo.openDatabase(path),
        seedSource: const _TestCatalog(),
      );
      expect(store.sales, isEmpty);
      final product = store.products.first;
      store.saveProduct(product.copyWith(
        sku: 'TEST-SKU',
        barcode: '290000000001',
        category: 'Test category',
      ));
      store.recordRestock(product.id, 3, 99);
      store.createPurchaseOrder(product.id, 'Supplier A', 4, 70);
      final order = store.purchaseOrders.single;
      store.receivePurchaseOrder(order.id, 2, 70);
      store.recordSale(
        {product.id: 2},
        PaymentMethod.mpesa,
        UserRole.owner,
        paymentReference: 'TEST123456',
        paymentConfirmed: true,
      );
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
      expect(reopened.sales.single.paymentConfirmed, isTrue);
      expect(reopened.sales.single.paymentReference, 'TEST123456');
      expect(reopened.products.first.sku, 'TEST-SKU');
      expect(reopened.products.first.barcode, '290000000001');
      expect(reopened.products.first.category, 'Test category');
      final blendedAfterRestock =
          ((product.quantity * product.buyingPrice + 3 * 99) /
                  (product.quantity + 3))
              .round();
      expect(
        reopened.sales.single.items.single.buyingPriceAtSale,
        ((blendedAfterRestock * (product.quantity + 3) + 2 * 70) /
                (product.quantity + 5))
            .round(),
      );
      expect(reopened.products.first.quantity, product.quantity);
      expect(reopened.restocks.map((r) => r.quantity), [2, 3]);
      expect(reopened.purchaseOrders.single.outstandingQuantity, 2);
      expect(reopened.expenses.single.amount, 250);
      expect(reopened.summarize(SummaryPeriod.today).expenses, 250);
      expect(
          reopened.stockMovements
              .any((m) => m.detail == 'Damaged' && m.delta == -3),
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

class _HistorySeed extends ShopSeedSource {
  final ShopSeedData data;
  const _HistorySeed(this.data);
  @override
  ShopSeedData create() => data;
}
