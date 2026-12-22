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
    'date,sale_id,payment_method,role,status,product_id,product_name,quantity,buying_price,selling_price,line_total',
  ];
  final sales = [...snapshot.sales]
    ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  for (final sale in sales) {
    for (final item in sale.items) {
      lines.add([
        sale.createdAt.toIso8601String(),
        sale.id,
        sale.paymentMethod.name,
        sale.role.name,
        sale.voided ? 'voided' : 'sold',
        item.productId,
        item.productName,
        item.quantity,
        item.buyingPriceAtSale,
        item.sellingPriceAtSale,
        item.total,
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
