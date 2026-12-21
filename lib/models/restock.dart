class Restock {
  final String id;
  final String productId;
  final String productName;
  final int quantity;
  final int buyingPrice;
  final DateTime createdAt;
  const Restock({
    required this.id,
    required this.productId,
    required this.productName,
    required this.quantity,
    required this.buyingPrice,
    required this.createdAt,
  });
  int get cost => quantity * buyingPrice;
}
