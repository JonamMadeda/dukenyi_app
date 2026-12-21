import 'package:flutter/foundation.dart';

import '../models/product.dart';
import '../models/sale.dart';
import '../models/saleitem.dart';
import '../models/restock.dart';
import '../models/userrole.dart';
import '../models/dailysummary.dart';
import '../models/expense.dart';
import '../models/stock_movement.dart';
import '../models/daily_tools.dart';
import '../data/shop_snapshot.dart';
import 'shop_store.dart';

class LocalShopStore extends ChangeNotifier implements ShopStore {
  static const shopId = 'dukenyi-001';
  final List<Product> _products = [];
  final List<Sale> _sales = [];
  final List<Restock> _restocks = [];
  final List<Expense> _expenses = [];
  final List<StockAdjustment> _adjustments = [];
  final List<ClosingRecord> _closings = [];
  final List<StockCountRecord> _counts = [];
  int _sequence = 0;
  @override
  Future<void> flush() async {}

  LocalShopStore.fromData({
    required List<Product> products,
    required List<Sale> sales,
    required List<Restock> restocks,
    List<Expense> expenses = const [],
    List<StockAdjustment> adjustments = const [],
    List<ClosingRecord> closings = const [],
    List<StockCountRecord> counts = const [],
  }) {
    _products.addAll(products);
    _sales.addAll(sales);
    _restocks.addAll(restocks);
    _expenses.addAll(expenses);
    _adjustments.addAll(adjustments);
    _closings.addAll(closings);
    _counts.addAll(counts);
  }
  @override
  String newId() => '${DateTime.now().microsecondsSinceEpoch}-${_sequence++}';
  @override
  List<Product> get products => List.unmodifiable(_products);
  @override
  List<Sale> get sales => List.unmodifiable(
        _sales..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
      );
  @override
  List<Restock> get restocks => List.unmodifiable(
        _restocks..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
      );
  @override
  List<Expense> get expenses => List.unmodifiable(
        _expenses..sort((a, b) => b.date.compareTo(a.date)),
      );
  List<StockAdjustment> get stockAdjustments => List.unmodifiable(_adjustments);

  @override
  List<ClosingRecord> get closings =>
      List.unmodifiable([..._closings]..sort((a, b) => b.day.compareTo(a.day)));
  @override
  List<StockCountRecord> get stockCounts =>
      List.unmodifiable([..._counts]..sort((a, b) => b.date.compareTo(a.date)));

  @override
  ShopSnapshot exportSnapshot() => ShopSnapshot(
        products: List.of(_products),
        sales: List.of(_sales),
        restocks: List.of(_restocks),
        expenses: List.of(_expenses),
        adjustments: List.of(_adjustments),
        closings: List.of(_closings),
        counts: List.of(_counts),
      );

  @override
  void restoreSnapshot(ShopSnapshot snapshot) {
    snapshot.validate();
    // Copy first so restoring a snapshot cannot alias the store's lists.
    final copy = ShopSnapshot.fromJson(snapshot.toJson());
    _products
      ..clear()
      ..addAll(copy.products);
    _sales
      ..clear()
      ..addAll(copy.sales);
    _restocks
      ..clear()
      ..addAll(copy.restocks);
    _expenses
      ..clear()
      ..addAll(copy.expenses);
    _adjustments
      ..clear()
      ..addAll(copy.adjustments);
    _closings
      ..clear()
      ..addAll(copy.closings);
    _counts
      ..clear()
      ..addAll(copy.counts);
    notifyListeners();
  }

  @override
  void recordClosing(DateTime day, int cash, int mpesa) {
    final date = DateTime(day.year, day.month, day.day);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (date.isAfter(today) || cash < 0 || mpesa < 0) {
      throw ArgumentError('Enter a valid day and non-negative totals.');
    }
    final next = DateTime(date.year, date.month, date.day + 1);
    var expectedCash = 0, expectedMpesa = 0;
    for (final sale in _sales.where((s) =>
        !s.voided &&
        !s.createdAt.isBefore(date) &&
        s.createdAt.isBefore(next))) {
      if (sale.paymentMethod == PaymentMethod.cash) {
        expectedCash += sale.total;
      } else {
        expectedMpesa += sale.total;
      }
    }
    final index = _closings.indexWhere((c) => c.day.isAtSameMomentAs(date));
    final record = ClosingRecord(
      id: index < 0 ? newId() : _closings[index].id,
      day: date,
      recordedAt: now,
      expectedCash: expectedCash,
      expectedMpesa: expectedMpesa,
      actualCash: cash,
      actualMpesa: mpesa,
    );
    if (index < 0) {
      _closings.add(record);
    } else {
      _closings[index] = record;
    }
    notifyListeners();
  }

  @override
  void recordStockCount(Map<String, int> actual, Map<String, int> expected) {
    if (actual.isEmpty ||
        actual.keys.toSet().length != expected.length ||
        actual.keys.any((id) => !expected.containsKey(id))) {
      throw ArgumentError('Select products to count.');
    }
    final lines = <CountLine>[];
    for (final entry in actual.entries) {
      final index = _products.indexWhere((p) => p.id == entry.key);
      if (index < 0 ||
          entry.value < 0 ||
          _products[index].quantity != expected[entry.key]) {
        throw ArgumentError(
            'Stock changed. Reopen the count and check quantities.');
      }
      final p = _products[index];
      lines.add(CountLine(
          productId: p.id,
          productName: p.name,
          expected: p.quantity,
          actual: entry.value));
    }
    for (final line in lines) {
      final index = _products.indexWhere((p) => p.id == line.productId);
      _adjustment(_products[index], line.difference, 'Physical count');
      _products[index] = _products[index].copyWith(quantity: line.actual);
    }
    _counts
        .add(StockCountRecord(id: newId(), date: DateTime.now(), lines: lines));
    notifyListeners();
  }

  @override
  List<StockMovement> get stockMovements {
    final movements = <StockMovement>[
      for (final r in _restocks)
        StockMovement(
          productId: r.productId,
          productName: r.productName,
          delta: r.quantity,
          type: StockMovementType.restock,
          detail: 'Restock',
          date: r.createdAt,
        ),
      for (final s in _sales)
        for (final i in s.items) ...[
          StockMovement(
            productId: i.productId,
            productName: i.productName,
            delta: -i.quantity,
            type: StockMovementType.sale,
            detail: 'Sale',
            date: s.createdAt,
          ),
          if (s.voided)
            StockMovement(
              productId: i.productId,
              productName: i.productName,
              delta: i.quantity,
              type: StockMovementType.saleVoid,
              detail: 'Sale void',
              date: s.voidedAt ?? s.createdAt,
            ),
        ],
      for (final a in _adjustments)
        StockMovement(
          productId: a.productId,
          productName: a.productName,
          delta: a.delta,
          type: StockMovementType.adjustment,
          detail: a.reason,
          date: a.date,
        ),
    ];
    movements.sort((a, b) => b.date.compareTo(a.date));
    return movements;
  }

  void _adjustment(Product p, int delta, String reason) {
    if (delta == 0) return;
    _adjustments.add(StockAdjustment(
      id: newId(),
      productId: p.id,
      productName: p.name,
      delta: delta,
      reason: reason,
      date: DateTime.now(),
    ));
  }

  @override
  void recordExpense(
      String category, String description, int amount, DateTime date) {
    if (category.trim().isEmpty ||
        description.trim().isEmpty ||
        amount <= 0 ||
        date.isAfter(DateTime.now())) {
      throw ArgumentError(
          'Enter a category, description, positive amount and valid date.');
    }
    _expenses.add(Expense(
      id: newId(),
      category: category.trim(),
      description: description.trim(),
      amount: amount,
      date: date,
    ));
    notifyListeners();
  }

  @override
  void voidExpense(String id) {
    final index = _expenses.indexWhere((e) => e.id == id);
    if (index < 0 || _expenses[index].voided) return;
    _expenses[index] = _expenses[index].asVoided();
    notifyListeners();
  }

  Product _product(String id) => _products.firstWhere((p) => p.id == id);
  @override
  void saveProduct(Product product) {
    if (product.name.trim().isEmpty ||
        product.buyingPrice < 0 ||
        product.sellingPrice < 0 ||
        product.quantity < 0 ||
        product.lowStockThreshold < 0) {
      throw ArgumentError('Enter valid product details.');
    }
    final index = _products.indexWhere((p) => p.id == product.id);
    if (index < 0) {
      _products.add(product);
      _adjustment(product, product.quantity, 'Opening stock');
    } else {
      _adjustment(product, product.quantity - _products[index].quantity,
          'Product edit');
      _products[index] = product;
    }
    notifyListeners();
  }

  @override
  void adjustStock(String id, int quantity, {String reason = 'Stock count'}) {
    if (quantity < 0) throw ArgumentError('Stock cannot be negative.');
    final index = _products.indexWhere((p) => p.id == id);
    if (index < 0) throw ArgumentError('Product not found.');
    _adjustment(_products[index], quantity - _products[index].quantity,
        reason.trim().isEmpty ? 'Stock count' : reason.trim());
    _products[index] = _products[index].copyWith(quantity: quantity);
    notifyListeners();
  }

  @override
  void recordSale(
    Map<String, int> quantities,
    PaymentMethod payment,
    UserRole role,
  ) {
    if (quantities.isEmpty) throw ArgumentError('Add a product first.');
    final items = <SaleItem>[];
    for (final entry in quantities.entries) {
      final p = _product(entry.key);
      if (entry.value <= 0 || entry.value > p.quantity) {
        throw ArgumentError('Not enough stock for ${p.name}.');
      }
      items.add(
        SaleItem(
          productId: p.id,
          productName: p.name,
          quantity: entry.value,
          buyingPriceAtSale: p.buyingPrice,
          sellingPriceAtSale: p.sellingPrice,
        ),
      );
    }
    for (final item in items) {
      final index = _products.indexWhere((p) => p.id == item.productId);
      _products[index] = _products[index].copyWith(
        quantity: _products[index].quantity - item.quantity,
      );
    }
    _sales.add(
      Sale(
        id: newId(),
        shopId: shopId,
        createdAt: DateTime.now(),
        paymentMethod: payment,
        role: role,
        items: items,
      ),
    );
    notifyListeners();
  }

  @override
  void voidSale(String id) {
    final index = _sales.indexWhere((s) => s.id == id);
    if (index < 0 || _sales[index].voided) return;
    final sale = _sales[index];
    for (final item in sale.items) {
      final i = _products.indexWhere((p) => p.id == item.productId);
      _products[i] = _products[i].copyWith(
        quantity: _products[i].quantity + item.quantity,
      );
    }
    _sales[index] = sale.asVoided();
    notifyListeners();
  }

  @override
  void recordRestock(String id, int quantity, int buyingPrice) {
    if (quantity <= 0 || buyingPrice < 0) {
      throw ArgumentError('Enter valid restock details.');
    }
    final p = _product(id);
    final index = _products.indexWhere((p) => p.id == id);
    _products[index] = p.copyWith(
      quantity: p.quantity + quantity,
      buyingPrice: buyingPrice,
    );
    _restocks.add(
      Restock(
        id: newId(),
        productId: id,
        productName: p.name,
        quantity: quantity,
        buyingPrice: buyingPrice,
        createdAt: DateTime.now(),
      ),
    );
    notifyListeners();
  }

  @override
  DailySummary summarize(SummaryPeriod period) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final (start, end, previousStart) = switch (period) {
      SummaryPeriod.today => (
          today,
          today.add(const Duration(days: 1)),
          today.subtract(const Duration(days: 1)),
        ),
      SummaryPeriod.week => (
          DateTime(now.year, now.month, now.day - (now.weekday - 1)),
          DateTime(now.year, now.month, now.day - (now.weekday - 1))
              .add(const Duration(days: 7)),
          DateTime(now.year, now.month, now.day - (now.weekday - 1))
              .subtract(const Duration(days: 7)),
        ),
      SummaryPeriod.month => (
          DateTime(now.year, now.month),
          DateTime(now.year, now.month + 1),
          DateTime(now.year, now.month - 1),
        ),
    };
    final current = _summarizeRange(start, end);
    final previous = _summarizeRange(previousStart, start);
    return DailySummary(
      cashSales: current.cashSales,
      mpesaSales: current.mpesaSales,
      profit: current.profit,
      restockSpend: current.restockSpend,
      expenses: current.expenses,
      previousTotalSales: previous.totalSales,
      previousNetProfit: previous.netProfit,
    );
  }

  DailySummary _summarizeRange(DateTime start, DateTime end) {
    bool inRange(DateTime t) => !t.isBefore(start) && t.isBefore(end);
    var cash = 0, mpesa = 0, profit = 0, spend = 0, expenseTotal = 0;
    for (final s in _sales.where((s) => !s.voided && inRange(s.createdAt))) {
      if (s.paymentMethod == PaymentMethod.cash) {
        cash += s.total;
      } else {
        mpesa += s.total;
      }
      profit += s.profit;
    }
    for (final r in _restocks.where((r) => inRange(r.createdAt))) {
      spend += r.cost;
    }
    for (final e
        in _expenses.where((e) => !e.voided && inRange(e.date))) {
      expenseTotal += e.amount;
    }
    return DailySummary(
      cashSales: cash,
      mpesaSales: mpesa,
      profit: profit,
      restockSpend: spend,
      expenses: expenseTotal,
    );
  }
}
