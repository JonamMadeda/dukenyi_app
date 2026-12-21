import '../../models/product.dart';
import '../../models/restock.dart';
import '../../models/sale.dart';
import '../../models/expense.dart';

class ShopSeedData {
  final List<Product> products;
  final List<Sale> sales;
  final List<Restock> restocks;
  final List<Expense> expenses;
  const ShopSeedData({
    this.products = const [],
    this.sales = const [],
    this.restocks = const [],
    this.expenses = const [],
  });
}

abstract class ShopSeedSource {
  const ShopSeedSource();
  ShopSeedData create();
  List<Expense> upgradeExpenses() => const [];
}

class EmptyShopSeedSource extends ShopSeedSource {
  const EmptyShopSeedSource();
  @override
  ShopSeedData create() => const ShopSeedData();
}
