class PurchaseOrder {
  final String id;
  final String productId;
  final String productName;
  final String supplier;
  final int quantity;
  final int receivedQuantity;
  final int buyingPrice;
  final DateTime createdAt;
  final DateTime? expectedAt;
  final bool cancelled;
  final String actorRole;

  /// Free-text note on the request/order (e.g. an attendant's restock
  /// request reason). Empty when none was given; older records sync
  /// without the field and parse as empty.
  final String note;

  const PurchaseOrder({
    required this.id,
    required this.productId,
    required this.productName,
    required this.supplier,
    required this.quantity,
    required this.receivedQuantity,
    required this.buyingPrice,
    required this.createdAt,
    this.expectedAt,
    this.cancelled = false,
    this.actorRole = 'unknown',
    this.note = '',
  });

  int get outstandingQuantity => quantity - receivedQuantity;
  bool get isOpen => !cancelled && outstandingQuantity > 0;
  bool get isOverReceived => receivedQuantity > quantity;

  PurchaseOrder copyWith({int? receivedQuantity, bool? cancelled}) =>
      PurchaseOrder(
        id: id,
        productId: productId,
        productName: productName,
        supplier: supplier,
        quantity: quantity,
        receivedQuantity: receivedQuantity ?? this.receivedQuantity,
        buyingPrice: buyingPrice,
        createdAt: createdAt,
        expectedAt: expectedAt,
        cancelled: cancelled ?? this.cancelled,
        actorRole: actorRole,
        note: note,
      );
}
