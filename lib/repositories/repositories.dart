import '../models/product.dart';
import '../models/sale.dart';
import '../models/restock.dart';
import '../models/dailysummary.dart';
import '../models/userrole.dart';
import '../models/expense.dart';
import '../models/stock_movement.dart';
import '../models/daily_tools.dart';
import '../data/shop_snapshot.dart';

abstract interface class ProductRepository {
  List<Product> get products;
  void saveProduct(Product product);
  void adjustStock(String id, int quantity, {String reason = 'Stock count'});
  List<StockMovement> get stockMovements;
}

abstract interface class SalesRepository {
  List<Sale> get sales;
  void recordSale(
    Map<String, int> quantities,
    PaymentMethod payment,
    UserRole role,
  );
  void voidSale(String id);
}

abstract interface class RestockRepository {
  List<Restock> get restocks;
  void recordRestock(String id, int quantity, int buyingPrice);
}

abstract interface class SummaryRepository {
  DailySummary summarize(SummaryPeriod period);
}

abstract interface class ExpenseRepository {
  List<Expense> get expenses;
  void recordExpense(
      String category, String description, int amount, DateTime date);
  void voidExpense(String id);
}

abstract interface class DailyToolsRepository {
  List<ClosingRecord> get closings;
  List<StockCountRecord> get stockCounts;
  void recordClosing(DateTime day, int cash, int mpesa);
  void recordStockCount(Map<String, int> actual, Map<String, int> expected);
  ShopSnapshot exportSnapshot();
  void restoreSnapshot(ShopSnapshot snapshot);
}
