import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../models/product.dart';
import '../repositories/shop_store.dart';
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
                    subtitle:
                        Text('${r.quantity} units · ${dateLabel(r.createdAt)}'),
                    trailing: Text(money(r.cost)),
                  ),
                ),
            ],
          ),
        ),
      );
}
