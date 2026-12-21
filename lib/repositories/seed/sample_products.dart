import '../../models/product.dart';

List<Product> sampleProducts() {
  const rows = <(String, int, int, int, int)>[
    ('Maize Flour 2kg', 125, 155, 24, 5),
    ('Cooking Oil 1L', 210, 260, 14, 4),
    ('Sugar 1kg', 105, 130, 18, 5),
    ('Milk 500ml', 45, 60, 8, 8),
    ('Bread', 48, 65, 12, 4),
    ('Eggs', 14, 20, 45, 10),
    ('Tea Leaves 250g', 110, 140, 9, 3),
    ('Bar Soap', 65, 85, 4, 5),
    ('Airtime 50', 48, 50, 30, 5),
    ('Rice 1kg', 145, 185, 16, 4),
    ('Salt 1kg', 28, 40, 11, 3),
    ('Soda 500ml', 45, 60, 6, 6),
    ('Wheat Flour 2kg', 115, 145, 13, 4),
    ('Green Grams 1kg', 125, 165, 10, 3),
  ];
  return [
    for (var i = 0; i < rows.length; i++)
      Product(
        id: 'p$i',
        name: rows[i].$1,
        buyingPrice: rows[i].$2,
        sellingPrice: rows[i].$3,
        quantity: rows[i].$4,
        lowStockThreshold: rows[i].$5,
      ),
  ];
}
