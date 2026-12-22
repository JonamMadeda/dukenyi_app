import 'userrole.dart';

class SaleReturnItem {
  final String productId;
  final String productName;
  final int quantity;
  final int refundAmount;
  final int costAmount;
  final bool restocked;

  const SaleReturnItem({
    required this.productId,
    required this.productName,
    required this.quantity,
    required this.refundAmount,
    required this.costAmount,
    required this.restocked,
  });
}

class SaleReturn {
  final String id;
  final String saleId;
  final DateTime createdAt;
  final PaymentMethod refundMethod;
  final String reason;
  final UserRole actorRole;
  final String? actorId;
  final String? actorName;
  final List<SaleReturnItem> items;

  SaleReturn({
    required this.id,
    required this.saleId,
    required this.createdAt,
    required this.refundMethod,
    required this.reason,
    required this.actorRole,
    required List<SaleReturnItem> items,
    this.actorId,
    this.actorName,
  }) : items = List.unmodifiable(items);

  int get refundTotal => items.fold(0, (sum, item) => sum + item.refundAmount);
  int get costTotal => items.fold(0, (sum, item) => sum + item.costAmount);
  int get profitReversal => refundTotal - costTotal;
}
