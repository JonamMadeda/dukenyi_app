enum StockMovementType { sale, restock, adjustment, saleVoid, saleReturn }

class StockAdjustment {
  final String id;
  final String productId;
  final String productName;
  final int delta;
  final String reason;
  final DateTime date;
  final bool isOpeningBalance;
  final String actorRole;
  const StockAdjustment({
    required this.id,
    required this.productId,
    required this.productName,
    required this.delta,
    required this.reason,
    required this.date,
    this.isOpeningBalance = false,
    this.actorRole = 'unknown',
  });
}

class StockMovement {
  final String productId;
  final String productName;
  final int delta;
  final StockMovementType type;
  final String detail;
  final DateTime date;
  final String actorRole;
  final int? balanceAfter;
  const StockMovement({
    required this.productId,
    required this.productName,
    required this.delta,
    required this.type,
    required this.detail,
    required this.date,
    this.actorRole = 'unknown',
    this.balanceAfter,
  });

  StockMovement copyWith({int? balanceAfter}) => StockMovement(
        productId: productId,
        productName: productName,
        delta: delta,
        type: type,
        detail: detail,
        date: date,
        actorRole: actorRole,
        balanceAfter: balanceAfter ?? this.balanceAfter,
      );
}
