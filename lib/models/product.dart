class Product {
  final String id;
  final String name;
  final int buyingPrice;
  final int sellingPrice;
  final int quantity;
  final int lowStockThreshold;
  const Product({
    required this.id,
    required this.name,
    required this.buyingPrice,
    required this.sellingPrice,
    required this.quantity,
    required this.lowStockThreshold,
  });
  bool get isLowStock => quantity <= lowStockThreshold;
  Product copyWith({
    String? name,
    int? buyingPrice,
    int? sellingPrice,
    int? quantity,
    int? lowStockThreshold,
  }) =>
      Product(
        id: id,
        name: name ?? this.name,
        buyingPrice: buyingPrice ?? this.buyingPrice,
        sellingPrice: sellingPrice ?? this.sellingPrice,
        quantity: quantity ?? this.quantity,
        lowStockThreshold: lowStockThreshold ?? this.lowStockThreshold,
      );
}
