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

Future<void> showSaleReceipt(
  BuildContext context,
  Sale sale, {
  VoidCallback? onNewSale,
  String? returnRequestLabel,
  VoidCallback? onRequestReturn,
}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SaleReceiptSheet(
        sale: sale,
        onNewSale: onNewSale,
        returnRequestLabel: returnRequestLabel,
        onRequestReturn: onRequestReturn,
      ),
    );

class SaleReceiptSheet extends StatelessWidget {
  final Sale sale;

  /// When shown right after checkout, offers a "New sale" next step
  /// that closes the receipt back to an empty POS.
  final VoidCallback? onNewSale;

  /// Return-request status for this sale, when any exists.
  final String? returnRequestLabel;

  /// Attendant-only: starts a return request for this sale.
  final VoidCallback? onRequestReturn;

  const SaleReceiptSheet({
    super.key,
    required this.sale,
    this.onNewSale,
    this.returnRequestLabel,
    this.onRequestReturn,
  });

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
              if (returnRequestLabel != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: DukenyiColors.surface,
                    border: Border.all(color: DukenyiColors.border),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(children: [
                    const Icon(Icons.assignment_return_outlined,
                        size: 18, color: DukenyiColors.primary),
                    const SizedBox(width: 8),
                    Expanded(child: Text(returnRequestLabel!)),
                  ]),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => shareText(
                  context,
                  receiptText,
                  subject: 'Sale receipt ${sale.reference}',
                  fallbackMessage:
                      'Receipt copied. Paste it into a message to share.',
                ),
                icon: const Icon(Icons.share_outlined),
                label: const Text('Share receipt'),
                style: FilledButton.styleFrom(
                  backgroundColor: DukenyiColors.primary,
                ),
              ),
              if (onNewSale != null) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    onNewSale!();
                  },
                  icon: const Icon(Icons.point_of_sale),
                  label: const Text('New sale'),
                ),
              ],
              if (onRequestReturn != null) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    onRequestReturn!();
                  },
                  icon: const Icon(Icons.assignment_return_outlined),
                  label: const Text('Request a return'),
                ),
              ],
              const SizedBox(height: 4),
              Center(
                child: TextButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: receiptText));
                    if (context.mounted) {
                      showSuccess(
                        context,
                        'Receipt copied. Paste it into a message to share.',
                      );
                    }
                  },
                  icon: const Icon(Icons.copy, size: 18),
                  label: const Text('Copy receipt to share'),
                ),
              ),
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
