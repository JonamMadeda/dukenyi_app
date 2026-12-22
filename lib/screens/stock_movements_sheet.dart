import 'package:material_ui/material_ui.dart';

import '../models/stock_movement.dart';
import '../repositories/shop_store.dart';
import '../theme/dukenyicolors.dart';
import '../widgets/common.dart';

class StockMovementsSheet extends StatefulWidget {
  final ShopStore store;
  const StockMovementsSheet({super.key, required this.store});
  @override
  State<StockMovementsSheet> createState() => _StockMovementsSheetState();
}

class _StockMovementsSheetState extends State<StockMovementsSheet> {
  StockMovementType? type;
  String query = '';

  @override
  Widget build(BuildContext context) => SafeArea(
        child: FractionallySizedBox(
          heightFactor: .85,
          child: ListenableBuilder(
            listenable: widget.store,
            builder: (context, _) {
              final movements = widget.store.stockMovements
                  .where((m) =>
                      (type == null || m.type == type) &&
                      m.productName.toLowerCase().contains(query.toLowerCase()))
                  .toList();
              return Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(children: [
                      Expanded(
                          child: Text('Stock movements',
                              style:
                                  Theme.of(context).textTheme.headlineSmall)),
                      IconButton(
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.close)),
                    ]),
                    SearchField(
                        hint: 'Search product',
                        onChanged: (v) => setState(() => query = v)),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(children: [
                        for (final option in [
                          null,
                          ...StockMovementType.values
                        ])
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(switch (option) {
                                null => 'All',
                                StockMovementType.sale => 'Sales',
                                StockMovementType.restock => 'Restocks',
                                StockMovementType.adjustment => 'Adjustments',
                                StockMovementType.saleVoid => 'Voids',
                                StockMovementType.saleReturn => 'Returns',
                              }),
                              selected: type == option,
                              onSelected: (_) => setState(() => type = option),
                            ),
                          ),
                      ]),
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: movements.isEmpty
                          ? const EmptyState('No matching movements')
                          : ListView.builder(
                              itemCount: movements.length,
                              itemBuilder: (context, index) {
                                final m = movements[index];
                                return ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(m.productName),
                                  subtitle: Text(
                                      '${m.detail} · ${dateLabel(m.date)} · ${m.actorRole}'
                                      '${m.balanceAfter == null ? '' : ' · balance ${m.balanceAfter}'}'),
                                  trailing: Text(
                                      '${m.delta > 0 ? '+' : ''}${m.delta}',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          color: m.delta > 0
                                              ? DukenyiColors.success
                                              : DukenyiColors.error)),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      );
}
