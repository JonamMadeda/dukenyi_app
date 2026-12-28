import 'package:flutter/foundation.dart';

import '../models/product.dart';
import '../models/sale.dart';
import '../models/saleitem.dart';
import '../models/sale_return.dart';
import '../models/restock.dart';
import '../models/purchase_order.dart';
import '../models/userrole.dart';
import '../models/dailysummary.dart';
import '../models/expense.dart';
import '../models/stock_movement.dart';
import '../models/daily_tools.dart';
import '../models/team_records.dart';
import '../data/ids.dart';
import '../data/shop_snapshot.dart';
import '../sync/shop_event.dart';
import 'shop_store.dart';

class LocalShopStore extends ChangeNotifier implements ShopStore {
  static const shopId = 'dukenyi-001';
  final List<Product> _products = [];
  final List<Sale> _sales = [];
  final List<SaleReturn> _saleReturns = [];
  final List<Restock> _restocks = [];
  final List<PurchaseOrder> _purchaseOrders = [];
  final List<Expense> _expenses = [];
  final List<StockAdjustment> _adjustments = [];
  final List<ClosingRecord> _closings = [];
  final List<StockCountRecord> _counts = [];
  final List<HandoverRecord> _handovers = [];
  final List<ReturnRequest> _returnRequests = [];
  final List<ShopMessage> _messages = [];
  @override
  Future<void> flush() async {}

  LocalShopStore.fromData({
    required List<Product> products,
    required List<Sale> sales,
    required List<Restock> restocks,
    List<SaleReturn> saleReturns = const [],
    List<PurchaseOrder> purchaseOrders = const [],
    List<Expense> expenses = const [],
    List<StockAdjustment> adjustments = const [],
    List<ClosingRecord> closings = const [],
    List<StockCountRecord> counts = const [],
    List<HandoverRecord> handovers = const [],
    List<ReturnRequest> returnRequests = const [],
    List<ShopMessage> messages = const [],
    List<String> deletedProductIds = const [],
    bool migrateStockLedger = false,
  }) {
    final tombstones = deletedProductIds.toSet();
    for (final id in tombstones) {
      _deletedProductAt[id] = DateTime.now();
    }
    _products.addAll(products.where((p) => !tombstones.contains(p.id)));
    // Adjustments for tombstoned products are dropped below via the
    // filtered addAll; other collections are added unchanged.
    _sales.addAll(sales);
    _saleReturns.addAll(saleReturns);
    _restocks.addAll(restocks);
    _purchaseOrders.addAll(purchaseOrders);
    _expenses.addAll(expenses);
    _adjustments
        .addAll(adjustments.where((a) => !tombstones.contains(a.productId)));
    _closings.addAll(closings);
    _counts.addAll(counts);
    _handovers.addAll(handovers);
    _returnRequests.addAll(returnRequests);
    _messages.addAll(messages);
    if (migrateStockLedger) _ensureOpeningBalances();
  }

  void _ensureOpeningBalances() {
    for (final product in _products) {
      if (_adjustments.any((a) =>
          a.productId == product.id &&
          (a.isOpeningBalance || a.reason == 'Opening stock'))) {
        continue;
      }
      var movementDelta = 0;
      for (final adjustment
          in _adjustments.where((a) => a.productId == product.id)) {
        movementDelta += adjustment.delta;
      }
      for (final restock in _restocks.where((r) => r.productId == product.id)) {
        movementDelta += restock.quantity;
      }
      for (final sale in _sales.where((s) => !s.voided)) {
        for (final item in sale.items.where((i) => i.productId == product.id)) {
          movementDelta -= item.quantity;
        }
      }
      for (final saleReturn in _saleReturns) {
        for (final item in saleReturn.items
            .where((i) => i.productId == product.id && i.restocked)) {
          movementDelta += item.quantity;
        }
      }
      final dates = <DateTime>[
        ..._adjustments
            .where((a) => a.productId == product.id)
            .map((a) => a.date),
        ..._restocks
            .where((r) => r.productId == product.id)
            .map((r) => r.createdAt),
        for (final sale in _sales
            .where((s) => s.items.any((i) => i.productId == product.id)))
          sale.createdAt,
      ]..sort();
      final openingDate = dates.isEmpty
          ? DateTime.now()
          : dates.first.subtract(const Duration(microseconds: 1));
      final baseId = 'opening-balance-${product.id}';
      var openingId = baseId;
      var suffix = 1;
      while (_adjustments.any((a) => a.id == openingId)) {
        openingId = '$baseId-$suffix';
        suffix++;
      }
      _adjustments.add(StockAdjustment(
        id: openingId,
        productId: product.id,
        productName: product.name,
        delta: product.quantity - movementDelta,
        reason: 'Opening stock',
        date: openingDate,
        isOpeningBalance: true,
        actorRole: 'unknown',
      ));
    }
  }

  @override
  String newId() => newUuid();

  // --- Cached derived views ---
  // Screens read these getters on every build (and per list tile), so
  // re-sorting/copying multi-thousand-record lists, and re-scanning every
  // sale/restock/adjustment per product in [stockLedgerBalance], on each
  // access dropped frames while scrolling/typing/switching tabs. The
  // views are now computed once and reused until the next mutation:
  // every mutator ends in [notifyListeners], which invalidates here
  // before listeners rebuild. Bulk-load paths that mutate without
  // notifying (journal load/replay) invalidate explicitly.
  List<Product>? _productsCache;
  List<Sale>? _salesCache;
  List<SaleReturn>? _saleReturnsCache;
  List<Restock>? _restocksCache;
  List<PurchaseOrder>? _purchaseOrdersCache;
  List<Expense>? _expensesCache;
  List<StockAdjustment>? _adjustmentsCache;
  List<ClosingRecord>? _closingsCache;
  List<StockCountRecord>? _countsCache;
  List<HandoverRecord>? _handoversCache;
  List<ReturnRequest>? _returnRequestsCache;
  List<ShopMessage>? _messagesCache;
  Map<String, int>? _ledgerBalanceCache;

  void _invalidateDerivedCaches() {
    _productsCache = null;
    _salesCache = null;
    _saleReturnsCache = null;
    _restocksCache = null;
    _purchaseOrdersCache = null;
    _expensesCache = null;
    _adjustmentsCache = null;
    _closingsCache = null;
    _countsCache = null;
    _handoversCache = null;
    _returnRequestsCache = null;
    _messagesCache = null;
    _ledgerBalanceCache = null;
  }

  @override
  void notifyListeners() {
    _invalidateDerivedCaches();
    super.notifyListeners();
  }

  @override
  List<Product> get products => _productsCache ??= List.unmodifiable(_products);
  @override
  List<Sale> get sales => _salesCache ??= List.unmodifiable(
        List<Sale>.of(_sales)
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
      );
  @override
  List<SaleReturn> get saleReturns => _saleReturnsCache ??= List.unmodifiable(
        List<SaleReturn>.of(_saleReturns)
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
      );
  @override
  List<Restock> get restocks => _restocksCache ??= List.unmodifiable(
        List<Restock>.of(_restocks)
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
      );
  @override
  List<PurchaseOrder> get purchaseOrders =>
      _purchaseOrdersCache ??= List.unmodifiable(
        List<PurchaseOrder>.of(_purchaseOrders)
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
      );
  @override
  List<Expense> get expenses => _expensesCache ??= List.unmodifiable(
        List<Expense>.of(_expenses)..sort((a, b) => b.date.compareTo(a.date)),
      );
  List<StockAdjustment> get stockAdjustments =>
      _adjustmentsCache ??= List.unmodifiable(_adjustments);

  @override
  List<ClosingRecord> get closings => _closingsCache ??= List.unmodifiable(
        List<ClosingRecord>.of(_closings)
          ..sort((a, b) => b.day.compareTo(a.day)),
      );
  @override
  List<StockCountRecord> get stockCounts => _countsCache ??= List.unmodifiable(
        List<StockCountRecord>.of(_counts)
          ..sort((a, b) => b.date.compareTo(a.date)),
      );
  @override
  List<HandoverRecord> get handovers => _handoversCache ??= List.unmodifiable(
        List<HandoverRecord>.of(_handovers)
          ..sort((a, b) => b.recordedAt.compareTo(a.recordedAt)),
      );
  @override
  List<ReturnRequest> get returnRequests =>
      _returnRequestsCache ??= List.unmodifiable(
        List<ReturnRequest>.of(_returnRequests)
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
      );
  @override
  List<ShopMessage> get messages => _messagesCache ??= List.unmodifiable(
        List<ShopMessage>.of(_messages)
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
      );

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
  // Tombstones from productDeleted so a stale productUpserted replayed
  // afterwards cannot resurrect a deleted product.
  final Map<String, DateTime> _deletedProductAt = {};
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
  int get pendingEventCount => _pendingEventIds.length;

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
    // Keep snapshot-seeded tombstones as the base: journal events below
    // refine them with their real timestamps, but a journal that no
    // longer contains the delete event must not lose the tombstone.
    for (final e in events) {
      if (e.type == ShopEventType.productDeleted) {
        _deletedProductAt[e.entityId] = e.effectiveOrderTime;
      } else if (e.type == ShopEventType.productUpserted) {
        final deletedAt = _deletedProductAt[e.entityId];
        if (deletedAt == null || e.effectiveOrderTime.isAfter(deletedAt)) {
          _deletedProductAt.remove(e.entityId);
        }
        final last = _productEditAt[e.entityId];
        if (last == null || e.effectiveOrderTime.isAfter(last)) {
          _productEditAt[e.entityId] = e.effectiveOrderTime;
        }
      }
    }
    _invalidateDerivedCaches();
  }

  void _clearJournal() {
    _journal.clear();
    _pendingEventIds.clear();
    _appliedEventIds.clear();
    _deferredEvents.clear();
    _eventCreatedOpeningQty.clear();
    _productEditAt.clear();
    _deletedProductAt.clear();
  }

  /// Drops synced (already replicated) journal entries older than
  /// [cutoff] from memory. Pending entries are never dropped. Applied
  /// event IDs are retained for the session; entity-level dedupe
  /// protects against replays after a restart.
  void pruneSyncedJournalBefore(DateTime cutoff) {
    _journal.removeWhere((e) =>
        !_pendingEventIds.contains(e.eventId) && e.createdAt.isBefore(cutoff));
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
    // Replay mutates the record lists without notifying (it runs while
    // the persistent store is still opening).
    _invalidateDerivedCaches();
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
    bool canApplySaleReturn() {
      final saleReturn = saleReturnFromRow(event.payload);
      return saleReturn.id == event.entityId &&
          _sales.any((sale) => sale.id == saleReturn.saleId) &&
          saleReturn.items.every((item) => hasProduct(item.productId));
    }

    return switch (event.type) {
      ShopEventType.saleCreated =>
        saleFromRow(event.payload).items.every((i) => hasProduct(i.productId)),
      ShopEventType.saleVoided => _sales.any((s) => s.id == event.entityId),
      ShopEventType.saleReturned => canApplySaleReturn(),
      ShopEventType.restockCreated =>
        hasProduct(event.payload['productId'] as String),
      ShopEventType.purchaseOrderCreated =>
        hasProduct(event.payload['productId'] as String),
      ShopEventType.purchaseOrderReceived => hasProduct(
            restockFromRow(
              Map<String, Object?>.from(event.payload['restock'] as Map),
            ).productId,
          ) &&
          _purchaseOrders.any((o) => o.id == event.payload['orderId']),
      ShopEventType.purchaseOrderCancelled =>
        hasProduct(event.payload['productId'] as String) &&
            _purchaseOrders.any((o) => o.id == event.entityId),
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
              _sales[idx] = _sales[idx].asVoided(
                reason: 'Synced correction',
                actorRole: _sales[idx].role,
              );
            }
          }
        case ShopEventType.saleReturned:
          final saleReturn = saleReturnFromRow(event.payload);
          if (!_saleReturns.any((r) => r.id == saleReturn.id)) {
            final sale = _sales.firstWhere((s) => s.id == saleReturn.saleId);
            if (!_isValidSaleReturn(sale, saleReturn)) {
              throw const FormatException('Invalid sale return event.');
            }
            _saleReturns.add(saleReturn);
            for (final item
                in saleReturn.items.where((item) => item.restocked)) {
              final index = _products.indexWhere((p) => p.id == item.productId);
              if (index >= 0) {
                _products[index] = _products[index].copyWith(
                    quantity: _products[index].quantity + item.quantity);
              }
            }
          }
        case ShopEventType.restockCreated:
          final restock = restockFromRow(event.payload);
          if (!_restocks.any((r) => r.id == restock.id)) {
            _restocks.add(restock);
            final i = _products.indexWhere((p) => p.id == restock.productId);
            if (i >= 0) {
              _products[i] = _withReceivedStock(
                  _products[i], restock.quantity, restock.buyingPrice);
            }
          }
        case ShopEventType.purchaseOrderCreated:
          final order = purchaseOrderFromRow(event.payload);
          if (!_purchaseOrders.any((o) => o.id == order.id)) {
            _purchaseOrders.add(order);
          }
        case ShopEventType.purchaseOrderReceived:
          final restock = restockFromRow(
            Map<String, Object?>.from(event.payload['restock'] as Map),
          );
          final order = purchaseOrderFromRow(
            Map<String, Object?>.from(event.payload['order'] as Map),
          );
          final restockWasNew = !_restocks.any((r) => r.id == restock.id);
          if (restockWasNew) {
            _restocks.add(restock);
            final i = _products.indexWhere((p) => p.id == restock.productId);
            if (i >= 0) {
              _products[i] = _withReceivedStock(
                  _products[i], restock.quantity, restock.buyingPrice);
            }
          }
          final orderIndex =
              _purchaseOrders.indexWhere((o) => o.id == order.id);
          if (orderIndex >= 0) {
            final current = _purchaseOrders[orderIndex];
            _purchaseOrders[orderIndex] = current.copyWith(
              receivedQuantity: restockWasNew
                  ? current.receivedQuantity + restock.quantity
                  : current.receivedQuantity >= order.receivedQuantity
                      ? current.receivedQuantity
                      : order.receivedQuantity,
            );
          }
        case ShopEventType.purchaseOrderCancelled:
          final order = purchaseOrderFromRow(event.payload);
          final index = _purchaseOrders.indexWhere((o) => o.id == order.id);
          if (index >= 0) _purchaseOrders[index] = order;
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
        case ShopEventType.productDeleted:
          _removeProductLocally(event.entityId);
          _deletedProductAt[event.entityId] = event.effectiveOrderTime;
        case ShopEventType.productUpserted:
          final product = productFromRow(event.payload);
          final deletedAt = _deletedProductAt[product.id];
          if (deletedAt != null &&
              !event.effectiveOrderTime.isAfter(deletedAt)) {
            // Stale edit from before the deletion: do not resurrect.
            break;
          }
          _deletedProductAt.remove(product.id);
          final idx = _products.indexWhere((p) => p.id == product.id);
          if (idx < 0) {
            // Create with the sender's opening quantity; the opening
            // adjustment event that follows is recorded without applying
            // its delta again (see stockAdjusted). This also keeps a
            // deferred sale from racing ahead of the opening stock when
            // events arrive out of order.
            _products.add(product);
            _eventCreatedOpeningQty[product.id] = product.quantity;
            _productEditAt[product.id] = event.effectiveOrderTime;
          } else {
            // Ignore stale edits: an offline device's older edit arriving
            // after a newer one must not regress name/prices.
            final lastEdit = _productEditAt[product.id];
            if (lastEdit == null ||
                !event.effectiveOrderTime.isBefore(lastEdit)) {
              _products[idx] =
                  product.copyWith(quantity: _products[idx].quantity);
              _productEditAt[product.id] = event.effectiveOrderTime;
            }
          }
        case ShopEventType.stockAdjusted:
          final adjustment = adjustmentFromRow(event.payload);
          if (!_adjustments.any((a) => a.id == adjustment.id)) {
            _adjustments.add(adjustment);
            final i = _products.indexWhere((p) => p.id == adjustment.productId);
            final openingQty =
                _eventCreatedOpeningQty.remove(adjustment.productId);
            final isOpeningAdjustment = adjustment.isOpeningBalance ||
                (openingQty != null && adjustment.delta == openingQty);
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
                final i =
                    _products.indexWhere((p) => p.id == adjustment.productId);
                if (i >= 0) {
                  final quantity = _products[i].quantity + adjustment.delta;
                  _products[i] = _products[i]
                      .copyWith(quantity: quantity < 0 ? 0 : quantity);
                }
              }
            }
          }
        case ShopEventType.handoverRecorded:
          final handover = handoverFromRow(event.payload);
          final hIndex = _handovers.indexWhere((h) => h.id == handover.id);
          if (hIndex >= 0) {
            _handovers[hIndex] = handover;
          } else {
            _handovers.add(handover);
          }
        case ShopEventType.returnRequestCreated:
          final request = returnRequestFromRow(event.payload);
          final rIndex = _returnRequests.indexWhere((r) => r.id == request.id);
          if (rIndex < 0) {
            _returnRequests.add(request);
          } else if (_returnRequests[rIndex].isPending) {
            _returnRequests[rIndex] = request;
          }
        case ShopEventType.returnRequestDecided:
          final decided = returnRequestFromRow(event.payload);
          final dIndex = _returnRequests.indexWhere((r) => r.id == decided.id);
          if (dIndex >= 0) {
            _returnRequests[dIndex] = decided;
          } else {
            _returnRequests.add(decided);
          }
        case ShopEventType.messageCreated:
          final message = messageFromRow(event.payload);
          if (!_messages.any((m) => m.id == message.id)) {
            _messages.add(message);
          }
      }
    } finally {
      _applyingRemote = false;
    }
  }

  bool _isValidSaleReturn(Sale sale, SaleReturn saleReturn) {
    if (sale.voided ||
        saleReturn.id.isEmpty ||
        saleReturn.saleId != sale.id ||
        saleReturn.reason.trim().isEmpty ||
        saleReturn.items.isEmpty) {
      return false;
    }
    final returnedQuantities = <String, int>{};
    final returnedAmounts = <String, int>{};
    for (final previous in _saleReturns.where((r) => r.saleId == sale.id)) {
      for (final item in previous.items) {
        returnedQuantities.update(
          item.productId,
          (quantity) => quantity + item.quantity,
          ifAbsent: () => item.quantity,
        );
        returnedAmounts.update(
          item.productId,
          (amount) => amount + item.refundAmount,
          ifAbsent: () => item.refundAmount,
        );
      }
    }
    final seen = <String>{};
    for (final returned in saleReturn.items) {
      if (!seen.add(returned.productId)) return false;
      final matches =
          sale.items.where((item) => item.productId == returned.productId);
      if (matches.length != 1) return false;
      final sold = matches.single;
      final quantity =
          (returnedQuantities[returned.productId] ?? 0) + returned.quantity;
      final amount =
          (returnedAmounts[returned.productId] ?? 0) + returned.refundAmount;
      if (returned.quantity <= 0 ||
          quantity > sold.quantity ||
          returned.refundAmount < 0 ||
          amount > sold.total ||
          returned.costAmount != returned.quantity * sold.buyingPriceAtSale) {
        return false;
      }
    }
    return true;
  }

  @override
  ShopSnapshot exportSnapshot() => ShopSnapshot(
        products: List.of(_products),
        // Sorted copies of the raw lists (not the cached getters): flush
        // can snapshot mid-notify, before cache invalidation, and must
        // still see the latest mutation. The sort order matches the
        // getters', which previously sorted these lists in place, so
        // snapshot hashes (list-order sensitive) stay stable.
        sales: List.of(_sales)
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
        saleReturns: List.of(_saleReturns)
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
        restocks: List.of(_restocks)
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
        purchaseOrders: List.of(_purchaseOrders)
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
        expenses: List.of(_expenses)..sort((a, b) => b.date.compareTo(a.date)),
        adjustments: List.of(_adjustments),
        closings: List.of(_closings),
        counts: List.of(_counts),
        handovers: List.of(_handovers)
          ..sort((a, b) => b.recordedAt.compareTo(a.recordedAt)),
        returnRequests: List.of(_returnRequests)
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
        messages: List.of(_messages)
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
        deletedProductIds: _deletedProductAt.keys.toList()..sort(),
      );

  @override
  void restoreSnapshot(ShopSnapshot snapshot) {
    snapshot.validate();
    // Copy first so restoring a snapshot cannot alias the store's lists.
    final copy = ShopSnapshot.fromJson(snapshot.toJson());
    final tombstones = copy.deletedProductIds.toSet();
    _products
      ..clear()
      ..addAll(copy.products.where((p) => !tombstones.contains(p.id)));
    _sales
      ..clear()
      ..addAll(copy.sales);
    _saleReturns
      ..clear()
      ..addAll(copy.saleReturns);
    _restocks
      ..clear()
      ..addAll(copy.restocks);
    _purchaseOrders
      ..clear()
      ..addAll(copy.purchaseOrders);
    _expenses
      ..clear()
      ..addAll(copy.expenses);
    _adjustments
      ..clear()
      ..addAll(
          copy.adjustments.where((a) => !tombstones.contains(a.productId)));
    _closings
      ..clear()
      ..addAll(copy.closings);
    _counts
      ..clear()
      ..addAll(copy.counts);
    _handovers
      ..clear()
      ..addAll(copy.handovers);
    _returnRequests
      ..clear()
      ..addAll(copy.returnRequests);
    _messages
      ..clear()
      ..addAll(copy.messages);
    // A restored snapshot re-baselines the shop: the journal that led to
    // the previous state no longer applies to these records.
    _clearJournal();
    // Snapshot tombstones block stale pre-restore upserts for deleted
    // products from resurrecting them (see productDeleted handling).
    final restoredAt = DateTime.now();
    for (final id in tombstones) {
      _deletedProductAt[id] = restoredAt;
    }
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
    for (final saleReturn in _saleReturns.where(
        (r) => !r.createdAt.isBefore(date) && r.createdAt.isBefore(next))) {
      if (saleReturn.refundMethod == PaymentMethod.cash) {
        expectedCash -= saleReturn.refundTotal;
      } else {
        expectedMpesa -= saleReturn.refundTotal;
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
  HandoverRecord recordHandover({
    String? operatorId,
    String? operatorName,
    required int openingFloat,
    required int declaredCash,
    String note = '',
  }) {
    if (openingFloat < 0 || declaredCash < 0) {
      throw ArgumentError('Enter valid cash amounts.');
    }
    final cleanNote = note.trim();
    if (cleanNote.length > 200) {
      throw ArgumentError('Note must be 200 characters or fewer.');
    }
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    bool isOwn(Sale sale) => operatorId != null
        ? sale.operatorId == operatorId
        : sale.role == UserRole.attendant && sale.operatorId == null;
    bool sameOperator(HandoverRecord h) => operatorId != null
        ? h.operatorId == operatorId
        : h.operatorId == null && h.operatorName == operatorName;
    if (_handovers.any((h) =>
        sameOperator(h) &&
        h.day.year == day.year &&
        h.day.month == day.month &&
        h.day.day == day.day)) {
      throw ArgumentError(
          'Handover already recorded today. Ask the owner if it needs correcting.');
    }
    final ownSaleIds = {
      for (final s in _sales)
        if (isOwn(s)) s.id,
    };
    var expectedCash = 0;
    var expectedMpesa = 0;
    for (final s in _sales.where(
        (s) => isOwn(s) && !s.voided && !s.createdAt.toLocal().isBefore(day))) {
      if (s.paymentMethod == PaymentMethod.cash) {
        expectedCash += s.total;
      } else {
        expectedMpesa += s.total;
      }
    }
    for (final r in _saleReturns.where((r) =>
        ownSaleIds.contains(r.saleId) &&
        !r.createdAt.toLocal().isBefore(day))) {
      if (r.refundMethod == PaymentMethod.cash) {
        expectedCash -= r.refundTotal;
      } else {
        expectedMpesa -= r.refundTotal;
      }
    }
    final record = HandoverRecord(
      id: newId(),
      operatorId: operatorId,
      operatorName:
          operatorName?.trim().isEmpty == true ? null : operatorName?.trim(),
      day: day,
      recordedAt: now,
      expectedCash: expectedCash,
      expectedMpesa: expectedMpesa,
      openingFloat: openingFloat,
      declaredCash: declaredCash,
      note: cleanNote,
    );
    _handovers.add(record);
    _emit(ShopEventType.handoverRecorded, record.id, handoverRow(record));
    notifyListeners();
    return record;
  }

  @override
  ShopMessage createMessage(String text, {String? authorName}) {
    final clean = text.trim();
    if (clean.isEmpty || clean.length > 500) {
      throw ArgumentError('Enter a message up to 500 characters.');
    }
    final message = ShopMessage(
      id: newId(),
      text: clean,
      authorName:
          authorName?.trim().isEmpty == true ? null : authorName?.trim(),
      createdAt: DateTime.now(),
    );
    _messages.add(message);
    _emit(ShopEventType.messageCreated, message.id, messageRow(message));
    notifyListeners();
    return message;
  }

  @override
  void recordStockCount(
    Map<String, int> actual,
    Map<String, int> expected, {
    String actorRole = 'owner',
  }) {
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
      final adjustment = _adjustment(
        _products[index],
        line.difference,
        'Physical count',
        actorRole: actorRole,
      );
      if (adjustment != null) adjustments.add(adjustment);
      _products[index] = _products[index].copyWith(quantity: line.actual);
    }
    final count = StockCountRecord(
      id: newId(),
      date: DateTime.now(),
      lines: lines,
      actorRole: actorRole,
    );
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
          actorRole: r.actorRole,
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
            actorRole: s.role.name,
          ),
          if (s.voided)
            StockMovement(
              productId: i.productId,
              productName: i.productName,
              delta: i.quantity,
              type: StockMovementType.saleVoid,
              detail: 'Sale void',
              date: s.voidedAt ?? s.createdAt,
              actorRole: s.role.name,
            ),
        ],
      for (final saleReturn in _saleReturns)
        for (final item in saleReturn.items.where((item) => item.restocked))
          StockMovement(
            productId: item.productId,
            productName: item.productName,
            delta: item.quantity,
            type: StockMovementType.saleReturn,
            detail: 'Customer return',
            date: saleReturn.createdAt,
            actorRole: saleReturn.actorRole.name,
          ),
      for (final a in _adjustments)
        StockMovement(
          productId: a.productId,
          productName: a.productName,
          delta: a.delta,
          type: StockMovementType.adjustment,
          detail: a.reason,
          date: a.date,
          actorRole: a.actorRole,
        ),
    ];
    movements.sort((a, b) => a.date.compareTo(b.date));
    final completeLedgers = {
      for (final a in _adjustments)
        if (a.isOpeningBalance || a.reason == 'Opening stock') a.productId,
    };
    final balances = <String, int>{};
    for (var i = 0; i < movements.length; i++) {
      final movement = movements[i];
      if (!completeLedgers.contains(movement.productId)) continue;
      final balance = (balances[movement.productId] ?? 0) + movement.delta;
      balances[movement.productId] = balance;
      movements[i] = movement.copyWith(balanceAfter: balance);
    }
    return movements..sort((a, b) => b.date.compareTo(a.date));
  }

  @override
  int? stockLedgerBalance(String id) => _ledgerBalances()[id];

  /// All ledger balances in one pass over adjustments/restocks/sales/
  /// returns. Only products with an opening balance have a ledger (the
  /// previous per-product semantics); others are absent, i.e. null.
  Map<String, int> _ledgerBalances() {
    final cached = _ledgerBalanceCache;
    if (cached != null) return cached;
    final opening = <String>{};
    final balances = <String, int>{};
    void add(String productId, int delta) =>
        balances[productId] = (balances[productId] ?? 0) + delta;
    for (final adjustment in _adjustments) {
      add(adjustment.productId, adjustment.delta);
      if (adjustment.isOpeningBalance || adjustment.reason == 'Opening stock') {
        opening.add(adjustment.productId);
      }
    }
    for (final restock in _restocks) {
      add(restock.productId, restock.quantity);
    }
    for (final sale in _sales) {
      if (sale.voided) continue;
      for (final item in sale.items) {
        add(item.productId, -item.quantity);
      }
    }
    for (final saleReturn in _saleReturns) {
      for (final item in saleReturn.items) {
        if (item.restocked) add(item.productId, item.quantity);
      }
    }
    balances.removeWhere((id, _) => !opening.contains(id));
    return _ledgerBalanceCache = balances;
  }

  StockAdjustment? _adjustment(
    Product p,
    int delta,
    String reason, {
    bool recordZero = false,
    bool isOpeningBalance = false,
    String actorRole = 'owner',
  }) {
    if (delta == 0 && !recordZero) return null;
    final adjustment = StockAdjustment(
      id: newId(),
      productId: p.id,
      productName: p.name,
      delta: delta,
      reason: reason,
      date: DateTime.now(),
      isOpeningBalance: isOpeningBalance,
      actorRole: actorRole,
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
    final normalizedSku = product.sku?.trim();
    final normalizedBarcode = product.barcode?.trim();
    final normalizedCategory = product.category?.trim();
    if (product.name.trim().isEmpty ||
        product.buyingPrice < 0 ||
        product.sellingPrice < 0 ||
        product.quantity < 0 ||
        product.lowStockThreshold < 0 ||
        (product.targetStockLevel != null &&
            product.targetStockLevel! <= product.lowStockThreshold) ||
        (normalizedSku?.length ?? 0) > 64 ||
        (normalizedBarcode?.length ?? 0) > 64 ||
        (normalizedCategory?.length ?? 0) > 64) {
      throw ArgumentError('Enter valid product details.');
    }
    final index = _products.indexWhere((p) => p.id == product.id);
    final skuKey = normalizedSku?.toLowerCase();
    final barcodeKey = normalizedBarcode?.toLowerCase();
    if (_products.any((existing) =>
        existing.id != product.id &&
        ((skuKey != null &&
                skuKey.isNotEmpty &&
                existing.sku?.trim().toLowerCase() == skuKey) ||
            (barcodeKey != null &&
                barcodeKey.isNotEmpty &&
                existing.barcode?.trim().toLowerCase() == barcodeKey)))) {
      throw ArgumentError(
          'SKU or barcode is already assigned to another product.');
    }
    product = product.copyWith(
      name: product.name.trim(),
      sku: normalizedSku?.isEmpty == true ? null : normalizedSku,
      barcode: normalizedBarcode?.isEmpty == true ? null : normalizedBarcode,
      category: normalizedCategory?.isEmpty == true ? null : normalizedCategory,
      clearSku: normalizedSku?.isEmpty == true,
      clearBarcode: normalizedBarcode?.isEmpty == true,
      clearCategory: normalizedCategory?.isEmpty == true,
      catalogUpdatedAt: DateTime.now(),
    );
    StockAdjustment? adjustment;
    if (index < 0) {
      _products.add(product);
      adjustment = _adjustment(
        product,
        product.quantity,
        'Opening stock',
        recordZero: true,
        isOpeningBalance: true,
      );
    } else {
      _products[index] = product.copyWith(quantity: _products[index].quantity);
    }
    final productEvent =
        _emit(ShopEventType.productUpserted, product.id, productRow(product));
    if (productEvent != null) {
      _productEditAt[product.id] = productEvent.createdAt;
      _deletedProductAt.remove(product.id);
    }
    if (adjustment != null) {
      _emit(ShopEventType.stockAdjusted, adjustment.id,
          adjustmentRow(adjustment));
    }
    notifyListeners();
  }

  bool _eventReferencesProduct(ShopEvent event, String productId) {
    if (event.entityId == productId ||
        event.payload['productId'] == productId) {
      return true;
    }
    try {
      return switch (event.type) {
        ShopEventType.saleCreated =>
          saleFromRow(event.payload).items.any((i) => i.productId == productId),
        ShopEventType.saleReturned => saleReturnFromRow(event.payload)
            .items
            .any((i) => i.productId == productId),
        ShopEventType.purchaseOrderReceived => restockFromRow(
                    Map<String, Object?>.from(event.payload['restock'] as Map))
                .productId ==
            productId,
        ShopEventType.countRecorded =>
          countFromRow(Map<String, Object?>.from(event.payload['count'] as Map))
              .lines
              .any((l) => l.productId == productId),
        _ => false,
      };
    } catch (_) {
      return false;
    }
  }

  /// Removes a product and its own stock-ledger adjustments (the opening
  /// balance of a never-traded product), and drops any deferred remote
  /// events that referenced it so they cannot be applied later.
  void _removeProductLocally(String id) {
    _products.removeWhere((p) => p.id == id);
    _adjustments.removeWhere((a) => a.productId == id);
    _productEditAt.remove(id);
    _eventCreatedOpeningQty.remove(id);
    _deferredEvents.removeWhere((e) => _eventReferencesProduct(e, id));
  }

  @override
  void deleteProduct(String id, {UserRole actorRole = UserRole.owner}) {
    if (actorRole != UserRole.owner) {
      throw ArgumentError('Only the shop owner can delete products.');
    }
    final index = _products.indexWhere((p) => p.id == id);
    if (index < 0) {
      throw ArgumentError(
          'Product not found. It may already have been deleted.');
    }
    final product = _products[index];
    final saleCount =
        _sales.where((s) => s.items.any((i) => i.productId == id)).length;
    if (saleCount > 0) {
      throw ArgumentError(
          'Cannot delete "${product.name}": it appears in $saleCount '
          'recorded sale(s), and sales history must stay intact. '
          'Deletion is available for products with no sales or restock '
          'history.');
    }
    final restockCount = _restocks.where((r) => r.productId == id).length;
    if (restockCount > 0) {
      throw ArgumentError(
          'Cannot delete "${product.name}": it has $restockCount '
          'recorded restock(s). Deletion is available for products with '
          'no sales or restock history.');
    }
    final orderCount = _purchaseOrders.where((o) => o.productId == id).length;
    if (orderCount > 0) {
      throw ArgumentError(
          'Cannot delete "${product.name}": $orderCount purchase '
          'order(s) reference it. Remove or receive those orders first.');
    }
    final countCount =
        _counts.where((c) => c.lines.any((l) => l.productId == id)).length;
    if (countCount > 0) {
      throw ArgumentError('Cannot delete "${product.name}": it is recorded in '
          '$countCount stock count(s).');
    }
    _removeProductLocally(id);
    final event = _emit(ShopEventType.productDeleted, id, {
      'id': id,
      'name': product.name,
    });
    _deletedProductAt[id] = event?.createdAt ?? DateTime.now();
    notifyListeners();
  }

  @override
  void adjustStock(
    String id,
    int quantity, {
    String reason = 'Stock count',
    int? expectedQuantity,
    String actorRole = 'owner',
  }) {
    if (quantity < 0) throw ArgumentError('Stock cannot be negative.');
    final index = _products.indexWhere((p) => p.id == id);
    if (index < 0) throw ArgumentError('Product not found.');
    if (expectedQuantity != null &&
        _products[index].quantity != expectedQuantity) {
      throw ArgumentError('Stock changed. Reopen the adjustment and retry.');
    }
    final adjustment = _adjustment(
        _products[index],
        quantity - _products[index].quantity,
        reason.trim().isEmpty ? 'Stock count' : reason.trim(),
        actorRole: actorRole);
    _products[index] = _products[index].copyWith(quantity: quantity);
    if (adjustment != null) {
      _emit(ShopEventType.stockAdjusted, adjustment.id,
          adjustmentRow(adjustment));
    }
    notifyListeners();
  }

  @override
  Sale recordSale(
    Map<String, int> quantities,
    PaymentMethod payment,
    UserRole role, {
    Map<String, int>? expectedSellingPrices,
    int discountAmount = 0,
    String? discountReason,
    String? paymentReference,
    int? cashReceived,
    bool paymentConfirmed = false,
    String? operatorId,
    String? operatorName,
  }) {
    if (quantities.isEmpty) throw ArgumentError('Add a product first.');
    final items = <SaleItem>[];
    for (final entry in quantities.entries) {
      final p = _product(entry.key);
      if (entry.value <= 0 || entry.value > p.quantity) {
        throw ArgumentError('Not enough stock for ${p.name}.');
      }
      if (expectedSellingPrices != null &&
          expectedSellingPrices[p.id] != p.sellingPrice) {
        throw ArgumentError('Prices changed. Review the total and retry.');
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
    final grossTotal = items.fold<int>(0, (sum, item) => sum + item.grossTotal);
    if (discountAmount < 0 || discountAmount > grossTotal) {
      throw ArgumentError('Discount cannot exceed the sale subtotal.');
    }
    if (discountAmount > 0 && role != UserRole.owner) {
      throw ArgumentError('Only the owner can apply a discount.');
    }
    if (discountAmount * 100 > grossTotal * SaleDiscountPolicy.maxPercent) {
      throw ArgumentError(
          'Discount cannot exceed ${SaleDiscountPolicy.maxPercent}% of the subtotal.');
    }
    final cleanDiscountReason = discountReason?.trim();
    if (SaleDiscountPolicy.requiresReason(discountAmount, grossTotal) &&
        (cleanDiscountReason == null || cleanDiscountReason.isEmpty)) {
      throw ArgumentError(
          'Add a reason for discounts above ${SaleDiscountPolicy.reasonRequiredAbovePercent}%.');
    }
    if (cleanDiscountReason != null && cleanDiscountReason.length > 120) {
      throw ArgumentError('Discount reason must be 120 characters or fewer.');
    }
    final cleanReference = paymentReference?.trim();
    if (cleanReference != null &&
        cleanReference.isNotEmpty &&
        (payment != PaymentMethod.mpesa || cleanReference.length > 64)) {
      throw ArgumentError('Enter a valid M-Pesa reference.');
    }
    if (payment == PaymentMethod.mpesa && !paymentConfirmed) {
      throw ArgumentError('Confirm that the M-Pesa payment has been received.');
    }
    if (payment == PaymentMethod.mpesa &&
        (cleanReference == null || cleanReference.isEmpty)) {
      throw ArgumentError('Enter the M-Pesa transaction reference.');
    }
    if (cashReceived != null &&
        (payment != PaymentMethod.cash ||
            cashReceived < grossTotal - discountAmount)) {
      throw ArgumentError('Cash received must cover the sale total.');
    }
    final allocations = _allocateDiscount(items, discountAmount);
    final discountedItems = [
      for (var index = 0; index < items.length; index++)
        SaleItem(
          productId: items[index].productId,
          productName: items[index].productName,
          quantity: items[index].quantity,
          buyingPriceAtSale: items[index].buyingPriceAtSale,
          sellingPriceAtSale: items[index].sellingPriceAtSale,
          discountAmount: allocations[index],
        ),
    ];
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
      operatorId: operatorId,
      operatorName:
          operatorName?.trim().isEmpty == true ? null : operatorName?.trim(),
      paymentReference: cleanReference == null || cleanReference.isEmpty
          ? null
          : cleanReference,
      cashReceived: payment == PaymentMethod.cash ? cashReceived : null,
      paymentConfirmed: payment == PaymentMethod.cash || paymentConfirmed,
      discountReason: cleanDiscountReason == null || cleanDiscountReason.isEmpty
          ? null
          : cleanDiscountReason,
      items: discountedItems,
    );
    _sales.add(sale);
    _emit(ShopEventType.saleCreated, sale.id, saleRow(sale));
    notifyListeners();
    return sale;
  }

  @override
  void voidSale(
    String id, {
    String reason = 'Correction',
    String? actorId,
    String? actorName,
    UserRole actorRole = UserRole.owner,
  }) {
    // Voids/returns are owner actions (also enforced server-side for
    // pushed events); attendants ask the owner instead.
    if (actorRole != UserRole.owner) {
      throw ArgumentError('Only the shop owner can void a sale.');
    }
    final index = _sales.indexWhere((s) => s.id == id);
    if (index < 0 || _sales[index].voided) return;
    final sale = _sales[index];
    if (_saleReturns.any((saleReturn) => saleReturn.saleId == id)) {
      throw ArgumentError('A returned sale cannot be voided.');
    }
    final cleanReason = reason.trim();
    if (cleanReason.isEmpty || cleanReason.length > 200) {
      throw ArgumentError('Enter a reason up to 200 characters.');
    }
    for (final item in sale.items) {
      final i = _products.indexWhere((p) => p.id == item.productId);
      _products[i] = _products[i].copyWith(
        quantity: _products[i].quantity + item.quantity,
      );
    }
    final voided = sale.asVoided(
      reason: cleanReason,
      actorId: actorId,
      actorName: actorName,
      actorRole: actorRole,
    );
    _sales[index] = voided;
    _emit(ShopEventType.saleVoided, id, saleRow(voided));
    notifyListeners();
  }

  List<int> _allocateDiscount(List<SaleItem> items, int discountAmount) {
    if (discountAmount == 0) return List.filled(items.length, 0);
    final subtotal = items.fold<int>(0, (sum, item) => sum + item.grossTotal);
    final shares = [
      for (final item in items) discountAmount * item.grossTotal ~/ subtotal,
    ];
    var remaining =
        discountAmount - shares.fold<int>(0, (sum, amount) => sum + amount);
    final remainderOrder = [
      for (var index = 0; index < items.length; index++) index,
    ]..sort((a, b) {
        final remainderA = discountAmount * items[a].grossTotal % subtotal;
        final remainderB = discountAmount * items[b].grossTotal % subtotal;
        return remainderB.compareTo(remainderA);
      });
    for (final index in remainderOrder) {
      if (remaining == 0) break;
      shares[index]++;
      remaining--;
    }
    return shares;
  }

  @override
  SaleReturn recordSaleReturn(
    String saleId,
    Map<String, int> quantities, {
    required Map<String, bool> restockByProduct,
    required String reason,
    required PaymentMethod refundMethod,
    String? actorId,
    String? actorName,
    required UserRole actorRole,
  }) {
    if (actorRole != UserRole.owner) {
      throw ArgumentError('Only the shop owner can record a sale return.');
    }
    final saleIndex = _sales.indexWhere((sale) => sale.id == saleId);
    if (saleIndex < 0) throw ArgumentError('Sale not found.');
    final sale = _sales[saleIndex];
    if (sale.voided) throw ArgumentError('A voided sale cannot be returned.');
    if (quantities.isEmpty) throw ArgumentError('Select items to return.');
    final cleanReason = reason.trim();
    if (cleanReason.isEmpty || cleanReason.length > 200) {
      throw ArgumentError('Enter a reason up to 200 characters.');
    }
    final previouslyReturned = <String, int>{};
    for (final oldReturn
        in _saleReturns.where((oldReturn) => oldReturn.saleId == saleId)) {
      for (final item in oldReturn.items) {
        previouslyReturned.update(
          item.productId,
          (quantity) => quantity + item.quantity,
          ifAbsent: () => item.quantity,
        );
      }
    }
    final lines = <SaleReturnItem>[];
    for (final entry in quantities.entries) {
      final item = sale.items.firstWhere(
        (line) => line.productId == entry.key,
        orElse: () => throw ArgumentError('This item was not in the sale.'),
      );
      final quantity = entry.value;
      final alreadyReturned = previouslyReturned[item.productId] ?? 0;
      if (quantity <= 0 || alreadyReturned + quantity > item.quantity) {
        throw ArgumentError('Return quantity exceeds the amount sold.');
      }
      final shouldRestock = restockByProduct[item.productId] == true;
      if (shouldRestock && !_products.any((p) => p.id == item.productId)) {
        throw ArgumentError('Cannot restock a product that no longer exists.');
      }
      int discountFor(int units) =>
          (item.discountAmount * units + item.quantity ~/ 2) ~/ item.quantity;
      final discountShare = discountFor(alreadyReturned + quantity) -
          discountFor(alreadyReturned);
      lines.add(SaleReturnItem(
        productId: item.productId,
        productName: item.productName,
        quantity: quantity,
        refundAmount: quantity * item.sellingPriceAtSale - discountShare,
        costAmount: quantity * item.buyingPriceAtSale,
        restocked: shouldRestock,
      ));
    }
    final saleReturn = SaleReturn(
      id: newId(),
      saleId: saleId,
      createdAt: DateTime.now(),
      refundMethod: refundMethod,
      reason: cleanReason,
      actorRole: actorRole,
      actorId: actorId,
      actorName: actorName?.trim().isEmpty == true ? null : actorName?.trim(),
      items: lines,
    );
    for (final item in lines.where((item) => item.restocked)) {
      final index = _products.indexWhere((p) => p.id == item.productId);
      _products[index] = _products[index]
          .copyWith(quantity: _products[index].quantity + item.quantity);
    }
    _saleReturns.add(saleReturn);
    _emit(ShopEventType.saleReturned, saleReturn.id, saleReturnRow(saleReturn));
    notifyListeners();
    return saleReturn;
  }

  @override
  ReturnRequest createReturnRequest(
    String saleId,
    Map<String, int> quantities, {
    required Map<String, bool> restockByProduct,
    required String reason,
    required PaymentMethod refundMethod,
    String? requestedById,
    String? requestedByName,
  }) {
    final saleIndex = _sales.indexWhere((sale) => sale.id == saleId);
    if (saleIndex < 0) throw ArgumentError('Sale not found.');
    final sale = _sales[saleIndex];
    if (sale.voided) throw ArgumentError('A voided sale cannot be returned.');
    if (quantities.isEmpty) throw ArgumentError('Select items to return.');
    final cleanReason = reason.trim();
    if (cleanReason.isEmpty || cleanReason.length > 200) {
      throw ArgumentError('Enter a reason up to 200 characters.');
    }
    if (_returnRequests.any((r) => r.saleId == saleId && r.isPending)) {
      throw ArgumentError(
          'A return request for this sale is already waiting for the owner.');
    }
    final committed = <String, int>{};
    for (final oldReturn in _saleReturns.where((r) => r.saleId == saleId)) {
      for (final item in oldReturn.items) {
        committed.update(
          item.productId,
          (quantity) => quantity + item.quantity,
          ifAbsent: () => item.quantity,
        );
      }
    }
    final items = <ReturnRequestItem>[];
    for (final entry in quantities.entries) {
      final item = sale.items.firstWhere(
        (line) => line.productId == entry.key,
        orElse: () => throw ArgumentError('This item was not in the sale.'),
      );
      final quantity = entry.value;
      final alreadyCommitted = committed[item.productId] ?? 0;
      if (quantity <= 0 || alreadyCommitted + quantity > item.quantity) {
        throw ArgumentError('Return quantity exceeds the amount sold.');
      }
      final shouldRestock = restockByProduct[item.productId] == true;
      if (shouldRestock && !_products.any((p) => p.id == item.productId)) {
        throw ArgumentError('Cannot restock a product that no longer exists.');
      }
      items.add(ReturnRequestItem(
        productId: item.productId,
        productName: item.productName,
        quantity: quantity,
        sellingPriceAtSale: item.sellingPriceAtSale,
        restocked: shouldRestock,
      ));
    }
    final request = ReturnRequest(
      id: newId(),
      saleId: saleId,
      saleReference: sale.reference,
      items: items,
      reason: cleanReason,
      refundMethod: refundMethod,
      requestedById: requestedById,
      requestedByName: requestedByName?.trim().isEmpty == true
          ? null
          : requestedByName?.trim(),
      createdAt: DateTime.now(),
    );
    _returnRequests.add(request);
    _emit(ShopEventType.returnRequestCreated, request.id,
        returnRequestRow(request));
    notifyListeners();
    return request;
  }

  @override
  ReturnRequest decideReturnRequest(
    String requestId, {
    required bool approve,
    String? decisionNote,
    String? actorId,
    String? actorName,
  }) {
    final index = _returnRequests.indexWhere((r) => r.id == requestId);
    if (index < 0) throw ArgumentError('Return request not found.');
    final request = _returnRequests[index];
    if (!request.isPending) {
      throw ArgumentError('This request has already been decided.');
    }
    final cleanNote = decisionNote?.trim() ?? '';
    if (cleanNote.length > 200) {
      throw ArgumentError('Note must be 200 characters or fewer.');
    }
    String? resultingReturnId;
    if (approve) {
      final saleReturn = recordSaleReturn(
        request.saleId,
        {for (final item in request.items) item.productId: item.quantity},
        restockByProduct: {
          for (final item in request.items) item.productId: item.restocked,
        },
        reason: request.reason,
        refundMethod: request.refundMethod,
        actorId: actorId,
        actorName: actorName,
        actorRole: UserRole.owner,
      );
      resultingReturnId = saleReturn.id;
    }
    final decided = request.copyWith(
      status:
          approve ? ReturnRequestStatus.approved : ReturnRequestStatus.rejected,
      decidedById: actorId,
      decidedByName:
          actorName?.trim().isEmpty == true ? null : actorName?.trim(),
      decisionNote: cleanNote.isEmpty ? null : cleanNote,
      decidedAt: DateTime.now(),
      resultingReturnId: resultingReturnId,
    );
    // Re-find: approving recorded a return (and notified), which does
    // not reorder _returnRequests, but stay defensive about indices.
    final decidedIndex = _returnRequests.indexWhere((r) => r.id == requestId);
    _returnRequests[decidedIndex] = decided;
    _emit(ShopEventType.returnRequestDecided, decided.id,
        returnRequestRow(decided));
    notifyListeners();
    return decided;
  }

  @override
  void recordRestock(String id, int quantity, int buyingPrice,
      {String actorRole = 'owner'}) {
    if (quantity <= 0 || buyingPrice < 0) {
      throw ArgumentError('Enter valid restock details.');
    }
    final p = _product(id);
    final index = _products.indexWhere((p) => p.id == id);
    _products[index] = _withReceivedStock(p, quantity, buyingPrice);
    final restock = Restock(
      id: newId(),
      productId: id,
      productName: p.name,
      quantity: quantity,
      buyingPrice: buyingPrice,
      createdAt: DateTime.now(),
      actorRole: actorRole,
    );
    _restocks.add(restock);
    _emit(ShopEventType.restockCreated, restock.id, restockRow(restock));
    notifyListeners();
  }

  @override
  void createPurchaseOrder(
    String productId,
    String supplier,
    int quantity,
    int buyingPrice, {
    DateTime? expectedAt,
    String actorRole = 'owner',
    String note = '',
  }) {
    if (supplier.trim().isEmpty || quantity <= 0 || buyingPrice < 0) {
      throw ArgumentError(
          'Enter a supplier, positive quantity and valid unit cost.');
    }
    if (note.trim().length > 200) {
      throw ArgumentError('Note must be 200 characters or fewer.');
    }
    final product = _product(productId);
    final today = DateTime.now();
    if (expectedAt != null &&
        DateTime(expectedAt.year, expectedAt.month, expectedAt.day)
            .isBefore(DateTime(today.year, today.month, today.day))) {
      throw ArgumentError('Expected delivery date cannot be in the past.');
    }
    final order = PurchaseOrder(
      id: newId(),
      productId: product.id,
      productName: product.name,
      supplier: supplier.trim(),
      quantity: quantity,
      receivedQuantity: 0,
      buyingPrice: buyingPrice,
      createdAt: DateTime.now(),
      expectedAt: expectedAt,
      actorRole: actorRole,
      note: note.trim(),
    );
    _purchaseOrders.add(order);
    _emit(
        ShopEventType.purchaseOrderCreated, order.id, purchaseOrderRow(order));
    notifyListeners();
  }

  @override
  void receivePurchaseOrder(String orderId, int quantity, int buyingPrice,
      {String actorRole = 'owner'}) {
    final orderIndex = _purchaseOrders.indexWhere((o) => o.id == orderId);
    if (orderIndex < 0) throw ArgumentError('Purchase order not found.');
    final order = _purchaseOrders[orderIndex];
    if (!order.isOpen ||
        quantity <= 0 ||
        quantity > order.outstandingQuantity ||
        buyingPrice < 0) {
      throw ArgumentError('Enter a valid quantity not exceeding the balance.');
    }
    final productIndex = _products.indexWhere((p) => p.id == order.productId);
    if (productIndex < 0) throw ArgumentError('Product not found.');
    final product = _products[productIndex];
    final restock = Restock(
      id: newId(),
      productId: order.productId,
      productName: order.productName,
      quantity: quantity,
      buyingPrice: buyingPrice,
      createdAt: DateTime.now(),
      purchaseOrderId: order.id,
      actorRole: actorRole,
    );
    final updatedOrder =
        order.copyWith(receivedQuantity: order.receivedQuantity + quantity);
    _purchaseOrders[orderIndex] = updatedOrder;
    _restocks.add(restock);
    _products[productIndex] =
        _withReceivedStock(product, quantity, buyingPrice);
    _emit(ShopEventType.purchaseOrderReceived, restock.id, {
      'orderId': order.id,
      'order': purchaseOrderRow(updatedOrder),
      'restock': restockRow(restock),
    });
    notifyListeners();
  }

  Product _withReceivedStock(Product product, int quantity, int unitCost) {
    final totalQuantity = product.quantity + quantity;
    final weightedCost = totalQuantity == 0
        ? unitCost
        : ((product.buyingPrice * product.quantity + unitCost * quantity) /
                totalQuantity)
            .round();
    return product.copyWith(
      quantity: totalQuantity,
      buyingPrice: weightedCost,
    );
  }

  @override
  void cancelPurchaseOrder(String orderId) {
    final index = _purchaseOrders.indexWhere((o) => o.id == orderId);
    if (index < 0) throw ArgumentError('Purchase order not found.');
    final order = _purchaseOrders[index];
    if (!order.isOpen) {
      throw ArgumentError('This purchase order is already closed.');
    }
    final cancelled = order.copyWith(cancelled: true);
    _purchaseOrders[index] = cancelled;
    _emit(
      ShopEventType.purchaseOrderCancelled,
      cancelled.id,
      purchaseOrderRow(cancelled),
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
      SummaryPeriod.year => (
          DateTime(now.year),
          DateTime(now.year + 1),
          DateTime(now.year - 1),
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
    for (final saleReturn
        in _saleReturns.where((saleReturn) => inRange(saleReturn.createdAt))) {
      if (saleReturn.refundMethod == PaymentMethod.cash) {
        cash -= saleReturn.refundTotal;
      } else {
        mpesa -= saleReturn.refundTotal;
      }
      profit -= saleReturn.profitReversal;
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
