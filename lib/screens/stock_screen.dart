import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../models/product.dart';
import '../models/userrole.dart';
import '../repositories/shop_store.dart';
import '../theme/dukenyicolors.dart';
import '../widgets/common.dart';
import 'restock_screen.dart';
import 'stock_movements_sheet.dart';

class StockScreen extends StatefulWidget {
  final ShopStore store;
  final UserRole role;
  const StockScreen({super.key, required this.store, required this.role});
  @override
  State<StockScreen> createState() => _StockScreenState();
}

class _StockScreenState extends State<StockScreen> {
  String query = '';
  bool lowOnly = false;
  bool outOnly = false;
  Future<void> edit([Product? product]) async {
    var saved = false;
    final name = TextEditingController(text: product?.name ?? '');
    final buy = TextEditingController(text: '${product?.buyingPrice ?? 0}');
    final sell = TextEditingController(text: '${product?.sellingPrice ?? 0}');
    final qty = TextEditingController(text: '${product?.quantity ?? 0}');
    final threshold = TextEditingController(
      text: '${product?.lowStockThreshold ?? 5}',
    );
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: DukenyiColors.surface,
      builder: (context) => Padding(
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
              Text(
                product == null ? 'Add product' : 'Edit product',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 16),
              TextField(
                controller: name,
                decoration: const InputDecoration(labelText: 'Product name'),
              ),
              for (final field in [
                (buy, 'Buying price (KSh)'),
                (sell, 'Selling price (KSh)'),
                (qty, 'Current quantity'),
                (threshold, 'Low-stock threshold'),
              ])
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: TextField(
                    controller: field.$1,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(labelText: field.$2),
                  ),
                ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () {
                  final values = [
                    buy,
                    sell,
                    qty,
                    threshold,
                  ].map((c) => int.tryParse(c.text)).toList();
                  if (name.text.trim().isEmpty ||
                      values.any((v) => v == null)) {
                    showMessage(context, 'Complete all product fields.');
                    return;
                  }
                  widget.store.saveProduct(
                    Product(
                      id: product?.id ?? widget.store.newId(),
                      name: name.text.trim(),
                      buyingPrice: values[0]!,
                      sellingPrice: values[1]!,
                      quantity: values[2]!,
                      lowStockThreshold: values[3]!,
                    ),
                  );
                  saved = true;
                  Navigator.pop(context);
                },
                child: const Text('Save product'),
              ),
            ],
          ),
        ),
      ),
    );
    name.dispose();
    buy.dispose();
    sell.dispose();
    qty.dispose();
    threshold.dispose();
    if (saved && mounted) await persistChanges(context, widget.store);
  }

  Future<void> restock(Product product) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => RestockForm(store: widget.store, product: product),
    );
    if (saved == true && mounted) {
      final persisted = await persistChanges(context, widget.store);
      if (persisted && mounted) showMessage(context, 'Restock saved.');
    }
  }

  Future<void> showRestockHistory() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => RestockHistory(store: widget.store),
    );
  }

  Future<void> adjust(Product p) async {
    var saved = false;
    var reason = 'Stock count';
    final controller = TextEditingController(text: '${p.quantity}');
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
                title: Text('Adjust ${p.name}'),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: controller,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(
                          labelText: 'Actual stock quantity'),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: reason,
                      decoration: const InputDecoration(labelText: 'Reason'),
                      items: [
                        for (final r in [
                          'Stock count',
                          'Damaged',
                          'Expired',
                          'Lost',
                          'Other'
                        ])
                          DropdownMenuItem(value: r, child: Text(r)),
                      ],
                      onChanged: (v) => update(() => reason = v!),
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
                      final value = int.tryParse(controller.text);
                      if (value == null) return;
                      widget.store.adjustStock(p.id, value, reason: reason);
                      saved = true;
                      Navigator.pop(context);
                    },
                    child: const Text('Save adjustment'),
                  ),
                ],
              )),
    );
    controller.dispose();
    if (saved && mounted) await persistChanges(context, widget.store);
  }

  @override
  Widget build(BuildContext context) {
    final products = widget.store.products
        .where((p) => p.name.toLowerCase().contains(query.toLowerCase()))
        .where(
            (p) => (!lowOnly || p.isLowStock) && (!outOnly || p.quantity == 0))
        .toList();
    return Scaffold(
      floatingActionButton: widget.role == UserRole.owner
          ? FloatingActionButton(
              tooltip: 'Add product',
              onPressed: () => edit(),
              child: const Icon(Icons.add),
            )
          : null,
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Column(
          children: [
            SearchField(onChanged: (v) => setState(() => query = v)),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  ChoiceChip(
                    label: const Text('All products'),
                    selected: !lowOnly && !outOnly,
                    onSelected: (_) => setState(() {
                      lowOnly = false;
                      outOnly = false;
                    }),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('Low stock'),
                    selected: lowOnly,
                    onSelected: (_) => setState(() {
                      lowOnly = !lowOnly;
                      outOnly = false;
                    }),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('Out of stock'),
                    selected: outOnly,
                    onSelected: (_) => setState(() {
                      outOnly = !outOnly;
                      lowOnly = false;
                    }),
                  ),
                ],
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: Text('Products',
                      style: Theme.of(context).textTheme.titleLarge),
                ),
                IconButton(
                  tooltip: 'Stock movements',
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => StockMovementsSheet(store: widget.store),
                  ),
                  icon: const Icon(Icons.swap_vert),
                ),
                TextButton.icon(
                  onPressed: showRestockHistory,
                  icon: const Icon(Icons.history),
                  label: const Text('Restock history'),
                ),
              ],
            ),
            Expanded(
              child: products.isEmpty
                  ? const EmptyState('No matching products')
                  : ListView.builder(
                      padding: const EdgeInsets.only(bottom: 88),
                      itemCount: products.length,
                      itemBuilder: (context, i) {
                        final p = products[i];
                        return ShopCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      p.name,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.bold,
                                          ),
                                    ),
                                  ),
                                  BadgeLabel(
                                    '${p.quantity} in stock',
                                    color: p.isLowStock
                                        ? DukenyiColors.accent
                                        : DukenyiColors.success,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Sell  ${money(p.sellingPrice)}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (widget.role == UserRole.owner)
                                Text(
                                  'Buy  ${money(p.buyingPrice)}',
                                  style: const TextStyle(
                                    color: DukenyiColors.textSecondary,
                                  ),
                                ),
                              Wrap(
                                alignment: WrapAlignment.end,
                                children: [
                                  TextButton(
                                    onPressed: () => restock(p),
                                    child: const Text('Restock'),
                                  ),
                                  TextButton(
                                    onPressed: () => adjust(p),
                                    child: const Text('Adjust stock'),
                                  ),
                                  if (widget.role == UserRole.owner)
                                    TextButton(
                                      onPressed: () => edit(p),
                                      child: const Text('Edit'),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
