import '../data/shop_snapshot.dart';
import '../models/daily_tools.dart';
import '../models/expense.dart';
import '../models/product.dart';
import '../models/restock.dart';
import '../models/sale.dart';
import '../models/saleitem.dart';
import '../models/stock_movement.dart';
import '../models/userrole.dart';

/// Kinds of shop mutations replicated between devices by event sync.
/// Voids are events in their own right — records are never deleted.
enum ShopEventType {
  saleCreated,
  saleVoided,
  restockCreated,
  expenseCreated,
  expenseVoided,
  productUpserted,
  stockAdjusted,
  closingRecorded,
  countRecorded,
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
  final String deviceId;

  const ShopEvent({
    required this.eventId,
    required this.type,
    required this.entityId,
    required this.payload,
    required this.createdAt,
    this.deviceId = '',
  });

  ShopEvent stamped(String device) => ShopEvent(
        eventId: eventId,
        type: type,
        entityId: entityId,
        payload: payload,
        createdAt: createdAt,
        deviceId: device,
      );

  Map<String, Object?> toJson() => {
        'eventId': eventId,
        'type': type.name,
        'entityId': entityId,
        'payload': payload,
        'createdAt': createdAt.toIso8601String(),
        if (deviceId.isNotEmpty) 'deviceId': deviceId,
      };

  factory ShopEvent.fromJson(Map<String, dynamic> json) => ShopEvent(
        eventId: json['eventId'] as String,
        type: ShopEventType.values.byName(json['type'] as String),
        entityId: json['entityId'] as String,
        payload: Map<String, Object?>.from(json['payload'] as Map),
        createdAt: DateTime.parse(json['createdAt'] as String),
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
      voided: row['voided'] as bool,
      voidedAt: row['voidedAt'] == null
          ? null
          : DateTime.parse(row['voidedAt'] as String),
      items: [
        for (final i in (row['items'] as List).cast<Map>())
          SaleItem(
            productId: i['productId'] as String,
            productName: i['name'] as String,
            quantity: i['quantity'] as int,
            buyingPriceAtSale: i['buy'] as int,
            sellingPriceAtSale: i['sell'] as int,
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
    );

Restock restockFromRow(Map<String, Object?> row) => Restock(
      id: row['id'] as String,
      productId: row['productId'] as String,
      productName: row['name'] as String,
      quantity: row['quantity'] as int,
      buyingPrice: row['buy'] as int,
      createdAt: DateTime.parse(row['date'] as String),
    );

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
    );
