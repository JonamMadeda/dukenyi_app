class SaleItem {
  final String productId;
  final String productName;
  final int quantity;
  final int buyingPriceAtSale;
  final int sellingPriceAtSale;
  const SaleItem({
    required this.productId,
    required this.productName,
    required this.quantity,
    required this.buyingPriceAtSale,
    required this.sellingPriceAtSale,
  });
  int get total => quantity * sellingPriceAtSale;
  int get profit => quantity * (sellingPriceAtSale - buyingPriceAtSale);
}
