import '../data/shop_snapshot.dart';
import '../models/daily_tools.dart';
import '../models/expense.dart';
import '../models/product.dart';
import '../models/purchase_order.dart';
import '../models/restock.dart';
import '../models/sale.dart';
import '../models/stock_movement.dart';
import '../models/team_records.dart';

/// Merges two shop snapshots (e.g. this phone and the latest cloud copy)
/// without losing records from either side:
///
/// - Sales, restocks, expenses, adjustments and stock counts are unioned
///   by id. For the same sale/expense id a voided copy always wins, so a
///   void made on one device is never resurrected by another device.
/// - Closings are unioned by day, keeping the most recently recorded one.
/// - Products are unioned by id. Name/prices/threshold come from the side
///   with the latest activity for that product. Missing legacy opening
///   balances are reconstructed from that side's quantity and movement
///   history before the union is derived. Products tombstoned
///   (`deletedProductIds`) on either side are excluded, with their
///   adjustments, so deletions are never resurrected by a merge.
///
/// The result is validated exactly like a restored backup.
ShopSnapshot mergeShopSnapshots(ShopSnapshot local, ShopSnapshot remote) {
  // Deleted-product tombstones from either side win over the union: a
  // product deleted on one device must not be resurrected because the
  // other device's snapshot still contains it.
  final tombstones = <String>{
    ...local.deletedProductIds,
    ...remote.deletedProductIds,
  };
  final mergedAdjustments = _unionById<StockAdjustment>(
          local.adjustments, remote.adjustments, (x) => x.id, (a, b) => a)
      .where((a) => !tombstones.contains(a.productId))
      .toList();
  final mergedRestocks = _unionById<Restock>(
      local.restocks, remote.restocks, (x) => x.id, (a, b) => a);
  Product catalogMetadataSource(Product a, Product b) {
    final aUpdatedAt = a.catalogUpdatedAt;
    final bUpdatedAt = b.catalogUpdatedAt;
    if (aUpdatedAt != null || bUpdatedAt != null) {
      if (bUpdatedAt == null ||
          (aUpdatedAt != null && !aUpdatedAt.isBefore(bUpdatedAt))) {
        return a;
      }
      return b;
    }
    final aHasMetadata =
        a.sku != null || a.barcode != null || a.category != null;
    final bHasMetadata =
        b.sku != null || b.barcode != null || b.category != null;
    if (bHasMetadata && !aHasMetadata) return b;
    return a;
  }

  Product mergeProduct(Product a, Product b) {
    final useLocal =
        _activity(local, a.id).compareTo(_activity(remote, b.id)) >= 0;
    final winner = useLocal ? a : b;
    final metadataSource = catalogMetadataSource(a, b);
    final source = useLocal ? local : remote;
    final includedRestockIds = {
      for (final r in source.restocks)
        if (r.productId == a.id) r.id,
    };
    var blendedQuantity = winner.quantity;
    var blendedCost = winner.buyingPrice;
    for (final restock in mergedRestocks.where(
        (r) => r.productId == a.id && !includedRestockIds.contains(r.id))) {
      final nextQuantity = blendedQuantity + restock.quantity;
      blendedCost = blendedQuantity <= 0
          ? restock.buyingPrice
          : ((blendedCost * blendedQuantity +
                      restock.buyingPrice * restock.quantity) /
                  nextQuantity)
              .round();
      blendedQuantity = nextQuantity;
    }
    return Product(
      id: a.id,
      name: winner.name,
      buyingPrice: blendedCost,
      sellingPrice: winner.sellingPrice,
      quantity: winner.quantity,
      lowStockThreshold: winner.lowStockThreshold,
      targetStockLevel: winner.targetStockLevel,
      sku: metadataSource.sku,
      barcode: metadataSource.barcode,
      category: metadataSource.category,
      catalogUpdatedAt: metadataSource.catalogUpdatedAt,
    );
  }

  final mergedOrders = _unionById<PurchaseOrder>(
    local.purchaseOrders,
    remote.purchaseOrders,
    (x) => x.id,
    (a, b) => a.copyWith(
      receivedQuantity: a.receivedQuantity >= b.receivedQuantity
          ? a.receivedQuantity
          : b.receivedQuantity,
      cancelled: a.cancelled || b.cancelled,
    ),
  );
  int receivedFor(PurchaseOrder order) {
    final receipts = mergedRestocks.where((r) => r.purchaseOrderId == order.id);
    if (receipts.isEmpty) return order.receivedQuantity;
    return receipts.fold<int>(0, (sum, r) => sum + r.quantity);
  }

  final mergedOrdersWithReceipts = [
    for (final order in mergedOrders)
      order.copyWith(receivedQuantity: receivedFor(order)),
  ];
  final mergedSales = _unionById<Sale>(
    local.sales,
    remote.sales,
    (x) => x.id,
    (a, b) {
      if (a.voided != b.voided) return a.voided ? a : b;
      if (a.voided && b.voided) {
        final av = a.voidedAt ?? a.createdAt;
        final bv = b.voidedAt ?? b.createdAt;
        return av.compareTo(bv) >= 0 ? a : b;
      }
      return a;
    },
  );
  final mergedReturns = _unionById(
    local.saleReturns,
    remote.saleReturns,
    (saleReturn) => saleReturn.id,
    (a, b) => a,
  );
  final mergedExpenses = _unionById<Expense>(
    local.expenses,
    remote.expenses,
    (x) => x.id,
    (a, b) => (a.voided || !b.voided) ? a : b,
  );
  final mergedClosings = _mergeClosings(local.closings, remote.closings);
  final mergedCounts = _unionById<StockCountRecord>(
      local.counts, remote.counts, (x) => x.id, (a, b) => a);
  final mergedHandovers = _unionById<HandoverRecord>(
      local.handovers, remote.handovers, (x) => x.id, (a, b) => a);
  final mergedMessages = _unionById<ShopMessage>(
      local.messages, remote.messages, (x) => x.id, (a, b) => a);
  final mergedReturnRequests = _unionById<ReturnRequest>(
    local.returnRequests,
    remote.returnRequests,
    (x) => x.id,
    (a, b) {
      // A decided copy always wins over a still-pending one (the
      // owner's decision must not be resurrected as pending); between
      // two decisions keep the later one.
      if (a.status == ReturnRequestStatus.pending &&
          b.status != ReturnRequestStatus.pending) {
        return b;
      }
      if (b.status == ReturnRequestStatus.pending &&
          a.status != ReturnRequestStatus.pending) {
        return a;
      }
      final aAt = a.decidedAt ?? a.createdAt;
      final bAt = b.decidedAt ?? b.createdAt;
      return aAt.compareTo(bAt) >= 0 ? a : b;
    },
  );

  int movementDelta(ShopSnapshot snapshot, String productId) {
    var delta = 0;
    for (final adjustment
        in snapshot.adjustments.where((a) => a.productId == productId)) {
      delta += adjustment.delta;
    }
    for (final restock
        in snapshot.restocks.where((r) => r.productId == productId)) {
      delta += restock.quantity;
    }
    for (final sale in snapshot.sales.where((s) => !s.voided)) {
      for (final item in sale.items.where((i) => i.productId == productId)) {
        delta -= item.quantity;
      }
    }
    for (final saleReturn in snapshot.saleReturns) {
      for (final item in saleReturn.items
          .where((item) => item.productId == productId && item.restocked)) {
        delta += item.quantity;
      }
    }
    return delta;
  }

  final productsById = <String, Product>{
    for (final p in remote.products)
      if (!tombstones.contains(p.id)) p.id: p,
  };
  Product? findProduct(List<Product> products, String id) {
    for (final product in products) {
      if (product.id == id) return product;
    }
    return null;
  }

  for (final product in productsById.values) {
    if (mergedAdjustments.any((a) =>
        a.productId == product.id &&
        (a.isOpeningBalance || a.reason == 'Opening stock'))) {
      continue;
    }
    final localProduct = findProduct(local.products, product.id);
    final remoteProduct = findProduct(remote.products, product.id);
    final useLocal = remoteProduct == null ||
        (localProduct != null &&
            _activity(local, product.id)
                    .compareTo(_activity(remote, product.id)) >=
                0);
    final source = useLocal ? local : remote;
    final sourceProduct = useLocal ? localProduct : remoteProduct;
    if (sourceProduct == null) {
      throw StateError('Merged product has no source snapshot.');
    }
    final baseQuantity =
        sourceProduct.quantity - movementDelta(source, product.id);
    final baseId = 'legacy-opening-${product.id}';
    var adjustmentId = baseId;
    var suffix = 1;
    while (mergedAdjustments.any((a) => a.id == adjustmentId)) {
      adjustmentId = '$baseId-$suffix';
      suffix++;
    }
    final movementDates = <DateTime>[
      ...source.adjustments
          .where((a) => a.productId == product.id)
          .map((a) => a.date),
      ...source.restocks
          .where((r) => r.productId == product.id)
          .map((r) => r.createdAt),
      for (final sale in source.sales
          .where((s) => s.items.any((i) => i.productId == product.id)))
        sale.createdAt,
    ]..sort();
    mergedAdjustments.add(StockAdjustment(
      id: adjustmentId,
      productId: product.id,
      productName: sourceProduct.name,
      delta: baseQuantity,
      reason: 'Opening stock',
      date: movementDates.isEmpty
          ? DateTime.fromMillisecondsSinceEpoch(0)
          : movementDates.first.subtract(const Duration(microseconds: 1)),
      isOpeningBalance: true,
    ));
  }

  int derivedQuantity(String productId) {
    var q = 0;
    for (final a in mergedAdjustments) {
      if (a.productId == productId) q += a.delta;
    }
    for (final r in mergedRestocks) {
      if (r.productId == productId) q += r.quantity;
    }
    for (final s in mergedSales) {
      if (s.voided) continue;
      for (final i in s.items) {
        if (i.productId == productId) q -= i.quantity;
      }
    }
    for (final saleReturn in mergedReturns) {
      for (final item in saleReturn.items
          .where((item) => item.productId == productId && item.restocked)) {
        q += item.quantity;
      }
    }
    return q < 0 ? 0 : q;
  }

  for (final p in local.products) {
    if (tombstones.contains(p.id)) continue;
    final existing = productsById[p.id];
    if (existing == null) {
      productsById[p.id] = p;
    } else {
      final merged = mergeProduct(p, existing);
      productsById[p.id] = merged.copyWith(quantity: derivedQuantity(p.id));
    }
  }
  for (final p in remote.products) {
    if (tombstones.contains(p.id)) continue;
    if (!local.products.any((localProduct) => localProduct.id == p.id)) {
      productsById[p.id] = p.copyWith(quantity: derivedQuantity(p.id));
    }
  }

  final merged = ShopSnapshot(
    products: productsById.values.toList(),
    sales: mergedSales,
    saleReturns: mergedReturns,
    restocks: mergedRestocks,
    purchaseOrders: mergedOrdersWithReceipts,
    expenses: mergedExpenses,
    adjustments: mergedAdjustments,
    closings: mergedClosings,
    counts: mergedCounts,
    handovers: mergedHandovers,
    returnRequests: mergedReturnRequests,
    messages: mergedMessages,
    deletedProductIds: tombstones.toList()..sort(),
  );
  merged.validate();
  return merged;
}

List<T> _unionById<T>(List<T> local, List<T> remote, String Function(T) idOf,
    T Function(T local, T remote) resolve) {
  final byId = <String, T>{};
  for (final item in remote) {
    byId[idOf(item)] = item;
  }
  for (final item in local) {
    final existing = byId[idOf(item)];
    byId[idOf(item)] = existing == null ? item : resolve(item, existing);
  }
  return byId.values.toList();
}

List<ClosingRecord> _mergeClosings(
    List<ClosingRecord> local, List<ClosingRecord> remote) {
  String dayKey(ClosingRecord c) => '${c.day.year}-${c.day.month}-${c.day.day}';
  final byDay = <String, ClosingRecord>{};
  for (final c in remote) {
    byDay[dayKey(c)] = c;
  }
  for (final c in local) {
    final existing = byDay[dayKey(c)];
    if (existing == null || c.recordedAt.compareTo(existing.recordedAt) >= 0) {
      byDay[dayKey(c)] = c;
    }
  }
  return byDay.values.toList();
}

DateTime _activity(ShopSnapshot snapshot, String productId) {
  var latest = DateTime.fromMillisecondsSinceEpoch(0);
  void consider(DateTime d) {
    if (d.isAfter(latest)) latest = d;
  }

  for (final r in snapshot.restocks) {
    if (r.productId == productId) consider(r.createdAt);
  }
  for (final s in snapshot.sales) {
    if (s.items.any((i) => i.productId == productId)) {
      consider(s.createdAt);
      if (s.voidedAt != null) consider(s.voidedAt!);
    }
  }
  for (final saleReturn in snapshot.saleReturns) {
    if (saleReturn.items.any((i) => i.productId == productId)) {
      consider(saleReturn.createdAt);
    }
  }
  for (final a in snapshot.adjustments) {
    if (a.productId == productId) consider(a.date);
  }
  for (final c in snapshot.counts) {
    if (c.lines.any((l) => l.productId == productId)) consider(c.date);
  }
  return latest;
}
