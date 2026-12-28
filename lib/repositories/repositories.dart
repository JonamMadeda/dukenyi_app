import '../models/product.dart';
import '../models/sale.dart';
import '../models/sale_return.dart';
import '../models/restock.dart';
import '../models/purchase_order.dart';
import '../models/dailysummary.dart';
import '../models/userrole.dart';
import '../models/expense.dart';
import '../models/stock_movement.dart';
import '../models/daily_tools.dart';
import '../models/team_records.dart';
import '../data/shop_snapshot.dart';

abstract interface class ProductRepository {
  List<Product> get products;
  void saveProduct(Product product);

  /// Deletes a product (owner-only). Throws [ArgumentError] with an
  /// actionable message when the caller is not the owner or the product
  /// has linked records (sales, restocks, purchase orders, stock-count
  /// history) that must stay attributable.
  void deleteProduct(String id, {UserRole actorRole = UserRole.owner});
  void adjustStock(
    String id,
    int quantity, {
    String reason = 'Stock count',
    int? expectedQuantity,
    String actorRole = 'owner',
  });
  int? stockLedgerBalance(String id);
  List<StockMovement> get stockMovements;
}

abstract interface class SalesRepository {
  List<Sale> get sales;
  List<SaleReturn> get saleReturns;
  Sale recordSale(
    Map<String, int> quantities,
    PaymentMethod payment,
    UserRole role, {
    Map<String, int>? expectedSellingPrices,
    int discountAmount = 0,
    String? discountReason,
    String? paymentReference,
    int? cashReceived,
    bool paymentConfirmed = false,
    String? operatorId,
    String? operatorName,
  });
  void voidSale(
    String id, {
    String reason = 'Correction',
    String? actorId,
    String? actorName,
    UserRole actorRole = UserRole.owner,
  });
  SaleReturn recordSaleReturn(
    String saleId,
    Map<String, int> quantities, {
    required Map<String, bool> restockByProduct,
    required String reason,
    required PaymentMethod refundMethod,
    String? actorId,
    String? actorName,
    required UserRole actorRole,
  });

  /// Attendant return requests awaiting (or having received) the
  /// owner's decision. Approving one records the actual sale return.
  List<ReturnRequest> get returnRequests;
  ReturnRequest createReturnRequest(
    String saleId,
    Map<String, int> quantities, {
    required Map<String, bool> restockByProduct,
    required String reason,
    required PaymentMethod refundMethod,
    String? requestedById,
    String? requestedByName,
  });
  ReturnRequest decideReturnRequest(
    String requestId, {
    required bool approve,
    String? decisionNote,
    String? actorId,
    String? actorName,
  });
}

abstract interface class RestockRepository {
  List<Restock> get restocks;
  List<PurchaseOrder> get purchaseOrders;
  void recordRestock(String id, int quantity, int buyingPrice,
      {String actorRole = 'owner'});
  void createPurchaseOrder(
    String productId,
    String supplier,
    int quantity,
    int buyingPrice, {
    DateTime? expectedAt,
    String actorRole = 'owner',
    String note = '',
  });
  void receivePurchaseOrder(String orderId, int quantity, int buyingPrice,
      {String actorRole = 'owner'});
  void cancelPurchaseOrder(String orderId);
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
  void recordStockCount(
    Map<String, int> actual,
    Map<String, int> expected, {
    String actorRole = 'owner',
  });
  ShopSnapshot exportSnapshot();
  void restoreSnapshot(ShopSnapshot snapshot);

  /// Attendant end-of-shift handovers and owner broadcast messages.
  List<HandoverRecord> get handovers;
  HandoverRecord recordHandover({
    String? operatorId,
    String? operatorName,
    required int openingFloat,
    required int declaredCash,
    String note = '',
  });
  List<ShopMessage> get messages;
  ShopMessage createMessage(String text, {String? authorName});
}
