import '../../models/product.dart';

List<Product> electronicsProducts() {
  const rows = <(String, int, int, int, int, int)>[
    ('Smartphone 64GB', 11200, 13900, 4, 2, 8),
    ('Smartphone 128GB', 16800, 20500, 2, 3, 10),
    ('Android tablet 8-inch', 9800, 12400, 0, 2, 6),
    ('LTE mobile hotspot', 4200, 5600, 7, 2, 8),
    ('Feature phone dual SIM', 1250, 1750, 14, 4, 16),
    ('Smartwatch basic', 2450, 3300, 1, 2, 8),
    ('Android tablet 10-inch', 14800, 18400, 0, 2, 6),
    ('Refurbished smartphone 64GB', 7800, 9900, 3, 2, 8),
    ('E-reader 6-inch', 9200, 11600, 5, 1, 4),
    ('Kids learning tablet', 6200, 7900, 2, 2, 6),
    ('Smartphone screen protector', 180, 350, 28, 8, 32),
    ('Universal phone case', 260, 500, 35, 10, 40),
    ('USB-C wall charger 20W', 620, 950, 9, 8, 32),
    ('USB-C wall charger 33W', 980, 1450, 3, 5, 20),
    ('USB-A wall charger', 380, 650, 16, 6, 24),
    ('USB-C cable 1m', 180, 350, 24, 10, 40),
    ('USB-C cable 2m', 260, 450, 8, 6, 24),
    ('Lightning cable 1m', 320, 550, 2, 5, 20),
    ('Micro-USB cable 1m', 150, 280, 0, 8, 32),
    ('3-in-1 charging cable', 300, 520, 12, 6, 24),
    ('Power bank 10000mAh', 1250, 1850, 7, 5, 20),
    ('Power bank 20000mAh', 2250, 3150, 2, 4, 16),
    ('Wireless charging pad', 780, 1200, 5, 3, 12),
    ('Car phone charger', 420, 700, 11, 5, 20),
    ('Bluetooth selfie remote', 250, 450, 0, 3, 12),
    ('Phone holder adjustable', 350, 600, 13, 5, 20),
    ('Wired earphones with mic', 280, 480, 17, 8, 32),
    ('USB-C earphones', 420, 700, 6, 5, 20),
    ('Laptop 8GB 256GB SSD', 36500, 42900, 3, 2, 6),
    ('Laptop 8GB 512GB SSD', 42800, 49900, 1, 2, 6),
    ('Laptop 16GB 512GB SSD', 58900, 67900, 0, 1, 4),
    ('Refurbished laptop 8GB', 24800, 29900, 2, 2, 6),
    ('Wireless mouse', 520, 850, 12, 6, 24),
    ('USB wired mouse', 280, 480, 18, 8, 32),
    ('Wireless keyboard', 950, 1450, 4, 4, 16),
    ('USB wired keyboard', 620, 950, 7, 4, 16),
    ('Laptop sleeve 14-inch', 680, 1050, 6, 3, 12),
    ('Laptop sleeve 15-inch', 780, 1200, 2, 3, 12),
    ('USB flash drive 32GB', 420, 700, 15, 6, 24),
    ('USB flash drive 64GB', 650, 980, 8, 5, 20),
    ('Portable SSD 512GB', 5200, 6500, 1, 2, 6),
    ('Memory card 64GB', 520, 850, 0, 5, 20),
    ('Bluetooth speaker compact', 1450, 2200, 8, 4, 16),
    ('Bluetooth speaker large', 3400, 4600, 3, 3, 12),
    ('Bluetooth headphones', 1850, 2750, 5, 4, 16),
    ('Wired over-ear headphones', 1100, 1650, 7, 4, 16),
    ('Wireless earbuds basic', 1250, 1950, 9, 5, 20),
    ('Wireless earbuds premium', 2850, 3900, 2, 3, 12),
    ('FM radio rechargeable', 950, 1450, 4, 3, 12),
    ('Portable voice recorder', 2100, 2900, 0, 2, 8),
    ('HDMI cable 2m', 320, 550, 11, 5, 20),
    ('HDMI cable 5m', 680, 1050, 3, 3, 12),
    ('Surge protector 4-way', 950, 1450, 6, 4, 16),
    ('Surge protector 6-way', 1450, 2050, 2, 3, 12),
    ('Extension cable 5m', 780, 1200, 8, 4, 16),
    ('Extension cable 10m', 1350, 1950, 1, 3, 12),
    ('Rechargeable LED bulb', 380, 650, 14, 6, 24),
    ('LED desk lamp USB', 980, 1450, 4, 3, 12),
    ('Wi-Fi router N300', 1850, 2650, 3, 3, 12),
    ('Wi-Fi router AC1200', 3450, 4600, 1, 2, 8),
    ('Ethernet cable 5m', 280, 480, 8, 4, 16),
    ('USB Wi-Fi adapter', 620, 950, 0, 3, 12),
    ('Indoor security camera', 2850, 3900, 2, 2, 8),
    ('Digital TV receiver', 1450, 2150, 5, 3, 12),
    ('TV remote universal', 420, 700, 10, 4, 16),
    ('HDMI streaming adapter', 1850, 2650, 3, 3, 12),
    ('LED television 32-inch', 16800, 19900, 1, 1, 4),
    ('LED television 43-inch', 28500, 32900, 0, 1, 3),
    ('Electric kettle 1.7L', 1450, 2150, 6, 3, 12),
    ('Rechargeable table fan', 2850, 3900, 2, 2, 8),
    ('Digital weighing scale', 980, 1500, 4, 3, 12),
    ('Game controller wired', 1250, 1850, 7, 3, 12),
    ('Game controller wireless', 2450, 3400, 2, 3, 12),
    ('Gaming headset', 1850, 2750, 3, 3, 12),
    ('Webcam 1080p', 1450, 2150, 4, 3, 12),
    ('USB-C multiport adapter', 1350, 2050, 1, 3, 12),
  ];

  String categoryFor(int index) {
    if (index < 10) return 'Phones & tablets';
    if (index < 28) return 'Mobile accessories';
    if (index < 42) return 'Computing';
    if (index < 50) return 'Audio';
    if (index < 66) return 'Power & connectivity';
    if (index < 72) return 'Home & TV';
    return 'Gaming & peripherals';
  }

  return [
    for (var i = 0; i < rows.length; i++)
      Product(
        id: 'electronics-${(i + 1).toString().padLeft(3, '0')}',
        name: rows[i].$1,
        buyingPrice: rows[i].$2,
        sellingPrice: rows[i].$3,
        quantity: rows[i].$4,
        lowStockThreshold: rows[i].$5,
        targetStockLevel: rows[i].$6,
        sku: 'ELEC-${(i + 1).toString().padLeft(3, '0')}',
        barcode: '2900${(i + 1).toString().padLeft(8, '0')}',
        category: categoryFor(i),
      ),
  ];
}
