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
import '../data/ids.dart';
import '../data/shop_snapshot.dart';
import '../sync/shop_event.dart';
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
  String newId() => newUuid();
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

  // --- Event journal ---
  // Every local mutation appends a ShopEvent (see shop_event.dart) so the
  // sync service can replicate record-by-record instead of swapping whole
  // snapshots. Remote events are applied idempotently; eventSink lets the
  // persistent store write the journal through to the on-device event
  // database (synced flag distinguishes local pending from remote-applied).
  final List<ShopEvent> _journal = [];
  final Set<String> _pendingEventIds = {};
  final Set<String> _appliedEventIds = {};
  final List<ShopEvent> _deferredEvents = [];
  final Map<String, int> _eventCreatedOpeningQty = {};
  final Map<String, DateTime> _productEditAt = {};
  bool _applyingRemote = false;

  /// Optional sink called for every journaled event: (event, isPending).
  void Function(ShopEvent event, bool pending)? eventSink;

  List<ShopEvent> get journal => List.unmodifiable(_journal);

  @override
  List<ShopEvent> pendingEvents() => [
        for (final e in _journal)
          if (_pendingEventIds.contains(e.eventId)) e,
      ];

  @override
  void markEventsSynced(Iterable<String> eventIds) {
    _pendingEventIds.removeAll(eventIds);
  }

  /// Replaces the journal contents (used when reopening the persistent
  /// store, whose on-device journal was loaded from its event database).
  void loadJournal(List<ShopEvent> events, Set<String> pendingIds) {
    _journal
      ..clear()
      ..addAll(events);
    _appliedEventIds
      ..clear()
      ..addAll(events.map((e) => e.eventId));
    _pendingEventIds
      ..clear()
      ..addAll(pendingIds);
    _deferredEvents.clear();
    _eventCreatedOpeningQty.clear();
    _productEditAt.clear();
    for (final e in events) {
      if (e.type == ShopEventType.productUpserted) {
        final last = _productEditAt[e.entityId];
        if (last == null || e.createdAt.isAfter(last)) {
          _productEditAt[e.entityId] = e.createdAt;
        }
      }
    }
  }

  void _clearJournal() {
    _journal.clear();
    _pendingEventIds.clear();
    _appliedEventIds.clear();
    _deferredEvents.clear();
    _eventCreatedOpeningQty.clear();
    _productEditAt.clear();
  }

  /// Drops synced (already replicated) journal entries older than
  /// [cutoff] from memory. Pending entries are never dropped. Applied
  /// event IDs are retained for the session; entity-level dedupe
  /// protects against replays after a restart.
  void pruneSyncedJournalBefore(DateTime cutoff) {
    _journal.removeWhere((e) =>
        !_pendingEventIds.contains(e.eventId) &&
        e.createdAt.isBefore(cutoff));
  }

  /// Re-applies journal events on top of the loaded snapshot state.
  /// Entity-level dedupe in [_applyEvent] makes events already reflected
  /// in the snapshot no-ops, while events journaled after the last
  /// snapshot write (the normal case now that snapshot writes are
  /// coalesced) restore exactly the missing mutations. Used by the
  /// persistent store on open.
  void replayJournalEvents() {
    if (_journal.isEmpty) return;
    final appliedBefore = Set<String>.of(_appliedEventIds);
    _appliedEventIds.clear();
    for (final event in List.of(_journal)) {
      try {
        if (_canApply(event)) {
          _applyEvent(event);
        } else if (!_deferredEvents.contains(event)) {
          _deferredEvents.add(event);
        }
      } catch (_) {
        // Skip malformed entries; snapshot state stays authoritative.
      }
    }
    _retryDeferred();
    _appliedEventIds
      ..clear()
      ..addAll(appliedBefore)
      ..addAll(_journal.map((e) => e.eventId));
  }

  ShopEvent? _emit(
      ShopEventType type, String entityId, Map<String, Object?> payload) {
    if (_applyingRemote) return null;
    final event = ShopEvent(
      eventId: newUuid(),
      type: type,
      entityId: entityId,
      payload: payload,
      createdAt: DateTime.now(),
    );
    _journal.add(event);
    _pendingEventIds.add(event.eventId);
    _appliedEventIds.add(event.eventId);
    eventSink?.call(event, true);
    return event;
  }

  void _recordRemote(ShopEvent event) {
    _journal.add(event);
    _appliedEventIds.add(event.eventId);
    eventSink?.call(event, false);
  }

  bool _canApply(ShopEvent event) {
    bool hasProduct(String id) => _products.any((p) => p.id == id);
    return switch (event.type) {
      ShopEventType.saleCreated =>
        saleFromRow(event.payload).items.every((i) => hasProduct(i.productId)),
      ShopEventType.saleVoided => _sales.any((s) => s.id == event.entityId),
      ShopEventType.restockCreated =>
        hasProduct(event.payload['productId'] as String),
      ShopEventType.stockAdjusted =>
        hasProduct(event.payload['productId'] as String),
      ShopEventType.countRecorded =>
        countFromRow(Map<String, Object?>.from(event.payload['count'] as Map))
            .lines
            .every((l) => hasProduct(l.productId)),
      _ => true,
    };
  }

  @override
  void applyRemoteEvent(ShopEvent event) {
    if (_appliedEventIds.contains(event.eventId)) return;
    try {
      if (!_canApply(event)) {
        if (!_deferredEvents.contains(event)) _deferredEvents.add(event);
        return;
      }
      _applyEvent(event);
    } catch (_) {
      // A malformed event must not wedge sync: record it as consumed.
      _recordRemote(event);
      return;
    }
    _recordRemote(event);
    _retryDeferred();
    notifyListeners();
  }

  void _retryDeferred() {
    var progressed = true;
    while (progressed) {
      progressed = false;
      for (final event in List.of(_deferredEvents)) {
        if (_appliedEventIds.contains(event.eventId)) {
          _deferredEvents.remove(event);
          continue;
        }
        try {
          if (_canApply(event)) {
            _deferredEvents.remove(event);
            _applyEvent(event);
            _recordRemote(event);
            progressed = true;
          }
        } catch (_) {
          _deferredEvents.remove(event);
          _recordRemote(event);
        }
      }
    }
  }

  void _restoreSaleStock(Sale sale) {
    for (final item in sale.items) {
      final i = _products.indexWhere((p) => p.id == item.productId);
      if (i >= 0) {
        _products[i] = _products[i]
            .copyWith(quantity: _products[i].quantity + item.quantity);
      }
    }
  }

  void _applyEvent(ShopEvent event) {
    _applyingRemote = true;
    try {
      switch (event.type) {
        case ShopEventType.saleCreated:
          final sale = saleFromRow(event.payload);
          final idx = _sales.indexWhere((s) => s.id == sale.id);
          if (idx >= 0) {
            if (sale.voided && !_sales[idx].voided) {
              _restoreSaleStock(_sales[idx]);
              _sales[idx] = sale;
            }
          } else {
            _sales.add(sale);
            for (final item in sale.items) {
              final i = _products.indexWhere((p) => p.id == item.productId);
              if (i >= 0) {
                final q = _products[i].quantity - item.quantity;
                _products[i] = _products[i].copyWith(quantity: q < 0 ? 0 : q);
              }
            }
          }
        case ShopEventType.saleVoided:
          final idx = _sales.indexWhere((s) => s.id == event.entityId);
          if (idx >= 0 && !_sales[idx].voided) {
            _restoreSaleStock(_sales[idx]);
            try {
              _sales[idx] = saleFromRow(event.payload);
            } catch (_) {
              _sales[idx] = _sales[idx].asVoided();
            }
          }
        case ShopEventType.restockCreated:
          final restock = restockFromRow(event.payload);
          if (!_restocks.any((r) => r.id == restock.id)) {
            _restocks.add(restock);
            final i = _products.indexWhere((p) => p.id == restock.productId);
            if (i >= 0) {
              _products[i] = _products[i].copyWith(
                quantity: _products[i].quantity + restock.quantity,
                buyingPrice: restock.buyingPrice,
              );
            }
          }
        case ShopEventType.expenseCreated:
          final expense = expenseFromRow(event.payload);
          if (!_expenses.any((e) => e.id == expense.id)) {
            _expenses.add(expense);
          }
        case ShopEventType.expenseVoided:
          final idx = _expenses.indexWhere((e) => e.id == event.entityId);
          if (idx >= 0 && !_expenses[idx].voided) {
            _expenses[idx] = _expenses[idx].asVoided();
          }
        case ShopEventType.productUpserted:
          final product = productFromRow(event.payload);
          final idx = _products.indexWhere((p) => p.id == product.id);
          if (idx < 0) {
            // Create with the sender's opening quantity; the opening
            // adjustment event that follows is recorded without applying
            // its delta again (see stockAdjusted). This also keeps a
            // deferred sale from racing ahead of the opening stock when
            // events arrive out of order.
            _products.add(product);
            _eventCreatedOpeningQty[product.id] = product.quantity;
            _productEditAt[product.id] = event.createdAt;
          } else {
            // Ignore stale edits: an offline device's older edit arriving
            // after a newer one must not regress name/prices.
            final lastEdit = _productEditAt[product.id];
            if (lastEdit == null || !event.createdAt.isBefore(lastEdit)) {
              _products[idx] =
                  product.copyWith(quantity: _products[idx].quantity);
              _productEditAt[product.id] = event.createdAt;
            }
          }
        case ShopEventType.stockAdjusted:
          final adjustment = adjustmentFromRow(event.payload);
          if (!_adjustments.any((a) => a.id == adjustment.id)) {
            _adjustments.add(adjustment);
            final i = _products.indexWhere((p) => p.id == adjustment.productId);
            final openingQty =
                _eventCreatedOpeningQty.remove(adjustment.productId);
            final isOpeningAdjustment =
                openingQty != null && adjustment.delta == openingQty;
            if (i >= 0 && !isOpeningAdjustment) {
              final q = _products[i].quantity + adjustment.delta;
              _products[i] = _products[i].copyWith(quantity: q < 0 ? 0 : q);
            }
          }
        case ShopEventType.closingRecorded:
          final closing = closingFromRow(event.payload);
          final idx =
              _closings.indexWhere((c) => c.day.isAtSameMomentAs(closing.day));
          if (idx < 0) {
            _closings.add(closing);
          } else if (closing.recordedAt.isAfter(_closings[idx].recordedAt)) {
            _closings[idx] = closing;
          }
        case ShopEventType.countRecorded:
          final count = countFromRow(
              Map<String, Object?>.from(event.payload['count'] as Map));
          if (!_counts.any((c) => c.id == count.id)) {
            _counts.add(count);
            for (final raw in (event.payload['adjustments'] as List)) {
              final adjustment =
                  adjustmentFromRow(Map<String, Object?>.from(raw as Map));
              if (!_adjustments.any((a) => a.id == adjustment.id)) {
                _adjustments.add(adjustment);
              }
            }
            for (final line in count.lines) {
              final i = _products.indexWhere((p) => p.id == line.productId);
              if (i >= 0) {
                _products[i] = _products[i].copyWith(quantity: line.actual);
              }
            }
          }
      }
    } finally {
      _applyingRemote = false;
    }
  }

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
    // A restored snapshot re-baselines the shop: the journal that led to
    // the previous state no longer applies to these records.
    _clearJournal();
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
    _emit(ShopEventType.closingRecorded, record.id, closingRow(record));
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
    final adjustments = <StockAdjustment>[];
    for (final line in lines) {
      final index = _products.indexWhere((p) => p.id == line.productId);
      final adjustment =
          _adjustment(_products[index], line.difference, 'Physical count');
      if (adjustment != null) adjustments.add(adjustment);
      _products[index] = _products[index].copyWith(quantity: line.actual);
    }
    final count =
        StockCountRecord(id: newId(), date: DateTime.now(), lines: lines);
    _counts.add(count);
    _emit(ShopEventType.countRecorded, count.id, {
      'count': countRow(count),
      'adjustments': [for (final a in adjustments) adjustmentRow(a)],
    });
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

  StockAdjustment? _adjustment(Product p, int delta, String reason) {
    if (delta == 0) return null;
    final adjustment = StockAdjustment(
      id: newId(),
      productId: p.id,
      productName: p.name,
      delta: delta,
      reason: reason,
      date: DateTime.now(),
    );
    _adjustments.add(adjustment);
    return adjustment;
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
    final expense = Expense(
      id: newId(),
      category: category.trim(),
      description: description.trim(),
      amount: amount,
      date: date,
    );
    _expenses.add(expense);
    _emit(ShopEventType.expenseCreated, expense.id, expenseRow(expense));
    notifyListeners();
  }

  @override
  void voidExpense(String id) {
    final index = _expenses.indexWhere((e) => e.id == id);
    if (index < 0 || _expenses[index].voided) return;
    _expenses[index] = _expenses[index].asVoided();
    _emit(ShopEventType.expenseVoided, id, expenseRow(_expenses[index]));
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
    StockAdjustment? adjustment;
    if (index < 0) {
      _products.add(product);
      adjustment = _adjustment(product, product.quantity, 'Opening stock');
    } else {
      adjustment = _adjustment(product,
          product.quantity - _products[index].quantity, 'Product edit');
      _products[index] = product;
    }
    final productEvent = _emit(
        ShopEventType.productUpserted, product.id, productRow(product));
    if (productEvent != null) {
      _productEditAt[product.id] = productEvent.createdAt;
    }
    if (adjustment != null) {
      _emit(ShopEventType.stockAdjusted, adjustment.id,
          adjustmentRow(adjustment));
    }
    notifyListeners();
  }

  @override
  void adjustStock(String id, int quantity, {String reason = 'Stock count'}) {
    if (quantity < 0) throw ArgumentError('Stock cannot be negative.');
    final index = _products.indexWhere((p) => p.id == id);
    if (index < 0) throw ArgumentError('Product not found.');
    final adjustment = _adjustment(
        _products[index],
        quantity - _products[index].quantity,
        reason.trim().isEmpty ? 'Stock count' : reason.trim());
    _products[index] = _products[index].copyWith(quantity: quantity);
    if (adjustment != null) {
      _emit(ShopEventType.stockAdjusted, adjustment.id,
          adjustmentRow(adjustment));
    }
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
    final sale = Sale(
      id: newId(),
      shopId: shopId,
      createdAt: DateTime.now(),
      paymentMethod: payment,
      role: role,
      items: items,
    );
    _sales.add(sale);
    _emit(ShopEventType.saleCreated, sale.id, saleRow(sale));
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
    final voided = sale.asVoided();
    _sales[index] = voided;
    _emit(ShopEventType.saleVoided, id, saleRow(voided));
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
    final restock = Restock(
      id: newId(),
      productId: id,
      productName: p.name,
      quantity: quantity,
      buyingPrice: buyingPrice,
      createdAt: DateTime.now(),
    );
    _restocks.add(restock);
    _emit(ShopEventType.restockCreated, restock.id, restockRow(restock));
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
    for (final e in _expenses.where((e) => !e.voided && inRange(e.date))) {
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
