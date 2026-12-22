class SaleItem {
  final String productId;
  final String productName;
  final int quantity;
  final int buyingPriceAtSale;
  final int sellingPriceAtSale;
  final int discountAmount;
  const SaleItem({
    required this.productId,
    required this.productName,
    required this.quantity,
    required this.buyingPriceAtSale,
    required this.sellingPriceAtSale,
    this.discountAmount = 0,
  });
  int get grossTotal => quantity * sellingPriceAtSale;
  int get total => grossTotal - discountAmount;
  int get profit => total - quantity * buyingPriceAtSale;
}
