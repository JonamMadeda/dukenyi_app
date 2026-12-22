import '../models/product.dart';
import '../models/sale.dart';
import '../models/saleitem.dart';
import '../models/restock.dart';
import '../models/expense.dart';
import '../models/stock_movement.dart';
import '../models/daily_tools.dart';
import '../models/userrole.dart';

typedef JsonMap = Map<String, Object?>;

class ShopSnapshot {
  final List<Product> products;
  final List<Sale> sales;
  final List<Restock> restocks;
  final List<Expense> expenses;
  final List<StockAdjustment> adjustments;
  final List<ClosingRecord> closings;
  final List<StockCountRecord> counts;

  const ShopSnapshot({
    required this.products,
    required this.sales,
    required this.restocks,
    this.expenses = const [],
    this.adjustments = const [],
    this.closings = const [],
    this.counts = const [],
  });

  JsonMap toJson() => {
        'version': 3,
        'products': [
          for (final p in products)
            {
              'id': p.id,
              'name': p.name,
              'buy': p.buyingPrice,
              'sell': p.sellingPrice,
              'quantity': p.quantity,
              'threshold': p.lowStockThreshold,
            }
        ],
        'sales': [
          for (final s in sales)
            {
              'id': s.id,
              'shopId': s.shopId,
              'date': s.createdAt.toIso8601String(),
              'payment': s.paymentMethod.name,
              'role': s.role.name,
              'voided': s.voided,
              'voidedAt': s.voidedAt?.toIso8601String(),
              'items': [
                for (final i in s.items)
                  {
                    'productId': i.productId,
                    'name': i.productName,
                    'quantity': i.quantity,
                    'buy': i.buyingPriceAtSale,
                    'sell': i.sellingPriceAtSale,
                  }
              ],
            }
        ],
        'restocks': [
          for (final r in restocks)
            {
              'id': r.id,
              'productId': r.productId,
              'name': r.productName,
              'quantity': r.quantity,
              'buy': r.buyingPrice,
              'date': r.createdAt.toIso8601String(),
            }
        ],
        'expenses': [
          for (final e in expenses)
            {
              'id': e.id,
              'category': e.category,
              'description': e.description,
              'amount': e.amount,
              'date': e.date.toIso8601String(),
              'voided': e.voided,
            }
        ],
        'adjustments': [
          for (final a in adjustments)
            {
              'id': a.id,
              'productId': a.productId,
              'name': a.productName,
              'delta': a.delta,
              'reason': a.reason,
              'date': a.date.toIso8601String(),
            }
        ],
        'closings': [
          for (final c in closings)
            {
              'id': c.id,
              'day': c.day.toIso8601String(),
              'date': c.recordedAt.toIso8601String(),
              'expectedCash': c.expectedCash,
              'expectedMpesa': c.expectedMpesa,
              'actualCash': c.actualCash,
              'actualMpesa': c.actualMpesa,
            }
        ],
        'counts': [
          for (final c in counts)
            {
              'id': c.id,
              'date': c.date.toIso8601String(),
              'lines': [
                for (final l in c.lines)
                  {
                    'productId': l.productId,
                    'name': l.productName,
                    'expected': l.expected,
                    'actual': l.actual,
                  }
              ],
            }
        ],
      };

  static List<JsonMap> _rows(JsonMap data, String key,
      {bool required = false}) {
    final value = data[key];
    if (value == null && !required) return [];
    if (value is! List) throw FormatException('Invalid $key.');
    return [for (final row in value) Map<String, Object?>.from(row as Map)];
  }

  static ShopSnapshot fromJson(JsonMap data,
      {List<Expense> legacyExpenses = const []}) {
    final version = data['version'];
    if (version != 1 && version != 2 && version != 3) {
      throw const FormatException('Unsupported backup version.');
    }
    final snapshot = ShopSnapshot(
      products: [
        for (final p in _rows(data, 'products', required: true))
          Product(
              id: p['id'] as String,
              name: p['name'] as String,
              buyingPrice: p['buy'] as int,
              sellingPrice: p['sell'] as int,
              quantity: p['quantity'] as int,
              lowStockThreshold: p['threshold'] as int)
      ],
      sales: [
        for (final s in _rows(data, 'sales', required: true))
          Sale(
              id: s['id'] as String,
              shopId: s['shopId'] as String,
              createdAt: DateTime.parse(s['date'] as String),
              paymentMethod:
                  PaymentMethod.values.byName(s['payment'] as String),
              role: UserRole.values.byName(s['role'] as String),
              voided: s['voided'] as bool,
              voidedAt: s['voidedAt'] == null
                  ? null
                  : DateTime.parse(s['voidedAt'] as String),
              items: [
                for (final i in _rows(s, 'items', required: true))
                  SaleItem(
                      productId: i['productId'] as String,
                      productName: i['name'] as String,
                      quantity: i['quantity'] as int,
                      buyingPriceAtSale: i['buy'] as int,
                      sellingPriceAtSale: i['sell'] as int)
              ])
      ],
      restocks: [
        for (final r in _rows(data, 'restocks', required: true))
          Restock(
              id: r['id'] as String,
              productId: r['productId'] as String,
              productName: r['name'] as String,
              quantity: r['quantity'] as int,
              buyingPrice: r['buy'] as int,
              createdAt: DateTime.parse(r['date'] as String))
      ],
      expenses: version == 1
          ? legacyExpenses
          : [
              for (final e in _rows(data, 'expenses', required: true))
                Expense(
                    id: e['id'] as String,
                    category: e['category'] as String,
                    description: e['description'] as String,
                    amount: e['amount'] as int,
                    date: DateTime.parse(e['date'] as String),
                    voided: e['voided'] as bool)
            ],
      adjustments: [
        for (final a in _rows(data, 'adjustments'))
          StockAdjustment(
              id: a['id'] as String,
              productId: a['productId'] as String,
              productName: a['name'] as String,
              delta: a['delta'] as int,
              reason: a['reason'] as String,
              date: DateTime.parse(a['date'] as String))
      ],
      closings: [
        for (final c in _rows(data, 'closings'))
          ClosingRecord(
              id: c['id'] as String,
              day: DateTime.parse(c['day'] as String),
              recordedAt: DateTime.parse(c['date'] as String),
              expectedCash: c['expectedCash'] as int,
              expectedMpesa: c['expectedMpesa'] as int,
              actualCash: c['actualCash'] as int,
              actualMpesa: c['actualMpesa'] as int)
      ],
      counts: [
        for (final c in _rows(data, 'counts'))
          StockCountRecord(
              id: c['id'] as String,
              date: DateTime.parse(c['date'] as String),
              lines: [
                for (final l in _rows(c, 'lines', required: true))
                  CountLine(
                      productId: l['productId'] as String,
                      productName: l['name'] as String,
                      expected: l['expected'] as int,
                      actual: l['actual'] as int)
              ])
      ],
    );
    snapshot.validate();
    return snapshot;
  }

  /// Record counts per collection, used in backup/cloud metadata so a
  /// restore can be described (and sanity-checked) without opening it.
  Map<String, int> get recordCounts => {
        'products': products.length,
        'sales': sales.length,
        'restocks': restocks.length,
        'expenses': expenses.length,
        'adjustments': adjustments.length,
        'closings': closings.length,
        'counts': counts.length,
      };

  void validate() {
    final ids = products.map((p) => p.id).toSet();
    if (ids.length != products.length ||
        products.any((p) =>
            p.id.isEmpty ||
            p.name.trim().isEmpty ||
            p.quantity < 0 ||
            p.buyingPrice < 0 ||
            p.sellingPrice < 0 ||
            p.lowStockThreshold < 0) ||
        sales.any((s) =>
            s.items.isEmpty ||
            s.items.any((i) =>
                !ids.contains(i.productId) ||
                i.quantity <= 0 ||
                i.buyingPriceAtSale < 0 ||
                i.sellingPriceAtSale < 0)) ||
        restocks.any((r) =>
            !ids.contains(r.productId) ||
            r.quantity <= 0 ||
            r.buyingPrice < 0) ||
        expenses.any((e) => e.amount <= 0) ||
        adjustments.any((a) => !ids.contains(a.productId)) ||
        counts.any((c) => c.lines.any((l) =>
            !ids.contains(l.productId) || l.actual < 0 || l.expected < 0)) ||
        closings.any((c) =>
            c.actualCash < 0 ||
            c.actualMpesa < 0 ||
            c.expectedCash < 0 ||
            c.expectedMpesa < 0)) {
      throw const FormatException('Invalid shop records.');
    }
    for (final group in [
      sales.map((s) => s.id),
      restocks.map((r) => r.id),
      expenses.map((e) => e.id),
      adjustments.map((a) => a.id),
      closings.map((c) => c.id),
      counts.map((c) => c.id),
    ]) {
      final values = group.toList();
      if (values.toSet().length != values.length ||
          values.any((id) => id.isEmpty)) {
        throw const FormatException('Duplicate or missing record IDs.');
      }
    }
  }
}
