import 'package:material_ui/material_ui.dart';

import '../repositories/shop_store.dart';
import '../theme/dukenyicolors.dart';
import '../widgets/common.dart';

class AttendantDashboard extends StatelessWidget {
  final ShopStore store;
  final VoidCallback? onViewPos;
  final VoidCallback? onViewStock;
  final Future<void> Function()? onRefresh;
  const AttendantDashboard({
    super.key,
    required this.store,
    this.onViewPos,
    this.onViewStock,
    this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final low = store.products.where((p) => p.isLowStock).toList()
      ..sort((a, b) => a.quantity.compareTo(b.quantity));
    final list = ListView(
      physics: onRefresh == null ? null : const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        Text('Attendant dashboard',
            style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 16),
        FilledButton.icon(
            onPressed: onViewPos,
            icon: const Icon(Icons.point_of_sale),
            label: const Text('Record a sale')),
        const SizedBox(height: 20),
        Row(children: [
          Expanded(
              child: Text('Needs restocking',
                  style: Theme.of(context).textTheme.titleLarge)),
          if (onViewStock != null)
            TextButton(onPressed: onViewStock, child: const Text('View list')),
        ]),
        if (low.isEmpty) const EmptyState('No products need restocking'),
        for (final p in low)
          ShopCard(
              child: Row(children: [
            Expanded(child: Text(p.name)),
            BadgeLabel('${p.quantity} left', color: DukenyiColors.accent),
          ])),
      ],
    );
    return onRefresh == null
        ? list
        : RefreshIndicator(onRefresh: onRefresh!, child: list);
  }
}

class AttendantStockScreen extends StatelessWidget {
  final ShopStore store;
  const AttendantStockScreen({super.key, required this.store});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: store,
        builder: (context, _) => _build(context),
      );

  Widget _build(BuildContext context) {
    final low = store.products.where((p) => p.isLowStock).toList()
      ..sort((a, b) => a.quantity.compareTo(b.quantity));
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Needs restocking',
            style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 12),
        if (low.isEmpty) const EmptyState('No products need restocking'),
        for (final p in low)
          ShopCard(
              child: Row(children: [
            Expanded(child: Text(p.name)),
            BadgeLabel('${p.quantity} left', color: DukenyiColors.accent),
          ])),
      ],
    );
  }
}
