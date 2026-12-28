import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../models/product.dart';
import '../models/purchase_order.dart';
import '../repositories/shop_store.dart';
import '../theme/dukenyicolors.dart';
import '../widgets/common.dart';

class RestockForm extends StatefulWidget {
  final ShopStore store;
  final Product product;
  const RestockForm({super.key, required this.store, required this.product});

  @override
  State<RestockForm> createState() => _RestockFormState();
}

class _RestockFormState extends State<RestockForm> {
  final quantity = TextEditingController();
  late final price =
      TextEditingController(text: '${widget.product.buyingPrice}');

  @override
  void dispose() {
    quantity.dispose();
    price.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = int.tryParse(quantity.text) ?? 0;
    final cost = int.tryParse(price.text);
    final current = widget.store.products
        .firstWhere((p) => p.id == widget.product.id)
        .quantity;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        20,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Restock ${widget.product.name}',
                style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 16),
            for (final field in [
              (quantity, 'Quantity brought in'),
              (price, 'Buying price per unit (KSh)'),
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TextField(
                  controller: field.$1,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(labelText: field.$2),
                ),
              ),
            ShopCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Stock preview',
                      style: Theme.of(context).textTheme.titleMedium),
                  Text('$current → ${current + q} units'),
                  Text('Restock cost  ${money(q * (cost ?? 0))}'),
                  if (cost != null && current + q > 0)
                    Text(
                      'New weighted-average cost  ${money(((widget.product.buyingPrice * current + cost * q) / (current + q)).round())}',
                    ),
                ],
              ),
            ),
            FilledButton(
              onPressed: q <= 0 || cost == null
                  ? null
                  : () {
                      widget.store.recordRestock(widget.product.id, q, cost);
                      Navigator.pop(context, true);
                    },
              child: const Text('Save restock'),
            ),
          ],
        ),
      ),
    );
  }
}

class RestockHistory extends StatelessWidget {
  final ShopStore store;
  const RestockHistory({super.key, required this.store});

  @override
  Widget build(BuildContext context) => SafeArea(
        child: FractionallySizedBox(
          heightFactor: .7,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text('Recent restocks',
                  style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 12),
              if (store.restocks.isEmpty) const EmptyState('No restocks yet'),
              for (final r in store.restocks)
                ShopCard(
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(r.productName),
                    subtitle: Text(
                      '${r.quantity} units · ${r.actorRole} · ${dateLabel(r.createdAt)}'
                      '${r.purchaseOrderId == null ? '' : ' · order ${r.purchaseOrderId}'}',
                    ),
                    trailing: Text(money(r.cost)),
                  ),
                ),
            ],
          ),
        ),
      );
}

class PurchaseOrdersScreen extends StatefulWidget {
  final ShopStore store;
  const PurchaseOrdersScreen({super.key, required this.store});

  @override
  State<PurchaseOrdersScreen> createState() => _PurchaseOrdersScreenState();
}

class _PurchaseOrdersScreenState extends State<PurchaseOrdersScreen> {
  Future<void> _cancel(PurchaseOrder order) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cancel outstanding order?'),
        content: Text(
          'Cancel the remaining ${order.outstandingQuantity} units from ${order.supplier}?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep order'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Cancel order'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      widget.store.cancelPurchaseOrder(order.id);
      await persistChanges(context, widget.store,
          successMessage: 'Purchase order cancelled.');
    } on ArgumentError catch (error) {
      if (mounted) showMessage(context, error.message.toString());
    }
  }

  Future<void> _receive(PurchaseOrder order) async {
    final quantity = TextEditingController(
      text: '${order.outstandingQuantity > 0 ? order.outstandingQuantity : 0}',
    );
    final price = TextEditingController(text: '${order.buyingPrice}');
    // Dispose only after the dialog route has finished leaving the
    // tree (see stock_screen edit()): the popped future completes
    // before the exit animation, while the fields are still mounted.
    ModalRoute<dynamic>? dialogRoute;
    final values = await showDialog<(int, int)>(
      context: context,
      builder: (context) => Builder(
        builder: (dialogContext) {
          dialogRoute ??= ModalRoute.of(dialogContext);
          return AlertDialog(
            title: Text('Receive ${order.productName}'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Outstanding: ${order.outstandingQuantity} units'),
                TextField(
                  controller: quantity,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration:
                      const InputDecoration(labelText: 'Quantity received'),
                ),
                TextField(
                  controller: price,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(
                    labelText: 'Actual buying price per unit (KSh)',
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  final q = int.tryParse(quantity.text);
                  final cost = int.tryParse(price.text);
                  if (q == null ||
                      cost == null ||
                      q <= 0 ||
                      q > order.outstandingQuantity) {
                    showMessage(
                        context, 'Enter a valid quantity and unit cost.');
                    return;
                  }
                  Navigator.pop(context, (q, cost));
                },
                child: const Text('Receive stock'),
              ),
            ],
          );
        },
      ),
    );
    await dialogRoute?.completed;
    quantity.dispose();
    price.dispose();
    if (values == null || !mounted) return;
    try {
      widget.store.receivePurchaseOrder(order.id, values.$1, values.$2);
      await persistChanges(context, widget.store,
          successMessage: 'Receipt saved.');
    } on ArgumentError catch (error) {
      if (mounted) showMessage(context, error.message.toString());
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Purchase orders')),
        body: ListenableBuilder(
          listenable: widget.store,
          builder: (context, _) {
            final orders = widget.store.purchaseOrders;
            if (orders.isEmpty) {
              return const EmptyState('No purchase orders yet.');
            }
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                for (final order in orders)
                  ShopCard(
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(order.productName),
                      subtitle: Text(
                        '${order.actorRole == 'attendant' ? 'Requested by attendant · ' : ''}'
                        '${order.supplier} · ${order.receivedQuantity}/${order.quantity} received'
                        '${order.expectedAt == null ? '' : ' · due ${dateLabel(order.expectedAt!)}'}'
                        '${order.note.isEmpty ? '' : ' · “${order.note}”'}',
                      ),
                      trailing: order.isOverReceived
                          ? const Text(
                              'Over-received',
                              style: TextStyle(color: DukenyiColors.error),
                            )
                          : order.cancelled
                              ? const Text('Cancelled')
                              : order.isOpen
                                  // Side by side, not stacked: two
                                  // minimum-height buttons in a Column
                                  // overflow the tile height allotted
                                  // by the title/subtitle.
                                  ? Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        TextButton(
                                          onPressed: () => _receive(order),
                                          child: const Text('Receive'),
                                        ),
                                        TextButton(
                                          onPressed: () => _cancel(order),
                                          child: const Text('Cancel'),
                                        ),
                                      ],
                                    )
                                  : const Text('Complete'),
                    ),
                  ),
              ],
            );
          },
        ),
      );
}
