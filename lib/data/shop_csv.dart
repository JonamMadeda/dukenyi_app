import 'shop_snapshot.dart';

String _cell(Object? value) {
  final text = '$value';
  if (text.contains(',') || text.contains('"') || text.contains('\n')) {
    return '"${text.replaceAll('"', '""')}"';
  }
  return text;
}

/// Human-readable sales ledger (one row per sale line) that an owner,
/// accountant, or tax tool can open in a spreadsheet long after the app
/// is gone. Voided sales are included and marked, never hidden.
String salesLedgerCsv(ShopSnapshot snapshot) {
  final lines = <String>[
    'date,sale_id,operator_id,operator_name,payment_method,payment_reference,role,status,voided_at,void_reason,voided_by_id,product_id,product_name,quantity,buying_price,selling_price,gross_line_total,line_discount,line_total,cash_received,change_due,payment_confirmed,discount_reason',
  ];
  final sales = [...snapshot.sales]
    ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  for (final sale in sales) {
    for (final item in sale.items) {
      lines.add([
        sale.createdAt.toIso8601String(),
        sale.id,
        sale.operatorId ?? '',
        sale.operatorName ?? '',
        sale.paymentMethod.name,
        sale.paymentReference ?? '',
        sale.role.name,
        sale.voided ? 'voided' : 'sold',
        sale.voidedAt?.toIso8601String() ?? '',
        sale.voidReason ?? '',
        sale.voidedById ?? '',
        item.productId,
        item.productName,
        item.quantity,
        item.buyingPriceAtSale,
        item.sellingPriceAtSale,
        item.grossTotal,
        item.discountAmount,
        item.total,
        sale.cashReceived ?? '',
        sale.changeDue ?? '',
        sale.paymentConfirmed,
        sale.discountReason ?? '',
      ].map(_cell).join(','));
    }
  }
  return '${lines.join('\n')}\n';
}

String saleReturnsCsv(ShopSnapshot snapshot) {
  final lines = <String>[
    'date,return_id,sale_id,refund_method,reason,actor_id,actor_name,actor_role,product_id,product_name,quantity,refund_amount,cost_amount,restocked',
  ];
  final returns = [...snapshot.saleReturns]
    ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  for (final saleReturn in returns) {
    for (final item in saleReturn.items) {
      lines.add([
        saleReturn.createdAt.toIso8601String(),
        saleReturn.id,
        saleReturn.saleId,
        saleReturn.refundMethod.name,
        saleReturn.reason,
        saleReturn.actorId ?? '',
        saleReturn.actorName ?? '',
        saleReturn.actorRole.name,
        item.productId,
        item.productName,
        item.quantity,
        item.refundAmount,
        item.costAmount,
        item.restocked,
      ].map(_cell).join(','));
    }
  }
  return '${lines.join('\n')}\n';
}

/// Expenses ledger, same purpose as [salesLedgerCsv].
String expensesCsv(ShopSnapshot snapshot) {
  final lines = <String>['date,expense_id,category,description,amount,status'];
  final expenses = [...snapshot.expenses]
    ..sort((a, b) => a.date.compareTo(b.date));
  for (final e in expenses) {
    lines.add([
      e.date.toIso8601String(),
      e.id,
      e.category,
      e.description,
      e.amount,
      e.voided ? 'voided' : 'recorded',
    ].map(_cell).join(','));
  }
  return '${lines.join('\n')}\n';
}

Map<String, String> shopDataCsvFiles(ShopSnapshot snapshot) => {
      'products.csv': _tableCsv(
        [
          'product_id',
          'name',
          'buying_price',
          'selling_price',
          'quantity',
          'low_stock_threshold',
          'target_stock_level',
          'sku',
          'barcode',
          'category',
        ],
        snapshot.products.map((product) => [
              product.id,
              product.name,
              product.buyingPrice,
              product.sellingPrice,
              product.quantity,
              product.lowStockThreshold,
              product.reorderTarget,
              product.sku ?? '',
              product.barcode ?? '',
              product.category ?? '',
            ]),
      ),
      'sales.csv': salesLedgerCsv(snapshot),
      'sale_returns.csv': saleReturnsCsv(snapshot),
      'restocks.csv': _tableCsv(
        [
          'restock_id',
          'product_id',
          'product_name',
          'quantity',
          'buying_price',
          'actor_role',
          'total_cost',
          'date',
        ],
        snapshot.restocks.map((restock) => [
              restock.id,
              restock.productId,
              restock.productName,
              restock.quantity,
              restock.buyingPrice,
              restock.actorRole,
              restock.cost,
              restock.createdAt.toIso8601String(),
            ]),
      ),
      'purchase_orders.csv': _tableCsv(
        [
          'purchase_order_id',
          'product_id',
          'product_name',
          'supplier',
          'quantity',
          'received_quantity',
          'outstanding_quantity',
          'buying_price',
          'created_by_role',
          'created_at',
          'expected_at',
        ],
        snapshot.purchaseOrders.map((order) => [
              order.id,
              order.productId,
              order.productName,
              order.supplier,
              order.quantity,
              order.receivedQuantity,
              order.outstandingQuantity,
              order.buyingPrice,
              order.actorRole,
              order.createdAt.toIso8601String(),
              order.expectedAt?.toIso8601String() ?? '',
            ]),
      ),
      'expenses.csv': expensesCsv(snapshot),
      'stock_adjustments.csv': _tableCsv(
        [
          'adjustment_id',
          'product_id',
          'product_name',
          'delta',
          'reason',
          'opening_balance',
          'actor_role',
          'date',
        ],
        snapshot.adjustments.map((adjustment) => [
              adjustment.id,
              adjustment.productId,
              adjustment.productName,
              adjustment.delta,
              adjustment.reason,
              adjustment.isOpeningBalance,
              adjustment.actorRole,
              adjustment.date.toIso8601String(),
            ]),
      ),
      'daily_closings.csv': _tableCsv(
        [
          'closing_id',
          'day',
          'recorded_at',
          'expected_cash',
          'expected_mpesa',
          'actual_cash',
          'actual_mpesa',
          'cash_difference',
          'mpesa_difference',
        ],
        snapshot.closings.map((closing) => [
              closing.id,
              closing.day.toIso8601String(),
              closing.recordedAt.toIso8601String(),
              closing.expectedCash,
              closing.expectedMpesa,
              closing.actualCash,
              closing.actualMpesa,
              closing.cashDifference,
              closing.mpesaDifference,
            ]),
      ),
      'stock_counts.csv': _tableCsv(
        [
          'stock_count_id',
          'counted_at',
          'product_id',
          'product_name',
          'expected',
          'actual',
          'difference',
        ],
        snapshot.counts.expand(
          (count) => count.lines.map((line) => [
                count.id,
                count.date.toIso8601String(),
                line.productId,
                line.productName,
                line.expected,
                line.actual,
                line.difference,
              ]),
        ),
      ),
    };

String _tableCsv(List<String> headers, Iterable<List<Object?>> rows) => '${[
      headers.map(_cell).join(','),
      ...rows.map((row) => row.map(_cell).join(',')),
    ].join('\n')}\n';
