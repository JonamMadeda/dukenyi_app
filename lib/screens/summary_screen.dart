import 'package:material_ui/material_ui.dart';

import '../models/dailysummary.dart';
import '../models/userrole.dart';
import '../neon/neon_api.dart';
import '../repositories/shop_store.dart';
import '../theme/dukenyicolors.dart';
import '../widgets/common.dart';
import 'attendant_dashboard.dart';
import 'expenses_screen.dart';
import 'daily_tools_screen.dart';

class SummaryScreen extends StatefulWidget {
  final ShopStore store;
  final UserRole role;
  final VoidCallback? onViewSales;
  final VoidCallback? onViewPos;
  final VoidCallback? onViewStock;
  final NeonApi? neonApi;
  final bool showAttendantTools;
  const SummaryScreen({
    super.key,
    required this.store,
    required this.role,
    this.onViewSales,
    this.onViewPos,
    this.onViewStock,
    this.neonApi,
    this.showAttendantTools = false,
  });
  @override
  State<SummaryScreen> createState() => _SummaryScreenState();
}

class _SummaryScreenState extends State<SummaryScreen> {
  SummaryPeriod period = SummaryPeriod.today;

  Future<void> showExpenses() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => ExpensesSheet(store: widget.store),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.role == UserRole.attendant) {
      return AttendantDashboard(
          store: widget.store,
          onViewPos: widget.onViewPos,
          onViewStock: widget.onViewStock);
    }
    final summary = widget.store.summarize(period);
    final now = DateTime.now();
    final start = switch (period) {
      SummaryPeriod.today => DateTime(now.year, now.month, now.day),
      SummaryPeriod.week =>
        DateTime(now.year, now.month, now.day - now.weekday + 1),
      SummaryPeriod.month => DateTime(now.year, now.month),
    };
    final sales = widget.store.sales
        .where((s) => !s.voided && !s.createdAt.isBefore(start))
        .toList();
    final units = sales.fold<int>(
        0,
        (sum, s) =>
            sum + s.items.fold<int>(0, (count, i) => count + i.quantity));
    final low = widget.store.products.where((p) => p.isLowStock).toList()
      ..sort((a, b) => a.quantity.compareTo(b.quantity));
    final byProduct = <String, (String, int, int)>{};
    for (final s in sales) {
      for (final i in s.items) {
        final cur = byProduct[i.productId];
        byProduct[i.productId] = (
          i.productName,
          (cur?.$2 ?? 0) + i.quantity,
          (cur?.$3 ?? 0) + i.total,
        );
      }
    }
    final topSellers = byProduct.values.toList()
      ..sort((a, b) {
        final byQty = b.$2.compareTo(a.$2);
        return byQty != 0 ? byQty : b.$3.compareTo(a.$3);
      });
    final previousLabel = switch (period) {
      SummaryPeriod.today => 'vs yesterday',
      SummaryPeriod.week => 'vs last week',
      SummaryPeriod.month => 'vs last month',
    };
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    String dayLabel(DateTime d) =>
        '${weekdays[d.weekday - 1]} ${d.day} ${months[d.month - 1]}';
    final rangeLabel = switch (period) {
      SummaryPeriod.today => dayLabel(now),
      SummaryPeriod.week => '${dayLabel(start)} – ${dayLabel(now)}',
      SummaryPeriod.month => '${months[now.month - 1]} ${now.year}',
    };

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
      children: [
        Text('Owner dashboard',
            style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 4),
        Text(rangeLabel, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 16),
        if (widget.onViewPos != null) ...[
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
                onPressed: widget.onViewPos,
                icon: const Icon(Icons.point_of_sale),
                label: const Text('Open POS')),
          ),
          const SizedBox(height: 8),
        ],
        Row(children: [
          if (widget.onViewStock != null) ...[
            Expanded(
                child: OutlinedButton(
                    onPressed: widget.onViewStock,
                    child: const Text('Stock', maxLines: 1))),
            const SizedBox(width: 8),
          ],
          Expanded(
              child: OutlinedButton(
                  onPressed: showExpenses,
                  child: const Text('Expenses', maxLines: 1))),
          const SizedBox(width: 8),
          Expanded(
              child: OutlinedButton(
                  onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                          builder: (_) => DailyToolsScreen(
                                store: widget.store,
                                neonApi: widget.neonApi,
                                showAttendantTools:
                                    widget.showAttendantTools,
                              ))),
                  child: const Text('Shop tools', maxLines: 1))),
        ]),
        const SizedBox(height: 16),
        SegmentedButton<SummaryPeriod>(
          segments: const [
            ButtonSegment(
                value: SummaryPeriod.today, label: Text('Today')),
            ButtonSegment(
                value: SummaryPeriod.week, label: Text('This Week')),
            ButtonSegment(
                value: SummaryPeriod.month, label: Text('This Month')),
          ],
          selected: {period},
          onSelectionChanged: (selection) =>
              setState(() => period = selection.first),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(20),
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
              color: DukenyiColors.primary,
              borderRadius: BorderRadius.circular(16)),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('TOTAL SALES',
                style: TextStyle(
                    color: Colors.white70,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.8)),
            Text(money(summary.totalSales),
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 32,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.5,
                    fontFeatures: [FontFeature.tabularFigures()])),
            const SizedBox(height: 2),
            Row(children: [
              Text('${sales.length} transactions',
                  style: const TextStyle(color: Colors.white70, fontSize: 13)),
              if (summary.salesChangePercent != null) ...[
                const SizedBox(width: 8),
                deltaLabel(summary.salesChangePercent),
                Text(' $previousLabel',
                    style:
                        const TextStyle(color: Colors.white70, fontSize: 13)),
              ],
            ]),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: heroStat('Cash', summary.cashSales)),
              Expanded(child: heroStat('M-Pesa', summary.mpesaSales)),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              const Text('Net profit',
                  style: TextStyle(color: Colors.white70, fontSize: 13)),
              const SizedBox(width: 8),
              Text(money(summary.netProfit),
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      fontFeatures: [FontFeature.tabularFigures()])),
              const SizedBox(width: 8),
              Text('Margin ${summary.marginPercent}%',
                  style: const TextStyle(color: Colors.white70, fontSize: 13)),
              if (summary.netProfitChangePercent != null) ...[
                const SizedBox(width: 8),
                deltaLabel(summary.netProfitChangePercent),
              ],
            ]),
          ]),
        ),
        Row(children: [
          Expanded(child: stat('Items sold', '$units')),
          const SizedBox(width: 12),
          Expanded(child: stat('Low stock', '${low.length} products')),
        ]),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text('Financial details',
              style: Theme.of(context).textTheme.titleMedium),
          children: [
            stat('Gross profit', money(summary.profit)),
            stat('Shop expenses', money(summary.expenses)),
            stat('Net profit', money(summary.netProfit),
                color: summary.netProfit < 0
                    ? DukenyiColors.error
                    : DukenyiColors.success),
            stat('Stock purchases', money(summary.restockSpend)),
          ],
        ),
        const SizedBox(height: 20),
        Row(children: [
          Expanded(
              child: Text('Needs restocking',
                  style: Theme.of(context).textTheme.titleMedium)),
          if (widget.onViewStock != null)
            TextButton(
                onPressed: widget.onViewStock, child: const Text('View stock')),
        ]),
        const SizedBox(height: 8),
        if (low.isEmpty)
          const EmptyState('All products are above their low-stock levels'),
        for (final p in low.take(5))
          ShopCard(
              child: Row(children: [
            Expanded(
                child: Text(p.name,
                    maxLines: 1, overflow: TextOverflow.ellipsis)),
            BadgeLabel('${p.quantity} left', color: DukenyiColors.accent),
          ])),
        if (topSellers.isNotEmpty) ...[
          const SizedBox(height: 20),
          Text('Top sellers',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          for (final t in topSellers.take(5))
            ShopCard(
                child: Row(children: [
              Expanded(
                  child: Text(t.$1,
                      maxLines: 1, overflow: TextOverflow.ellipsis)),
              BadgeLabel('${t.$2} sold', color: DukenyiColors.primary),
              const SizedBox(width: 8),
              Text(money(t.$3),
                  style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()])),
            ])),
        ],
        const SizedBox(height: 20),
        Row(children: [
          Expanded(
              child: Text('Recent sales',
                  style: Theme.of(context).textTheme.titleMedium)),
          if (widget.onViewSales != null)
            TextButton(
                onPressed: widget.onViewSales, child: const Text('View all')),
        ]),
        const SizedBox(height: 8),
        if (sales.isEmpty) const EmptyState('No sales in this period'),
        for (final sale in sales.take(3))
          ShopCard(
              child: Row(children: [
            Expanded(
                child: Text(
                    '${dateLabel(sale.createdAt)} · ${sale.paymentMethod.label}')),
            Text(money(sale.total),
                style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontFeatures: [FontFeature.tabularFigures()])),
          ])),
      ],
    );
  }

  Widget heroStat(String label, int amount) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label.toUpperCase(),
              style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.8)),
          const SizedBox(height: 2),
          Text(money(amount),
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()])),
        ],
      );

  Widget deltaLabel(double? change) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(change! >= 0 ? Icons.arrow_upward : Icons.arrow_downward,
            size: 14, color: Colors.white70),
        Text('${change >= 0 ? '+' : ''}${change.round()}%',
            style: const TextStyle(color: Colors.white70, fontSize: 13)),
      ]);

  Widget stat(String title, String value,
          {Color color = DukenyiColors.textPrimary}) =>
      ShopCard(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title.toUpperCase(),
            style: const TextStyle(
                color: DukenyiColors.textSecondary,
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.8)),
        const SizedBox(height: 4),
        Text(value,
            style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
                color: color,
                fontFeatures: const [FontFeature.tabularFigures()])),
      ]));
}
