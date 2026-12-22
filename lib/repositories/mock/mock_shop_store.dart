import '../../models/restock.dart';
import '../../models/sale.dart';
import '../../models/saleitem.dart';
import '../../models/userrole.dart';
import '../local_shop_store.dart';
import '../seed/sample_products.dart';
import '../seed/shop_seed_source.dart';

class MockShopStore extends LocalShopStore {
  MockShopStore() : this.fromSeed(_testSeed());

  MockShopStore.fromData({
    required super.products,
    required super.sales,
    required super.restocks,
    super.saleReturns = const [],
    super.purchaseOrders = const [],
    super.expenses = const [],
  }) : super.fromData();

  MockShopStore.fromSeed(ShopSeedData data)
      : super.fromData(
          products: data.products,
          sales: data.sales,
          restocks: data.restocks,
          saleReturns: data.saleReturns,
          purchaseOrders: data.purchaseOrders,
          expenses: data.expenses,
        );

  static ShopSeedData _testSeed() {
    final products = sampleProducts();
    final sales = <Sale>[];
    final restocks = <Restock>[];
    final now = DateTime.now();
    for (var day = 0; day < 5; day++) {
      final date = now.subtract(Duration(days: day));
      final p = products[day];
      final q = products[(day + 4) % products.length];
      sales.add(Sale(
        id: 'test-sale-$day',
        shopId: LocalShopStore.shopId,
        createdAt: date,
        paymentMethod: day.isEven ? PaymentMethod.cash : PaymentMethod.mpesa,
        role: UserRole.attendant,
        items: [
          for (final item in [(p, 2), (q, 1)])
            SaleItem(
              productId: item.$1.id,
              productName: item.$1.name,
              quantity: item.$2,
              buyingPriceAtSale: item.$1.buyingPrice,
              sellingPriceAtSale: item.$1.sellingPrice,
            ),
        ],
      ));
      restocks.add(Restock(
        id: 'test-restock-$day',
        productId: p.id,
        productName: p.name,
        quantity: 10,
        buyingPrice: p.buyingPrice,
        createdAt: date,
      ));
    }
    return ShopSeedData(products: products, sales: sales, restocks: restocks);
  }
}
