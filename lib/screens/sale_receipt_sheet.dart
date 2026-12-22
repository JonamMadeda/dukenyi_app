import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/sale.dart';
import '../models/userrole.dart';
import '../theme/dukenyicolors.dart';
import '../widgets/common.dart';

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _receiptDate(DateTime date) =>
    '${date.day} ${_months[date.month - 1]} ${date.year}';
String _receiptTime(DateTime date) =>
    '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';

Future<void> showSaleReceipt(BuildContext context, Sale sale) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SaleReceiptSheet(sale: sale),
    );

class SaleReceiptSheet extends StatelessWidget {
  final Sale sale;
  const SaleReceiptSheet({super.key, required this.sale});

  String get receiptText {
    final lines = <String>[
      'DUKENYI - SALE RECEIPT',
      'Sale ${sale.reference}',
      '${_receiptDate(sale.createdAt.toLocal())} ${_receiptTime(sale.createdAt.toLocal())}',
      'Payment: ${sale.paymentMethod.label}',
      if (sale.paymentReference != null)
        'M-Pesa reference: ${sale.paymentReference}',
      if (sale.cashReceived != null)
        'Cash received: ${money(sale.cashReceived!)}',
      if (sale.changeDue != null) 'Change: ${money(sale.changeDue!)}',
      if (sale.discountReason != null)
        'Discount reason: ${sale.discountReason}',
      '',
      for (final item in sale.items)
        '${item.productName}  ${item.quantity} x ${money(item.sellingPriceAtSale)}  ${money(item.total)}',
      'Subtotal: ${money(sale.grossTotal)}',
      if (sale.discountAmount > 0) 'Discount: -${money(sale.discountAmount)}',
      'TOTAL: ${money(sale.total)}',
      if (sale.operatorName != null) 'Served by: ${sale.operatorName}',
      'Thank you.',
    ];
    return lines.join('\n');
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .9,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(20),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Sale receipt',
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close receipt',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              Text(
                'Sale ${sale.reference} · ${_receiptDate(sale.createdAt.toLocal())} ${_receiptTime(sale.createdAt.toLocal())}',
              ),
              const SizedBox(height: 12),
              for (final item in sale.items)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(item.productName),
                  subtitle: Text(
                    '${item.quantity} × ${money(item.sellingPriceAtSale)}'
                    '${item.discountAmount > 0 ? ' · discount ${money(item.discountAmount)}' : ''}',
                  ),
                  trailing: Text(
                    money(item.total),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              const Divider(),
              _ReceiptLine(label: 'Subtotal', amount: sale.grossTotal),
              if (sale.discountAmount > 0)
                _ReceiptLine(
                  label: 'Discount',
                  amount: -sale.discountAmount,
                ),
              _ReceiptLine(
                label: 'Total',
                amount: sale.total,
                bold: true,
              ),
              const SizedBox(height: 8),
              Text('Payment · ${sale.paymentMethod.label}'),
              if (sale.paymentReference != null)
                Text('M-Pesa reference · ${sale.paymentReference}'),
              if (sale.cashReceived != null)
                Text('Cash received · ${money(sale.cashReceived!)}'),
              if (sale.changeDue != null)
                Text('Change · ${money(sale.changeDue!)}'),
              if (sale.discountReason != null)
                Text('Discount reason · ${sale.discountReason}'),
              Text('Served by · ${sale.operatorName ?? sale.role.name}'),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: receiptText));
                  if (context.mounted) {
                    showMessage(
                      context,
                      'Receipt copied. Paste it into a message to share.',
                    );
                  }
                },
                icon: const Icon(Icons.copy),
                label: const Text('Copy receipt to share'),
                style: FilledButton.styleFrom(
                  backgroundColor: DukenyiColors.primary,
                ),
              ),
              const SizedBox(height: 8),
              const Center(child: Text('Thank you for shopping with us.')),
            ],
          ),
        ),
      );
}

class _ReceiptLine extends StatelessWidget {
  final String label;
  final int amount;
  final bool bold;
  const _ReceiptLine({
    required this.label,
    required this.amount,
    this.bold = false,
  });

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontWeight: bold ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ),
            Text(
              money(amount),
              style: TextStyle(
                fontWeight: bold ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ],
        ),
      );
}
