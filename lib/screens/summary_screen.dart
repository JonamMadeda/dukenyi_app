import 'package:material_ui/material_ui.dart';

import '../models/dailysummary.dart';
import '../models/userrole.dart';
import '../repositories/shop_store.dart';
import '../theme/dukenyicolors.dart';
import '../widgets/common.dart';
import 'attendant_dashboard.dart';
import 'expenses_screen.dart';

class SummaryScreen extends StatefulWidget {
  final ShopStore store;
  final UserRole role;
  final VoidCallback? onViewSales;
  final VoidCallback? onViewPos;
  final VoidCallback? onViewStock;

  /// Attendant-only: open My Sales, and open Stock with a filter.
  final VoidCallback? onViewMySales;
  final VoidCallback? onViewHandover;
  final void Function(AttendantStockFilter)? onViewStockFilter;
  final Future<void> Function()? onSyncNow;
  final Future<void> Function()? onRefresh;

  /// Signed-in operator: scopes the attendant dashboard to that
  /// attendant's own sales, and supplies the name in the owner Home
  /// greeting.
  final String? operatorId;
  final String? operatorName;

  /// Shop for the attendant dashboard's backup-status line; null hides it.
  final String? backupShopId;
  const SummaryScreen({
    super.key,
    required this.store,
    required this.role,
    this.onViewSales,
    this.onViewPos,
    this.onViewStock,
    this.onViewMySales,
    this.onViewHandover,
    this.onViewStockFilter,
    this.onSyncNow,
    this.onRefresh,
    this.operatorId,
    this.operatorName,
    this.backupShopId,
  });
  @override
  State<SummaryScreen> createState() => _SummaryScreenState();
}

class _SummaryScreenState extends State<SummaryScreen> {
  // Default to the current month so an early-morning login still shows
  // the month's trading instead of an empty "today".
  SummaryPeriod period = SummaryPeriod.month;

  Future<void> showExpenses() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => ExpensesSheet(store: widget.store),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.store,
        builder: (context, _) => _buildSummary(context),
      );

  Widget _buildSummary(BuildContext context) {
    if (widget.role == UserRole.attendant) {
      return AttendantDashboard(
          store: widget.store,
          onViewPos: widget.onViewPos,
          onViewMySales: widget.onViewMySales,
          onViewHandover: widget.onViewHandover,
          onViewStockFilter: widget.onViewStockFilter,
          onSyncNow: widget.onSyncNow,
          onRefresh: widget.onRefresh,
          operatorId: widget.operatorId,
          operatorName: widget.operatorName,
          backupShopId: widget.backupShopId);
    }
    final summary = widget.store.summarize(period);
    final now = DateTime.now();
    final start = switch (period) {
      SummaryPeriod.today => DateTime(now.year, now.month, now.day),
      SummaryPeriod.week =>
        DateTime(now.year, now.month, now.day - now.weekday + 1),
      SummaryPeriod.month => DateTime(now.year, now.month),
      SummaryPeriod.year => DateTime(now.year),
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
    for (final saleReturn in widget.store.saleReturns
        .where((r) => !r.createdAt.isBefore(start))) {
      for (final item in saleReturn.items) {
        final current = byProduct[item.productId];
        if (current == null) continue;
        byProduct[item.productId] = (
          current.$1,
          current.$2 - item.quantity,
          current.$3 - item.refundAmount,
        );
      }
    }
    final topSellers = byProduct.values.toList()
      ..removeWhere((item) => item.$2 <= 0)
      ..sort((a, b) {
        final byQty = b.$2.compareTo(a.$2);
        return byQty != 0 ? byQty : b.$3.compareTo(a.$3);
      });
    final previousLabel = switch (period) {
      SummaryPeriod.today => 'vs yesterday',
      SummaryPeriod.week => 'vs last week',
      SummaryPeriod.month => 'vs last month',
      SummaryPeriod.year => 'vs last year',
    };
    const months = [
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
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    String dayLabel(DateTime d) =>
        '${weekdays[d.weekday - 1]} ${d.day} ${months[d.month - 1]}';
    final rangeLabel = switch (period) {
      SummaryPeriod.today => dayLabel(now),
      SummaryPeriod.week => '${dayLabel(start)} – ${dayLabel(now)}',
      SummaryPeriod.month => '${months[now.month - 1]} ${now.year}',
      SummaryPeriod.year => '${now.year}',
    };
    // Owner Home header, mirroring the attendant Home: greeting by
    // first name (bare in preview/demo) over the full date. The
    // selected period's range stays as a second line except for
    // "today", where it would just repeat the date.
    final firstName = firstNameOf(widget.operatorName);
    final greeting = greetingFor(now);

    final list = ListView(
      physics: widget.onRefresh == null
          ? null
          : const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      children: [
        Text(
          firstName != null ? '$greeting, $firstName' : greeting,
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 4),
        Text(fullDateLabel(now), style: Theme.of(context).textTheme.bodySmall),
        if (period != SummaryPeriod.today) ...[
          const SizedBox(height: 2),
          Text(rangeLabel, style: Theme.of(context).textTheme.bodySmall),
        ],
        const SizedBox(height: 16),
        if (widget.onViewPos != null) ...[
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
                onPressed: widget.onViewPos,
                iconAlignment: IconAlignment.start,
                icon: const Icon(Icons.point_of_sale, size: 22),
                label: const Text('Open POS')),
          ),
          const SizedBox(height: 8),
        ],
        Row(
          children: [
            if (widget.onViewStock != null) ...[
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: widget.onViewStock,
                  icon: const Icon(Icons.inventory_2_outlined),
                  label: const Text('Stock'),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: OutlinedButton.icon(
                onPressed: showExpenses,
                icon: const Icon(Icons.receipt_long_outlined),
                label: const Text('Expenses'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 28),
        DropdownButtonFormField<SummaryPeriod>(
          initialValue: period,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Report period',
            prefixIcon: Icon(Icons.calendar_today_outlined),
          ),
          items: const [
            DropdownMenuItem(value: SummaryPeriod.today, child: Text('Today')),
            DropdownMenuItem(
                value: SummaryPeriod.week, child: Text('This week')),
            DropdownMenuItem(
                value: SummaryPeriod.month, child: Text('This month')),
            DropdownMenuItem(
                value: SummaryPeriod.year, child: Text('This year')),
          ],
          onChanged: (value) {
            if (value != null) setState(() => period = value);
          },
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(24),
          margin: const EdgeInsets.only(bottom: 16),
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
            const SizedBox(height: 6),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                money(summary.totalSales),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 32,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${sales.length} ${sales.length == 1 ? 'transaction' : 'transactions'}',
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
                if (summary.salesChangePercent != null) ...[
                  deltaLabel(summary.salesChangePercent),
                  Text(
                    previousLabel,
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 18),
            Container(height: 1, color: Colors.white24),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(child: heroStat('Cash', summary.cashSales)),
                Container(width: 1, height: 38, color: Colors.white24),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 16),
                    child: heroStat('M-Pesa', summary.mpesaSales),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Container(height: 1, color: Colors.white24),
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'NET PROFIT',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.8,
                        ),
                      ),
                      const SizedBox(height: 4),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          money(summary.netProfit),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Text('GROSS MARGIN',
                        style: TextStyle(
                            color: Colors.white70,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.8)),
                    const SizedBox(height: 4),
                    Text(
                      '${summary.marginPercent}%',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ],
            ),
            if (summary.netProfitChangePercent != null) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  deltaLabel(summary.netProfitChangePercent),
                  Text(
                    previousLabel,
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ],
              ),
            ],
          ]),
        ),
        Row(children: [
          Expanded(child: stat('Items sold', '$units')),
          const SizedBox(width: 12),
          Expanded(child: stat('Low stock', '${low.length} products')),
        ]),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: Material(
              color: DukenyiColors.surface,
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                side: const BorderSide(color: DukenyiColors.border),
                borderRadius: BorderRadius.circular(16),
              ),
              child: ExpansionTile(
                tilePadding: const EdgeInsets.symmetric(horizontal: 16),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                title: Text('Financial details',
                    style: Theme.of(context).textTheme.titleSmall),
                subtitle: const Text('Profit, expenses and stock costs'),
                children: [
                  _financialRow('Gross profit', money(summary.profit)),
                  _financialRow('Shop expenses', money(summary.expenses)),
                  _financialRow('Stock purchases', money(summary.restockSpend)),
                  const Divider(height: 20),
                  _financialRow(
                    'Net profit',
                    money(summary.netProfit),
                    color: summary.netProfit < 0
                        ? DukenyiColors.error
                        : DukenyiColors.success,
                    emphasized: true,
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 28),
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
                child:
                    Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
            BadgeLabel('${p.quantity} left', color: DukenyiColors.accent),
          ])),
        if (topSellers.isNotEmpty) ...[
          const SizedBox(height: 28),
          Text('Top sellers', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          for (final t in topSellers.take(5))
            ShopCard(
                child: Row(children: [
              Expanded(
                  child:
                      Text(t.$1, maxLines: 1, overflow: TextOverflow.ellipsis)),
              BadgeLabel('${t.$2} sold', color: DukenyiColors.primary),
              const SizedBox(width: 8),
              Text(money(t.$3),
                  style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()])),
            ])),
        ],
        const SizedBox(height: 28),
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
    return widget.onRefresh == null
        ? list
        : RefreshIndicator(onRefresh: widget.onRefresh!, child: list);
  }

  Widget heroStat(String label, int amount) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 13,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(money(amount),
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()])),
          ),
        ],
      );

  Widget deltaLabel(double? change) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: .14),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(change! >= 0 ? Icons.arrow_upward : Icons.arrow_downward,
                size: 13, color: Colors.white),
            const SizedBox(width: 3),
            Text(
              '${change >= 0 ? '+' : ''}${change.round()}%',
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600),
            ),
          ],
        ),
      );

  Widget stat(String title, String value,
          {Color color = DukenyiColors.textPrimary}) =>
      ShopCard(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 6),
        Text(value,
            style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
                color: color,
                fontFeatures: const [FontFeature.tabularFigures()])),
      ]));

  Widget _financialRow(
    String label,
    String amount, {
    Color color = DukenyiColors.textPrimary,
    bool emphasized = false,
  }) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: emphasized ? DukenyiColors.textPrimary : null,
                  fontWeight: emphasized ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              amount,
              textAlign: TextAlign.end,
              style: TextStyle(
                color: color,
                fontWeight: emphasized ? FontWeight.w700 : FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      );
}
