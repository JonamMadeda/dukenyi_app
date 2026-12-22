import '../data/shop_snapshot.dart';
import '../models/daily_tools.dart';
import '../models/expense.dart';
import '../models/product.dart';
import '../models/restock.dart';
import '../models/sale.dart';
import '../models/stock_movement.dart';

/// Merges two shop snapshots (e.g. this phone and the latest cloud copy)
/// without losing records from either side:
///
/// - Sales, restocks, expenses, adjustments and stock counts are unioned
///   by id. For the same sale/expense id a voided copy always wins, so a
///   void made on one device is never resurrected by another device.
/// - Closings are unioned by day, keeping the most recently recorded one.
/// - Products are unioned by id. Name/prices/threshold come from the side
///   with the latest activity for that product. Quantity is *recomputed*
///   from the merged stock movements (opening/edit adjustments + restocks
///   − non-voided sales) whenever adjustment records exist for the product
///   — which is every product created through the app — because that is
///   the only quantity consistent with both devices' sales. Legacy
///   products without adjustments keep the winning side's quantity.
///
/// The result is validated exactly like a restored backup.
ShopSnapshot mergeShopSnapshots(ShopSnapshot local, ShopSnapshot remote) {
  Product mergeProduct(Product a, Product b) {
    final winner =
        _activity(local, a.id).compareTo(_activity(remote, b.id)) >= 0 ? a : b;
    return Product(
      id: a.id,
      name: winner.name,
      buyingPrice: winner.buyingPrice,
      sellingPrice: winner.sellingPrice,
      quantity: winner.quantity,
      lowStockThreshold: winner.lowStockThreshold,
    );
  }

  final mergedAdjustments = _unionById<StockAdjustment>(
      local.adjustments, remote.adjustments, (x) => x.id, (a, b) => a);
  final mergedRestocks = _unionById<Restock>(
      local.restocks, remote.restocks, (x) => x.id, (a, b) => a);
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
  final mergedExpenses = _unionById<Expense>(
    local.expenses,
    remote.expenses,
    (x) => x.id,
    (a, b) => (a.voided || !b.voided) ? a : b,
  );
  final mergedClosings = _mergeClosings(local.closings, remote.closings);
  final mergedCounts = _unionById<StockCountRecord>(
      local.counts, remote.counts, (x) => x.id, (a, b) => a);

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
    return q < 0 ? 0 : q;
  }

  final hasAdjustments = {
    for (final a in mergedAdjustments) a.productId,
  };

  final productsById = <String, Product>{};
  for (final p in remote.products) {
    productsById[p.id] = p;
  }
  for (final p in local.products) {
    final existing = productsById[p.id];
    if (existing == null) {
      productsById[p.id] = p;
    } else {
      final merged = mergeProduct(p, existing);
      productsById[p.id] = hasAdjustments.contains(p.id)
          ? merged.copyWith(quantity: derivedQuantity(p.id))
          : merged;
    }
  }
  // Products present on only one side still get derived quantities when
  // movement records from the other side refer to them.
  for (final entry in productsById.entries) {
    final inBoth = local.products.any((p) => p.id == entry.key) &&
        remote.products.any((p) => p.id == entry.key);
    if (!inBoth && hasAdjustments.contains(entry.key)) {
      productsById[entry.key] =
          entry.value.copyWith(quantity: derivedQuantity(entry.key));
    }
  }

  final merged = ShopSnapshot(
    products: productsById.values.toList(),
    sales: mergedSales,
    restocks: mergedRestocks,
    expenses: mergedExpenses,
    adjustments: mergedAdjustments,
    closings: mergedClosings,
    counts: mergedCounts,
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
  for (final a in snapshot.adjustments) {
    if (a.productId == productId) consider(a.date);
  }
  for (final c in snapshot.counts) {
    if (c.lines.any((l) => l.productId == productId)) consider(c.date);
  }
  return latest;
}
