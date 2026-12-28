import '../models/product.dart';
import '../models/sale.dart';
import '../models/saleitem.dart';
import '../models/sale_return.dart';
import '../models/restock.dart';
import '../models/purchase_order.dart';
import '../models/expense.dart';
import '../models/stock_movement.dart';
import '../models/daily_tools.dart';
import '../models/team_records.dart';
import '../models/userrole.dart';

typedef JsonMap = Map<String, Object?>;

class ShopSnapshot {
  static const int currentVersion = 4;

  final List<Product> products;
  final List<Sale> sales;
  final List<SaleReturn> saleReturns;
  final List<Restock> restocks;
  final List<PurchaseOrder> purchaseOrders;
  final List<Expense> expenses;
  final List<StockAdjustment> adjustments;
  final List<ClosingRecord> closings;
  final List<StockCountRecord> counts;
  final List<HandoverRecord> handovers;
  final List<ReturnRequest> returnRequests;
  final List<ShopMessage> messages;

  /// Tombstones of owner-deleted products. Carried in snapshots so a
  /// union-merge during bootstrap cannot resurrect a product whose
  /// deletion event this device never saw (e.g. pruned while offline).
  /// Empty in backups that predate product deletion.
  final List<String> deletedProductIds;

  const ShopSnapshot({
    required this.products,
    required this.sales,
    required this.restocks,
    this.saleReturns = const [],
    this.purchaseOrders = const [],
    this.expenses = const [],
    this.adjustments = const [],
    this.closings = const [],
    this.counts = const [],
    this.handovers = const [],
    this.returnRequests = const [],
    this.messages = const [],
    this.deletedProductIds = const [],
  });

  JsonMap toJson() => {
        'version': currentVersion,
        'products': [
          for (final p in products)
            {
              'id': p.id,
              'name': p.name,
              'buy': p.buyingPrice,
              'sell': p.sellingPrice,
              'quantity': p.quantity,
              'threshold': p.lowStockThreshold,
              if (p.targetStockLevel != null)
                'targetStockLevel': p.targetStockLevel,
              if (p.sku != null) 'sku': p.sku,
              if (p.barcode != null) 'barcode': p.barcode,
              if (p.category != null) 'category': p.category,
              if (p.catalogUpdatedAt != null)
                'catalogUpdatedAt': p.catalogUpdatedAt!.toIso8601String(),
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
              if (s.operatorId != null) 'operatorId': s.operatorId,
              if (s.operatorName != null) 'operatorName': s.operatorName,
              if (s.paymentReference != null)
                'paymentReference': s.paymentReference,
              if (s.cashReceived != null) 'cashReceived': s.cashReceived,
              'paymentConfirmed': s.paymentConfirmed,
              if (s.discountReason != null) 'discountReason': s.discountReason,
              'voided': s.voided,
              'voidedAt': s.voidedAt?.toIso8601String(),
              if (s.voidReason != null) 'voidReason': s.voidReason,
              if (s.voidedById != null) 'voidedById': s.voidedById,
              if (s.voidedByName != null) 'voidedByName': s.voidedByName,
              if (s.voidedByRole != null) 'voidedByRole': s.voidedByRole!.name,
              'items': [
                for (final i in s.items)
                  {
                    'productId': i.productId,
                    'name': i.productName,
                    'quantity': i.quantity,
                    'buy': i.buyingPriceAtSale,
                    'sell': i.sellingPriceAtSale,
                    'discount': i.discountAmount,
                  }
              ],
            }
        ],
        'saleReturns': [
          for (final r in saleReturns)
            {
              'id': r.id,
              'saleId': r.saleId,
              'date': r.createdAt.toIso8601String(),
              'refundMethod': r.refundMethod.name,
              'reason': r.reason,
              'actorRole': r.actorRole.name,
              if (r.actorId != null) 'actorId': r.actorId,
              if (r.actorName != null) 'actorName': r.actorName,
              'items': [
                for (final i in r.items)
                  {
                    'productId': i.productId,
                    'name': i.productName,
                    'quantity': i.quantity,
                    'refundAmount': i.refundAmount,
                    'costAmount': i.costAmount,
                    'restocked': i.restocked,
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
              if (r.purchaseOrderId != null)
                'purchaseOrderId': r.purchaseOrderId,
              'actorRole': r.actorRole,
            }
        ],
        'purchaseOrders': [
          for (final o in purchaseOrders)
            {
              'id': o.id,
              'productId': o.productId,
              'productName': o.productName,
              'supplier': o.supplier,
              'quantity': o.quantity,
              'receivedQuantity': o.receivedQuantity,
              'buyingPrice': o.buyingPrice,
              'createdAt': o.createdAt.toIso8601String(),
              'expectedAt': o.expectedAt?.toIso8601String(),
              'cancelled': o.cancelled,
              'actorRole': o.actorRole,
              'note': o.note,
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
              'actorRole': a.actorRole,
              if (a.isOpeningBalance) 'openingBalance': true,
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
              'actorRole': c.actorRole,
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
        'handovers': [
          for (final h in handovers)
            {
              'id': h.id,
              if (h.operatorId != null) 'operatorId': h.operatorId,
              if (h.operatorName != null) 'operatorName': h.operatorName,
              'day': h.day.toIso8601String(),
              'date': h.recordedAt.toIso8601String(),
              'expectedCash': h.expectedCash,
              'expectedMpesa': h.expectedMpesa,
              'openingFloat': h.openingFloat,
              'declaredCash': h.declaredCash,
              'note': h.note,
            }
        ],
        'returnRequests': [
          for (final r in returnRequests)
            {
              'id': r.id,
              'saleId': r.saleId,
              'reference': r.saleReference,
              'reason': r.reason,
              'refundMethod': r.refundMethod.name,
              'status': r.status.name,
              if (r.requestedById != null) 'requestedById': r.requestedById,
              if (r.requestedByName != null)
                'requestedByName': r.requestedByName,
              'date': r.createdAt.toIso8601String(),
              if (r.decidedById != null) 'decidedById': r.decidedById,
              if (r.decidedByName != null) 'decidedByName': r.decidedByName,
              if (r.decisionNote != null) 'decisionNote': r.decisionNote,
              if (r.decidedAt != null)
                'decidedAt': r.decidedAt!.toIso8601String(),
              if (r.resultingReturnId != null)
                'resultingReturnId': r.resultingReturnId,
              'items': [
                for (final i in r.items)
                  {
                    'productId': i.productId,
                    'name': i.productName,
                    'quantity': i.quantity,
                    'sell': i.sellingPriceAtSale,
                    'restocked': i.restocked,
                  }
              ],
            }
        ],
        'messages': [
          for (final m in messages)
            {
              'id': m.id,
              'text': m.text,
              if (m.authorName != null) 'authorName': m.authorName,
              'date': m.createdAt.toIso8601String(),
            }
        ],
        if (deletedProductIds.isNotEmpty)
          'deletedProductIds': [...deletedProductIds]..sort(),
      };

  static List<String> _deletedProductIds(JsonMap data) {
    final value = data['deletedProductIds'];
    if (value == null) return const [];
    if (value is! List) {
      throw const FormatException('Invalid deletedProductIds.');
    }
    final ids = <String>{};
    for (final entry in value) {
      if (entry is! String || entry.isEmpty) {
        throw const FormatException('Invalid deletedProductIds.');
      }
      ids.add(entry);
    }
    return ids.toList()..sort();
  }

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
    if (version != 1 && version != 2 && version != 3 && version != 4) {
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
              lowStockThreshold: p['threshold'] as int,
              targetStockLevel: p['targetStockLevel'] as int?,
              sku: p['sku'] as String?,
              barcode: p['barcode'] as String?,
              category: p['category'] as String?,
              catalogUpdatedAt: p['catalogUpdatedAt'] == null
                  ? null
                  : DateTime.parse(p['catalogUpdatedAt'] as String))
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
              operatorId: s['operatorId'] as String?,
              operatorName: s['operatorName'] as String?,
              paymentReference: s['paymentReference'] as String?,
              cashReceived: s['cashReceived'] as int?,
              paymentConfirmed: s['paymentConfirmed'] as bool? ?? true,
              discountReason: s['discountReason'] as String?,
              voided: s['voided'] as bool,
              voidedAt: s['voidedAt'] == null
                  ? null
                  : DateTime.parse(s['voidedAt'] as String),
              voidReason: s['voidReason'] as String?,
              voidedById: s['voidedById'] as String?,
              voidedByName: s['voidedByName'] as String?,
              voidedByRole: s['voidedByRole'] == null
                  ? null
                  : UserRole.values.byName(s['voidedByRole'] as String),
              items: [
                for (final i in _rows(s, 'items', required: true))
                  SaleItem(
                      productId: i['productId'] as String,
                      productName: i['name'] as String,
                      quantity: i['quantity'] as int,
                      buyingPriceAtSale: i['buy'] as int,
                      sellingPriceAtSale: i['sell'] as int,
                      discountAmount: i['discount'] as int? ?? 0)
              ])
      ],
      saleReturns: [
        for (final r in _rows(data, 'saleReturns', required: version == 4))
          SaleReturn(
            id: r['id'] as String,
            saleId: r['saleId'] as String,
            createdAt: DateTime.parse(r['date'] as String),
            refundMethod:
                PaymentMethod.values.byName(r['refundMethod'] as String),
            reason: r['reason'] as String,
            actorRole: UserRole.values.byName(r['actorRole'] as String),
            actorId: r['actorId'] as String?,
            actorName: r['actorName'] as String?,
            items: [
              for (final i in _rows(r, 'items', required: true))
                SaleReturnItem(
                  productId: i['productId'] as String,
                  productName: i['name'] as String,
                  quantity: i['quantity'] as int,
                  refundAmount: i['refundAmount'] as int,
                  costAmount: i['costAmount'] as int,
                  restocked: i['restocked'] as bool,
                )
            ],
          )
      ],
      restocks: [
        for (final r in _rows(data, 'restocks', required: true))
          Restock(
              id: r['id'] as String,
              productId: r['productId'] as String,
              productName: r['name'] as String,
              quantity: r['quantity'] as int,
              buyingPrice: r['buy'] as int,
              createdAt: DateTime.parse(r['date'] as String),
              purchaseOrderId: r['purchaseOrderId'] as String?,
              actorRole: r['actorRole'] as String? ?? 'unknown')
      ],
      purchaseOrders: [
        for (final o in _rows(data, 'purchaseOrders'))
          PurchaseOrder(
            id: o['id'] as String,
            productId: o['productId'] as String,
            productName: o['productName'] as String,
            supplier: o['supplier'] as String,
            quantity: o['quantity'] as int,
            receivedQuantity: o['receivedQuantity'] as int,
            buyingPrice: o['buyingPrice'] as int,
            createdAt: DateTime.parse(o['createdAt'] as String),
            expectedAt: o['expectedAt'] == null
                ? null
                : DateTime.parse(o['expectedAt'] as String),
            cancelled: o['cancelled'] == true,
            actorRole: o['actorRole'] as String? ?? 'unknown',
            note: o['note'] as String? ?? '',
          ),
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
              date: DateTime.parse(a['date'] as String),
              isOpeningBalance:
                  a['openingBalance'] == true || a['reason'] == 'Opening stock',
              actorRole: a['actorRole'] as String? ?? 'unknown')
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
              ],
              actorRole: c['actorRole'] as String? ?? 'unknown')
      ],
      handovers: [
        for (final h in _rows(data, 'handovers'))
          HandoverRecord(
            id: h['id'] as String,
            operatorId: h['operatorId'] as String?,
            operatorName: h['operatorName'] as String?,
            day: DateTime.parse(h['day'] as String),
            recordedAt: DateTime.parse(h['date'] as String),
            expectedCash: h['expectedCash'] as int,
            expectedMpesa: h['expectedMpesa'] as int,
            openingFloat: h['openingFloat'] as int? ?? 0,
            declaredCash: h['declaredCash'] as int,
            note: h['note'] as String? ?? '',
          ),
      ],
      returnRequests: [
        for (final r in _rows(data, 'returnRequests'))
          ReturnRequest(
            id: r['id'] as String,
            saleId: r['saleId'] as String,
            saleReference: r['reference'] as String? ?? '',
            reason: r['reason'] as String,
            refundMethod:
                PaymentMethod.values.byName(r['refundMethod'] as String),
            status: ReturnRequestStatus.values
                .byName(r['status'] as String? ?? 'pending'),
            requestedById: r['requestedById'] as String?,
            requestedByName: r['requestedByName'] as String?,
            createdAt: DateTime.parse(r['date'] as String),
            decidedById: r['decidedById'] as String?,
            decidedByName: r['decidedByName'] as String?,
            decisionNote: r['decisionNote'] as String?,
            decidedAt: r['decidedAt'] == null
                ? null
                : DateTime.parse(r['decidedAt'] as String),
            resultingReturnId: r['resultingReturnId'] as String?,
            items: [
              for (final i in _rows(r, 'items', required: true))
                ReturnRequestItem(
                  productId: i['productId'] as String,
                  productName: i['name'] as String,
                  quantity: i['quantity'] as int,
                  sellingPriceAtSale: i['sell'] as int? ?? 0,
                  restocked: i['restocked'] as bool? ?? true,
                ),
            ],
          ),
      ],
      messages: [
        for (final m in _rows(data, 'messages'))
          ShopMessage(
            id: m['id'] as String,
            text: m['text'] as String,
            authorName: m['authorName'] as String?,
            createdAt: DateTime.parse(m['date'] as String),
          ),
      ],
      deletedProductIds: _deletedProductIds(data),
    );
    snapshot.validate();
    return snapshot;
  }

  /// Record counts per collection, used in backup/cloud metadata so a
  /// restore can be described (and sanity-checked) without opening it.
  Map<String, int> get recordCounts => {
        'products': products.length,
        'sales': sales.length,
        'saleReturns': saleReturns.length,
        'restocks': restocks.length,
        'purchaseOrders': purchaseOrders.length,
        'expenses': expenses.length,
        'adjustments': adjustments.length,
        'closings': closings.length,
        'counts': counts.length,
        'handovers': handovers.length,
        'returnRequests': returnRequests.length,
        'messages': messages.length,
      };

  void validate() {
    final ids = products.map((p) => p.id).toSet();
    final salesById = {for (final sale in sales) sale.id: sale};
    final returnedQuantities = <String, Map<String, int>>{};
    final returnedAmounts = <String, Map<String, int>>{};
    var invalidReturn = false;
    for (final saleReturn in saleReturns) {
      final sale = salesById[saleReturn.saleId];
      if (sale == null || sale.voided || saleReturn.items.isEmpty) {
        invalidReturn = true;
        continue;
      }
      final seen = <String>{};
      for (final returned in saleReturn.items) {
        final matchingItems =
            sale.items.where((item) => item.productId == returned.productId);
        if (!seen.add(returned.productId) || matchingItems.length != 1) {
          invalidReturn = true;
          continue;
        }
        final sold = matchingItems.single;
        final quantities =
            returnedQuantities.putIfAbsent(sale.id, () => <String, int>{});
        final amounts =
            returnedAmounts.putIfAbsent(sale.id, () => <String, int>{});
        final nextQuantity =
            (quantities[returned.productId] ?? 0) + returned.quantity;
        final nextAmount =
            (amounts[returned.productId] ?? 0) + returned.refundAmount;
        if (returned.quantity <= 0 ||
            nextQuantity > sold.quantity ||
            returned.refundAmount < 0 ||
            nextAmount > sold.total ||
            returned.costAmount != returned.quantity * sold.buyingPriceAtSale) {
          invalidReturn = true;
        } else {
          quantities[returned.productId] = nextQuantity;
          amounts[returned.productId] = nextAmount;
        }
      }
    }
    if (ids.length != products.length ||
        products.any((p) =>
            p.id.isEmpty ||
            p.name.trim().isEmpty ||
            p.quantity < 0 ||
            p.buyingPrice < 0 ||
            p.sellingPrice < 0 ||
            p.lowStockThreshold < 0 ||
            (p.targetStockLevel != null &&
                p.targetStockLevel! <= p.lowStockThreshold)) ||
        sales.any((s) =>
            s.items.isEmpty ||
            s.items.any((i) =>
                !ids.contains(i.productId) ||
                i.quantity <= 0 ||
                i.buyingPriceAtSale < 0 ||
                i.sellingPriceAtSale < 0 ||
                i.discountAmount < 0 ||
                i.discountAmount > i.grossTotal) ||
            (s.cashReceived != null &&
                (s.cashReceived! < s.total ||
                    s.paymentMethod != PaymentMethod.cash)) ||
            (s.paymentMethod == PaymentMethod.mpesa && !s.paymentConfirmed)) ||
        saleReturns.any((r) =>
            r.id.isEmpty ||
            r.saleId.isEmpty ||
            r.reason.trim().isEmpty ||
            r.items.isEmpty ||
            !sales.any((s) => s.id == r.saleId) ||
            r.items.any((i) =>
                !ids.contains(i.productId) ||
                i.quantity <= 0 ||
                i.refundAmount < 0 ||
                i.costAmount < 0)) ||
        invalidReturn ||
        restocks.any((r) =>
            !ids.contains(r.productId) ||
            r.quantity <= 0 ||
            r.buyingPrice < 0) ||
        purchaseOrders.any((o) =>
            o.id.isEmpty ||
            !ids.contains(o.productId) ||
            o.supplier.trim().isEmpty ||
            o.quantity <= 0 ||
            o.receivedQuantity < 0 ||
            o.buyingPrice < 0) ||
        restocks.any((r) =>
            r.purchaseOrderId != null &&
            !purchaseOrders.any((o) => o.id == r.purchaseOrderId)) ||
        expenses.any((e) => e.amount <= 0) ||
        adjustments.any((a) => !ids.contains(a.productId)) ||
        counts.any((c) => c.lines.any((l) =>
            !ids.contains(l.productId) || l.actual < 0 || l.expected < 0)) ||
        handovers.any((h) =>
            h.id.isEmpty ||
            h.openingFloat < 0 ||
            h.declaredCash < 0 ||
            h.note.length > 200) ||
        returnRequests.any((r) =>
            r.id.isEmpty ||
            r.saleId.isEmpty ||
            r.reason.trim().isEmpty ||
            r.items.isEmpty ||
            r.items.any((i) => i.quantity <= 0 || i.sellingPriceAtSale < 0)) ||
        messages.any((m) => m.id.isEmpty || m.text.trim().isEmpty) ||
        closings.any((c) => c.actualCash < 0 || c.actualMpesa < 0)) {
      throw const FormatException('Invalid shop records.');
    }
    for (final group in [
      sales.map((s) => s.id),
      saleReturns.map((r) => r.id),
      restocks.map((r) => r.id),
      purchaseOrders.map((o) => o.id),
      expenses.map((e) => e.id),
      adjustments.map((a) => a.id),
      closings.map((c) => c.id),
      counts.map((c) => c.id),
      handovers.map((h) => h.id),
      returnRequests.map((r) => r.id),
      messages.map((m) => m.id),
    ]) {
      final values = group.toList();
      if (values.toSet().length != values.length ||
          values.any((id) => id.isEmpty)) {
        throw const FormatException('Duplicate or missing record IDs.');
      }
    }
    for (final sale in sales) {
      final returned = <String, int>{};
      for (final saleReturn in saleReturns.where((r) => r.saleId == sale.id)) {
        for (final item in saleReturn.items) {
          returned.update(
              item.productId, (quantity) => quantity + item.quantity,
              ifAbsent: () => item.quantity);
        }
      }
      if (sale.voided && returned.isNotEmpty) {
        throw const FormatException('Voided sales cannot have returns.');
      }
      for (final item in sale.items) {
        if ((returned[item.productId] ?? 0) > item.quantity) {
          throw const FormatException(
              'Returned quantity exceeds sold quantity.');
        }
      }
    }
  }
}
