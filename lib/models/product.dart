class Product {
  final String id;
  final String name;
  final int buyingPrice;
  final int sellingPrice;
  final int quantity;
  final int lowStockThreshold;
  final int? targetStockLevel;
  final String? sku;
  final String? barcode;
  final String? category;
  final DateTime? catalogUpdatedAt;
  const Product({
    required this.id,
    required this.name,
    required this.buyingPrice,
    required this.sellingPrice,
    required this.quantity,
    required this.lowStockThreshold,
    this.targetStockLevel,
    this.sku,
    this.barcode,
    this.category,
    this.catalogUpdatedAt,
  });
  bool get isLowStock => quantity <= lowStockThreshold;
  int get reorderTarget =>
      targetStockLevel ?? (lowStockThreshold > 0 ? 2 * lowStockThreshold : 1);
  Product copyWith({
    String? name,
    int? buyingPrice,
    int? sellingPrice,
    int? quantity,
    int? lowStockThreshold,
    int? targetStockLevel,
    String? sku,
    String? barcode,
    String? category,
    bool clearSku = false,
    bool clearBarcode = false,
    bool clearCategory = false,
    DateTime? catalogUpdatedAt,
  }) =>
      Product(
        id: id,
        name: name ?? this.name,
        buyingPrice: buyingPrice ?? this.buyingPrice,
        sellingPrice: sellingPrice ?? this.sellingPrice,
        quantity: quantity ?? this.quantity,
        lowStockThreshold: lowStockThreshold ?? this.lowStockThreshold,
        targetStockLevel: targetStockLevel ?? this.targetStockLevel,
        sku: clearSku ? null : sku ?? this.sku,
        barcode: clearBarcode ? null : barcode ?? this.barcode,
        category: clearCategory ? null : category ?? this.category,
        catalogUpdatedAt: catalogUpdatedAt ?? this.catalogUpdatedAt,
      );
}
