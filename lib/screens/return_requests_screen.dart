import 'package:material_ui/material_ui.dart';

import '../models/sale.dart';
import '../models/saleitem.dart';
import '../models/team_records.dart';
import '../models/userrole.dart';
import '../repositories/shop_store.dart';
import '../theme/dukenyicolors.dart';
import '../widgets/common.dart';

/// Status line for a sale's return request, shown on receipts to the
/// attendant who asked. Null when no request exists for the sale.
String? returnRequestStatusLabel(ShopStore store, Sale sale) {
  final requests =
      store.returnRequests.where((r) => r.saleId == sale.id).toList();
  if (requests.isEmpty) return null;
  if (requests.any((r) => r.isPending)) {
    return 'Return requested — waiting for the owner';
  }
  final decided = requests.toList()
    ..sort((a, b) =>
        (b.decidedAt ?? b.createdAt).compareTo(a.decidedAt ?? a.createdAt));
  final latest = decided.first;
  if (latest.status == ReturnRequestStatus.rejected) {
    final note = latest.decisionNote;
    return 'Return request declined by the owner'
        '${note == null || note.isEmpty ? '' : ' — $note'}';
  }
  return 'Return recorded by the owner';
}

bool hasPendingReturnRequest(ShopStore store, String saleId) =>
    store.returnRequests.any((r) => r.saleId == saleId && r.isPending);

/// Refund for [request] against [sale], mirroring the store's
/// recordSaleReturn discount-share rounding exactly (display only —
/// approving recomputes authoritatively in the store).
int estimateReturnRefund(ShopStore store, Sale sale, ReturnRequest request) {
  final actual = request.resultingReturnId == null
      ? null
      : store.saleReturns
          .where((r) => r.id == request.resultingReturnId)
          .firstOrNull;
  if (actual != null) return actual.refundTotal;
  final previouslyReturned = <String, int>{};
  for (final old in store.saleReturns.where((r) => r.saleId == sale.id)) {
    for (final item in old.items) {
      previouslyReturned.update(
        item.productId,
        (quantity) => quantity + item.quantity,
        ifAbsent: () => item.quantity,
      );
    }
  }
  var total = 0;
  for (final item in request.items) {
    final sold = sale.items
        .where((line) => line.productId == item.productId)
        .firstOrNull;
    if (sold == null) continue;
    int discountFor(int units) =>
        (sold.discountAmount * units + sold.quantity ~/ 2) ~/ sold.quantity;
    final alreadyReturned = previouslyReturned[item.productId] ?? 0;
    final share = discountFor(alreadyReturned + item.quantity) -
        discountFor(alreadyReturned);
    total += item.quantity * sold.sellingPriceAtSale - share;
  }
  return total;
}

Future<void> showReturnRequestSheet(
  BuildContext context,
  ShopStore store,
  Sale sale, {
  String? requestedById,
  String? requestedByName,
}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ReturnRequestSheet(
        store: store,
        sale: sale,
        requestedById: requestedById,
        requestedByName: requestedByName,
      ),
    );

/// Attendant sheet for requesting a return on one of their sales.
/// Quantities are capped at sold-minus-already-returned; the owner
/// decides, and only approval refunds/restocks anything.
class _ReturnRequestSheet extends StatefulWidget {
  final ShopStore store;
  final Sale sale;
  final String? requestedById;
  final String? requestedByName;
  const _ReturnRequestSheet({
    required this.store,
    required this.sale,
    this.requestedById,
    this.requestedByName,
  });

  @override
  State<_ReturnRequestSheet> createState() => _ReturnRequestSheetState();
}

class _ReturnRequestSheetState extends State<_ReturnRequestSheet> {
  final _reasonController = TextEditingController();
  late PaymentMethod _refundMethod;
  final Map<String, int> _quantities = {};
  final Map<String, bool> _restock = {};
  String? _error;
  bool _busy = false;

  int _alreadyReturned(String productId) {
    var total = 0;
    for (final saleReturn
        in widget.store.saleReturns.where((r) => r.saleId == widget.sale.id)) {
      for (final item in saleReturn.items) {
        if (item.productId == productId) total += item.quantity;
      }
    }
    return total;
  }

  int _maxReturnable(SaleItem item) =>
      item.quantity - _alreadyReturned(item.productId);

  @override
  void initState() {
    super.initState();
    _refundMethod = widget.sale.paymentMethod;
    for (final item in widget.sale.items) {
      _quantities[item.productId] = 0;
      _restock[item.productId] = true;
    }
  }

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final selected = {
      for (final entry in _quantities.entries)
        if (entry.value > 0) entry.key: entry.value,
    };
    if (selected.isEmpty) {
      setState(() => _error = 'Choose at least one item to return.');
      return;
    }
    if (_reasonController.text.trim().isEmpty) {
      setState(() => _error = 'Enter a reason for the return.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      widget.store.createReturnRequest(
        widget.sale.id,
        selected,
        restockByProduct: _restock,
        reason: _reasonController.text,
        refundMethod: _refundMethod,
        requestedById: widget.requestedById,
        requestedByName: widget.requestedByName,
      );
    } on ArgumentError catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message.toString();
        });
      }
      return;
    }
    final saved = await persistChanges(context, widget.store,
        successMessage: 'Return requested. The shop owner will review it.');
    if (!mounted) return;
    if (saved) {
      Navigator.pop(context, true);
    } else {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final sale = widget.sale;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .9,
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
              20, 12, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Expanded(
                  child:
                      Text('Request a return', style: textTheme.headlineSmall),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: _busy ? null : () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ]),
              Text(
                'Sale #${sale.reference} · ${dateLabel(sale.createdAt)}',
                style: textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final item in sale.items)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(item.productName,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w600)),
                                    Text(
                                      'Sold ${item.quantity}'
                                      '${_alreadyReturned(item.productId) > 0 ? ' · Returned ${_alreadyReturned(item.productId)}' : ''}',
                                      style: textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                              QuantityStepper(
                                quantity: _quantities[item.productId] ?? 0,
                                minus: !_busy &&
                                        (_quantities[item.productId] ?? 0) > 0
                                    ? () => setState(() {
                                          _quantities[item.productId] =
                                              (_quantities[item.productId] ??
                                                      0) -
                                                  1;
                                          _error = null;
                                        })
                                    : null,
                                plus: !_busy &&
                                        (_quantities[item.productId] ?? 0) <
                                            _maxReturnable(item)
                                    ? () => setState(() {
                                          _quantities[item.productId] =
                                              (_quantities[item.productId] ??
                                                      0) +
                                                  1;
                                          _error = null;
                                        })
                                    : null,
                              ),
                            ]),
                            if ((_quantities[item.productId] ?? 0) > 0)
                              CheckboxListTile(
                                value: _restock[item.productId] ?? true,
                                onChanged: _busy
                                    ? null
                                    : (value) => setState(() =>
                                        _restock[item.productId] =
                                            value ?? true),
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                controlAffinity:
                                    ListTileControlAffinity.leading,
                                title: const Text(
                                    'Put back in stock (not if damaged)'),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _reasonController,
                enabled: !_busy,
                maxLength: 200,
                maxLines: 2,
                onChanged: (_) => setState(() => _error = null),
                decoration: const InputDecoration(
                  labelText: 'Reason (required)',
                  hintText: 'e.g. Customer changed mind, item damaged',
                  counterText: '',
                ),
              ),
              const SizedBox(height: 8),
              SegmentedButton<PaymentMethod>(
                segments: [
                  for (final method in PaymentMethod.values)
                    ButtonSegment(value: method, label: Text(method.label)),
                ],
                selected: {_refundMethod},
                onSelectionChanged: _busy
                    ? null
                    : (value) => setState(() {
                          _refundMethod = value.first;
                          _error = null;
                        }),
              ),
              const SizedBox(height: 4),
              Text(
                'Refund method',
                style: textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!,
                    style: const TextStyle(color: DukenyiColors.error)),
              ],
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _busy ? null : _submit,
                child: Text(_busy ? 'Sending…' : 'Send request'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Owner decision inbox for attendant return requests: pending ones
/// first, then decided. Approving records the actual sale return
/// (refund + restock) with the owner as actor.
class ReturnRequestsScreen extends StatelessWidget {
  final ShopStore store;
  final String? decidedById;
  final String? decidedByName;
  const ReturnRequestsScreen({
    super.key,
    required this.store,
    this.decidedById,
    this.decidedByName,
  });

  Future<void> _approve(BuildContext context, ReturnRequest request) async {
    final sale = store.sales.where((s) => s.id == request.saleId).firstOrNull;
    if (sale == null) {
      showMessage(context, 'This sale is no longer available.');
      return;
    }
    final refund = estimateReturnRefund(store, sale, request);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Approve return?'),
        content: Text(
          'Refund ${money(refund)} by ${request.refundMethod.label} '
          'for sale #${request.saleReference}?\n\n'
          '${request.items.map((i) => '${i.quantity}× ${i.productName}${i.restocked ? '' : ' (not restocked)'}').join('\n')}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Approve return'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      store.decideReturnRequest(
        request.id,
        approve: true,
        actorId: decidedById,
        actorName: decidedByName,
      );
    } on ArgumentError catch (e) {
      if (context.mounted) showMessage(context, e.message.toString());
      return;
    }
    await persistChanges(context, store,
        successMessage: 'Return approved and refund recorded.');
  }

  Future<void> _decline(BuildContext context, ReturnRequest request) async {
    final noteController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Decline return request?'),
        content: TextField(
          controller: noteController,
          maxLength: 200,
          maxLines: 2,
          decoration: const InputDecoration(
            labelText: 'Note for the attendant (optional)',
            counterText: '',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Decline'),
          ),
        ],
      ),
    );
    final note = noteController.text;
    noteController.dispose();
    if (confirmed != true || !context.mounted) return;
    try {
      store.decideReturnRequest(
        request.id,
        approve: false,
        decisionNote: note,
        actorId: decidedById,
        actorName: decidedByName,
      );
    } on ArgumentError catch (e) {
      if (context.mounted) showMessage(context, e.message.toString());
      return;
    }
    await persistChanges(context, store,
        successMessage: 'Return request declined.');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Return requests')),
        body: ListenableBuilder(
          listenable: store,
          builder: (context, _) {
            final requests = store.returnRequests.toList()
              ..sort((a, b) {
                if (a.isPending != b.isPending) return a.isPending ? -1 : 1;
                return b.createdAt.compareTo(a.createdAt);
              });
            if (requests.isEmpty) {
              return const EmptyState(
                  'No return requests yet. Attendant return requests will appear here.');
            }
            final salesById = {for (final s in store.sales) s.id: s};
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                for (final request in requests)
                  _requestCard(context, request, salesById[request.saleId]),
              ],
            );
          },
        ),
      );

  Widget _requestCard(BuildContext context, ReturnRequest request, Sale? sale) {
    final textTheme = Theme.of(context).textTheme;
    final (statusLabel, statusColor) = switch (request.status) {
      ReturnRequestStatus.pending => ('Waiting for you', DukenyiColors.accent),
      ReturnRequestStatus.approved => ('Approved', DukenyiColors.success),
      ReturnRequestStatus.rejected => ('Declined', DukenyiColors.error),
    };
    return ShopCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(
              child: Text(
                'Sale #${request.saleReference}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            BadgeLabel(statusLabel, color: statusColor),
          ]),
          const SizedBox(height: 8),
          for (final item in request.items)
            Text(
              '${item.quantity}× ${item.productName}'
              '${item.restocked ? '' : ' · not restocked'}',
            ),
          const SizedBox(height: 6),
          Text('Reason: ${request.reason}', style: textTheme.bodySmall),
          Text(
            'Refund: ${request.refundMethod.label}'
            '${sale == null ? '' : ' · ${money(estimateReturnRefund(store, sale, request))}'}',
            style: textTheme.bodySmall,
          ),
          Text(
            'Requested by ${request.requestedByName ?? 'Attendant'} · ${dateLabel(request.createdAt)}',
            style: textTheme.bodySmall,
          ),
          if (request.status != ReturnRequestStatus.pending)
            Text(
              '${request.status == ReturnRequestStatus.approved ? 'Approved' : 'Declined'}'
              ' by ${request.decidedByName ?? 'Owner'}'
              '${request.decidedAt == null ? '' : ' · ${dateLabel(request.decidedAt!)}'}'
              '${request.decisionNote == null || request.decisionNote!.isEmpty ? '' : ' · “${request.decisionNote}”'}',
              style: textTheme.bodySmall,
            ),
          if (request.isPending) ...[
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _decline(context, request),
                  child: const Text('Decline'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed:
                      sale == null ? null : () => _approve(context, request),
                  child: const Text('Approve return'),
                ),
              ),
            ]),
          ],
        ],
      ),
    );
  }
}
