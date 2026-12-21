enum StockMovementType { sale, restock, adjustment, saleVoid }

class StockAdjustment {
  final String id;
  final String productId;
  final String productName;
  final int delta;
  final String reason;
  final DateTime date;
  const StockAdjustment({
    required this.id,
    required this.productId,
    required this.productName,
    required this.delta,
    required this.reason,
    required this.date,
  });
}

class StockMovement {
  final String productId;
  final String productName;
  final int delta;
  final StockMovementType type;
  final String detail;
  final DateTime date;
  const StockMovement({
    required this.productId,
    required this.productName,
    required this.delta,
    required this.type,
    required this.detail,
    required this.date,
  });
}
