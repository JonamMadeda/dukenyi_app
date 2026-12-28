import '../data/shop_snapshot.dart';
import '../models/daily_tools.dart';
import '../models/expense.dart';
import '../models/product.dart';
import '../models/restock.dart';
import '../models/purchase_order.dart';
import '../models/sale.dart';
import '../models/saleitem.dart';
import '../models/sale_return.dart';
import '../models/stock_movement.dart';
import '../models/team_records.dart';
import '../models/userrole.dart';

/// Kinds of shop mutations replicated between devices by event sync.
/// Voids are events in their own right — records are never deleted.
enum ShopEventType {
  saleCreated,
  saleVoided,
  saleReturned,
  restockCreated,
  purchaseOrderCreated,
  purchaseOrderReceived,
  purchaseOrderCancelled,
  expenseCreated,
  expenseVoided,
  productUpserted,
  productDeleted,
  stockAdjusted,
  closingRecorded,
  countRecorded,
  handoverRecorded,
  returnRequestCreated,
  returnRequestDecided,
  messageCreated,
}

/// One journaled mutation. [payload] is a snapshot row map (the same JSON
/// shape `ShopSnapshot.toJson` produces), so events and snapshots can
/// never drift apart in format. Locally generated events carry no
/// deviceId until the sync service stamps its own when pushing.
class ShopEvent {
  final String eventId;
  final ShopEventType type;
  final String entityId;
  final Map<String, Object?> payload;
  final DateTime createdAt;
  final DateTime? serverCreatedAt;
  final String deviceId;

  const ShopEvent({
    required this.eventId,
    required this.type,
    required this.entityId,
    required this.payload,
    required this.createdAt,
    this.serverCreatedAt,
    this.deviceId = '',
  });

  /// Canonical timestamp used to resolve catalog edit order across devices:
  /// prefers server-assigned time when available so phone clock skew does not
  /// let older edits overwrite newer ones.
  DateTime get effectiveOrderTime => serverCreatedAt ?? createdAt;

  ShopEvent stamped(String device) => ShopEvent(
        eventId: eventId,
        type: type,
        entityId: entityId,
        payload: payload,
        createdAt: createdAt,
        serverCreatedAt: serverCreatedAt,
        deviceId: device,
      );

  Map<String, Object?> toJson() => {
        'eventId': eventId,
        'type': type.name,
        'entityId': entityId,
        'payload': payload,
        'createdAt': createdAt.toIso8601String(),
        if (serverCreatedAt != null)
          'serverCreatedAt': serverCreatedAt!.toIso8601String(),
        if (deviceId.isNotEmpty) 'deviceId': deviceId,
      };

  factory ShopEvent.fromJson(Map<String, dynamic> json) => ShopEvent(
        eventId: json['eventId'] as String,
        type: ShopEventType.values.byName(json['type'] as String),
        entityId: json['entityId'] as String,
        payload: Map<String, Object?>.from(json['payload'] as Map),
        createdAt: DateTime.parse(json['createdAt'] as String),
        serverCreatedAt: json['serverCreatedAt'] is String
            ? DateTime.tryParse(json['serverCreatedAt'] as String)
            : null,
        deviceId: json['deviceId'] as String? ?? '',
      );

  @override
  bool operator ==(Object other) =>
      other is ShopEvent && other.eventId == eventId;

  @override
  int get hashCode => eventId.hashCode;
}

// --- Row encoders (reuse the snapshot wire format) ---

Map<String, Object?> _singleRow(String key, ShopSnapshot snapshot) =>
    Map<String, Object?>.from((snapshot.toJson()[key] as List).single as Map);

Map<String, Object?> saleRow(Sale sale) => _singleRow(
      'sales',
      ShopSnapshot(products: const [], sales: [sale], restocks: const []),
    );

Map<String, Object?> productRow(Product product) => _singleRow(
      'products',
      ShopSnapshot(products: [product], sales: const [], restocks: const []),
    );

Map<String, Object?> restockRow(Restock restock) => _singleRow(
      'restocks',
      ShopSnapshot(products: const [], sales: const [], restocks: [restock]),
    );

Map<String, Object?> purchaseOrderRow(PurchaseOrder order) => _singleRow(
      'purchaseOrders',
      ShopSnapshot(
        products: const [],
        sales: const [],
        restocks: const [],
        purchaseOrders: [order],
      ),
    );

Map<String, Object?> handoverRow(HandoverRecord handover) => _singleRow(
      'handovers',
      ShopSnapshot(
        products: const [],
        sales: const [],
        restocks: const [],
        handovers: [handover],
      ),
    );

Map<String, Object?> returnRequestRow(ReturnRequest request) => _singleRow(
      'returnRequests',
      ShopSnapshot(
        products: const [],
        sales: const [],
        restocks: const [],
        returnRequests: [request],
      ),
    );

Map<String, Object?> messageRow(ShopMessage message) => _singleRow(
      'messages',
      ShopSnapshot(
        products: const [],
        sales: const [],
        restocks: const [],
        messages: [message],
      ),
    );

Map<String, Object?> expenseRow(Expense expense) => _singleRow(
      'expenses',
      ShopSnapshot(
          products: const [],
          sales: const [],
          restocks: const [],
          expenses: [expense]),
    );

Map<String, Object?> adjustmentRow(StockAdjustment adjustment) => _singleRow(
      'adjustments',
      ShopSnapshot(
          products: const [],
          sales: const [],
          restocks: const [],
          adjustments: [adjustment]),
    );

Map<String, Object?> closingRow(ClosingRecord closing) => _singleRow(
      'closings',
      ShopSnapshot(
          products: const [],
          sales: const [],
          restocks: const [],
          closings: [closing]),
    );

Map<String, Object?> countRow(StockCountRecord count) => _singleRow(
      'counts',
      ShopSnapshot(
          products: const [],
          sales: const [],
          restocks: const [],
          counts: [count]),
    );

// --- Row decoders (payload rows produced by the encoders above) ---

Sale saleFromRow(Map<String, Object?> row) => Sale(
      id: row['id'] as String,
      shopId: row['shopId'] as String,
      createdAt: DateTime.parse(row['date'] as String),
      paymentMethod: PaymentMethod.values.byName(row['payment'] as String),
      role: UserRole.values.byName(row['role'] as String),
      operatorId: row['operatorId'] as String?,
      operatorName: row['operatorName'] as String?,
      paymentReference: row['paymentReference'] as String?,
      cashReceived: row['cashReceived'] as int?,
      paymentConfirmed: row['paymentConfirmed'] as bool? ?? true,
      discountReason: row['discountReason'] as String?,
      voided: row['voided'] as bool,
      voidedAt: row['voidedAt'] == null
          ? null
          : DateTime.parse(row['voidedAt'] as String),
      voidReason: row['voidReason'] as String?,
      voidedById: row['voidedById'] as String?,
      voidedByName: row['voidedByName'] as String?,
      voidedByRole: row['voidedByRole'] == null
          ? null
          : UserRole.values.byName(row['voidedByRole'] as String),
      items: [
        for (final i in (row['items'] as List).cast<Map>())
          SaleItem(
            productId: i['productId'] as String,
            productName: i['name'] as String,
            quantity: i['quantity'] as int,
            buyingPriceAtSale: i['buy'] as int,
            sellingPriceAtSale: i['sell'] as int,
            discountAmount: i['discount'] as int? ?? 0,
          ),
      ],
    );

Map<String, Object?> saleReturnRow(SaleReturn saleReturn) => {
      'id': saleReturn.id,
      'saleId': saleReturn.saleId,
      'date': saleReturn.createdAt.toIso8601String(),
      'refundMethod': saleReturn.refundMethod.name,
      'reason': saleReturn.reason,
      'actorRole': saleReturn.actorRole.name,
      if (saleReturn.actorId != null) 'actorId': saleReturn.actorId,
      if (saleReturn.actorName != null) 'actorName': saleReturn.actorName,
      'items': [
        for (final item in saleReturn.items)
          {
            'productId': item.productId,
            'name': item.productName,
            'quantity': item.quantity,
            'refundAmount': item.refundAmount,
            'costAmount': item.costAmount,
            'restocked': item.restocked,
          }
      ],
    };

SaleReturn saleReturnFromRow(Map<String, Object?> row) => SaleReturn(
      id: row['id'] as String,
      saleId: row['saleId'] as String,
      createdAt: DateTime.parse(row['date'] as String),
      refundMethod: PaymentMethod.values.byName(row['refundMethod'] as String),
      reason: row['reason'] as String,
      actorRole: UserRole.values.byName(row['actorRole'] as String),
      actorId: row['actorId'] as String?,
      actorName: row['actorName'] as String?,
      items: [
        for (final item in (row['items'] as List).cast<Map>())
          SaleReturnItem(
            productId: item['productId'] as String,
            productName: item['name'] as String,
            quantity: item['quantity'] as int,
            refundAmount: item['refundAmount'] as int,
            costAmount: item['costAmount'] as int,
            restocked: item['restocked'] as bool,
          ),
      ],
    );

Product productFromRow(Map<String, Object?> row) => Product(
      id: row['id'] as String,
      name: row['name'] as String,
      buyingPrice: row['buy'] as int,
      sellingPrice: row['sell'] as int,
      quantity: row['quantity'] as int,
      lowStockThreshold: row['threshold'] as int,
      targetStockLevel: row['targetStockLevel'] as int?,
      sku: row['sku'] as String?,
      barcode: row['barcode'] as String?,
      category: row['category'] as String?,
      catalogUpdatedAt: row['catalogUpdatedAt'] == null
          ? null
          : DateTime.parse(row['catalogUpdatedAt'] as String),
    );

Restock restockFromRow(Map<String, Object?> row) => Restock(
      id: row['id'] as String,
      productId: row['productId'] as String,
      productName: row['name'] as String,
      quantity: row['quantity'] as int,
      buyingPrice: row['buy'] as int,
      createdAt: DateTime.parse(row['date'] as String),
      purchaseOrderId: row['purchaseOrderId'] as String?,
      actorRole: row['actorRole'] as String? ?? 'unknown',
    );

PurchaseOrder purchaseOrderFromRow(Map<String, Object?> row) => PurchaseOrder(
      id: row['id'] as String,
      productId: row['productId'] as String,
      productName: row['productName'] as String,
      supplier: row['supplier'] as String,
      quantity: row['quantity'] as int,
      receivedQuantity: row['receivedQuantity'] as int,
      buyingPrice: row['buyingPrice'] as int,
      createdAt: DateTime.parse(row['createdAt'] as String),
      expectedAt: row['expectedAt'] == null
          ? null
          : DateTime.parse(row['expectedAt'] as String),
      cancelled: row['cancelled'] == true,
      actorRole: row['actorRole'] as String? ?? 'unknown',
      note: row['note'] as String? ?? '',
    );

/// Parses one team-records row via the snapshot parser so events and
/// snapshots can never drift apart in format.
T _teamRecordFromRow<T>(
        String key, Map<String, Object?> row, T Function(ShopSnapshot) pick) =>
    pick(ShopSnapshot.fromJson({
      'version': ShopSnapshot.currentVersion,
      'products': const [],
      'sales': const [],
      'restocks': const [],
      'expenses': const [],
      'saleReturns': const [],
      key: [row],
    }));

HandoverRecord handoverFromRow(Map<String, Object?> row) =>
    _teamRecordFromRow('handovers', row, (s) => s.handovers.single);

ReturnRequest returnRequestFromRow(Map<String, Object?> row) =>
    _teamRecordFromRow('returnRequests', row, (s) => s.returnRequests.single);

ShopMessage messageFromRow(Map<String, Object?> row) =>
    _teamRecordFromRow('messages', row, (s) => s.messages.single);

Expense expenseFromRow(Map<String, Object?> row) => Expense(
      id: row['id'] as String,
      category: row['category'] as String,
      description: row['description'] as String,
      amount: row['amount'] as int,
      date: DateTime.parse(row['date'] as String),
      voided: row['voided'] as bool,
    );

StockAdjustment adjustmentFromRow(Map<String, Object?> row) => StockAdjustment(
      id: row['id'] as String,
      productId: row['productId'] as String,
      productName: row['name'] as String,
      delta: row['delta'] as int,
      reason: row['reason'] as String,
      date: DateTime.parse(row['date'] as String),
      isOpeningBalance:
          row['openingBalance'] == true || row['reason'] == 'Opening stock',
      actorRole: row['actorRole'] as String? ?? 'unknown',
    );

ClosingRecord closingFromRow(Map<String, Object?> row) => ClosingRecord(
      id: row['id'] as String,
      day: DateTime.parse(row['day'] as String),
      recordedAt: DateTime.parse(row['date'] as String),
      expectedCash: row['expectedCash'] as int,
      expectedMpesa: row['expectedMpesa'] as int,
      actualCash: row['actualCash'] as int,
      actualMpesa: row['actualMpesa'] as int,
    );

StockCountRecord countFromRow(Map<String, Object?> row) => StockCountRecord(
      id: row['id'] as String,
      date: DateTime.parse(row['date'] as String),
      lines: [
        for (final l in (row['lines'] as List).cast<Map>())
          CountLine(
            productId: l['productId'] as String,
            productName: l['name'] as String,
            expected: l['expected'] as int,
            actual: l['actual'] as int,
          ),
      ],
      actorRole: row['actorRole'] as String? ?? 'unknown',
    );
