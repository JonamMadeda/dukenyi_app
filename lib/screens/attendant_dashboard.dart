import 'dart:async' show unawaited;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/backup_status_store.dart';
import '../models/product.dart';
import '../models/sale.dart';
import '../models/userrole.dart';
import '../repositories/shop_store.dart';
import '../theme/dukenyicolors.dart';
import '../widgets/common.dart';
import 'sale_receipt_sheet.dart';

/// Whether [sale] was recorded by the signed-in attendant [operatorId].
/// With no signed-in operator (local preview/demo) falls back to sales
/// recorded in the attendant role with no operator stamped.
bool _isOwnSale(Sale sale, String? operatorId) => operatorId != null
    ? sale.operatorId == operatorId
    : sale.role == UserRole.attendant && sale.operatorId == null;

/// Today's activity for one attendant: their non-voided sales today,
/// net of refunds today against any of their sales. Amounts are selling
/// prices the attendant already handled at the till — never costs or
/// profit, which stay owner-only.
({int salesCount, int itemCount, int cash, int mpesa}) attendantTodayActivity(
    ShopStore store, String? operatorId) {
  final now = DateTime.now();
  final todayStart = DateTime(now.year, now.month, now.day);
  bool isToday(DateTime d) => !d.isBefore(todayStart);
  final myToday = store.sales
      .where(
          (s) => _isOwnSale(s, operatorId) && !s.voided && isToday(s.createdAt))
      .toList();
  final mySaleIds = {
    for (final s in store.sales)
      if (_isOwnSale(s, operatorId)) s.id,
  };
  var cash = 0;
  var mpesa = 0;
  var items = 0;
  for (final s in myToday) {
    if (s.paymentMethod == PaymentMethod.cash) {
      cash += s.total;
    } else {
      mpesa += s.total;
    }
    items += s.items.fold<int>(0, (sum, i) => sum + i.quantity);
  }
  for (final r in store.saleReturns
      .where((r) => isToday(r.createdAt) && mySaleIds.contains(r.saleId))) {
    if (r.refundMethod == PaymentMethod.cash) {
      cash -= r.refundTotal;
    } else {
      mpesa -= r.refundTotal;
    }
    items -= r.items.fold<int>(0, (sum, i) => sum + i.quantity);
  }
  return (
    salesCount: myToday.length,
    itemCount: items,
    cash: cash,
    mpesa: mpesa,
  );
}

String? _firstName(String? name) {
  final trimmed = name?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  final candidate =
      trimmed.contains('@') ? trimmed.split('@').first.trim() : trimmed;
  if (candidate.isEmpty) return null;
  return candidate.characters.first.toUpperCase() +
      candidate.characters.skip(1).toString();
}

class AttendantDashboard extends StatefulWidget {
  final ShopStore store;
  final VoidCallback? onViewPos;
  final VoidCallback? onViewStock;
  final Future<void> Function()? onRefresh;
  final String? operatorId;
  final String? operatorName;

  /// Shop whose cloud-backup status the sync line reports. Null in
  /// local preview/demo, where the line is hidden.
  final String? backupShopId;
  const AttendantDashboard({
    super.key,
    required this.store,
    this.onViewPos,
    this.onViewStock,
    this.onRefresh,
    this.operatorId,
    this.operatorName,
    this.backupShopId,
  });

  @override
  State<AttendantDashboard> createState() => _AttendantDashboardState();
}

class _AttendantDashboardState extends State<AttendantDashboard> {
  bool _showTips = false;
  late final Future<BackupStatus> _backupFuture;

  @override
  void initState() {
    super.initState();
    _backupFuture = BackupStatusStore.get(shopId: widget.backupShopId);
    _loadTips();
  }

  Future<void> _loadTips() async {
    final dismissed = await BackupStatusStore.attendantTipsDismissed();
    if (mounted) setState(() => _showTips = !dismissed);
  }

  void _dismissTips() {
    setState(() => _showTips = false);
    unawaited(BackupStatusStore.dismissAttendantTips());
  }

  Widget _tipRow(IconData icon, String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 20),
          const SizedBox(width: 12),
          Expanded(child: Text(text)),
        ]),
      );

  Widget _syncLine(BuildContext context) {
    final pending = widget.store.pendingEventCount;
    return FutureBuilder<BackupStatus>(
      future: _backupFuture,
      builder: (context, snapshot) {
        final last = snapshot.data?.lastCloudPushAt;
        final text = pending > 0
            ? '$pending ${pending == 1 ? 'change' : 'changes'} waiting to back up — '
                'they are saved on this phone'
            : last != null
                ? 'Last backed up ${dateLabel(last)}'
                : 'Not backed up yet — changes save on this phone first';
        return Row(children: [
          Icon(
            pending > 0
                ? Icons.cloud_upload_outlined
                : Icons.cloud_done_outlined,
            size: 16,
            color: DukenyiColors.textSecondary,
          ),
          const SizedBox(width: 6),
          Expanded(
              child: Text(text, style: Theme.of(context).textTheme.bodySmall)),
        ]);
      },
    );
  }

  Future<void> _shareHandover(
    BuildContext context,
    ({int salesCount, int itemCount, int cash, int mpesa}) activity,
  ) async {
    final name = _firstName(widget.operatorName);
    final text = [
      'Dukenyi handover — ${dateLabel(DateTime.now())}',
      if (name != null) 'Attendant: $name',
      'Cash: ${money(activity.cash)}',
      'M-Pesa: ${money(activity.mpesa)}',
      'Total collected: ${money(activity.cash + activity.mpesa)}',
      'Sales: ${activity.salesCount} · Items: ${activity.itemCount}',
    ].join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) {
      showSuccess(context,
          'Handover copied. Paste it into a message to the shop owner.');
    }
  }

  Widget _moneyStat(BuildContext context, String label, int amount) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 4),
          Text(
            money(amount),
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final operatorId = widget.operatorId;
    final operatorName = widget.operatorName;
    final onViewPos = widget.onViewPos;
    final onViewStock = widget.onViewStock;
    final onRefresh = widget.onRefresh;
    final textTheme = Theme.of(context).textTheme;
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final activity = attendantTodayActivity(store, operatorId);
    final mySaleIds = {
      for (final s in store.sales)
        if (_isOwnSale(s, operatorId)) s.id,
    };
    final myToday = store.sales
        .where((s) =>
            _isOwnSale(s, operatorId) &&
            !s.voided &&
            !s.createdAt.isBefore(todayStart))
        .toList();
    final recent = store.sales
        .where((s) => _isOwnSale(s, operatorId) && !s.voided)
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    // Units only: what the attendant sold today, never what it earned.
    final byProduct = <String, (String, int)>{};
    for (final s in myToday) {
      for (final i in s.items) {
        final cur = byProduct[i.productId];
        byProduct[i.productId] = (i.productName, (cur?.$2 ?? 0) + i.quantity);
      }
    }
    for (final r in store.saleReturns.where((r) =>
        !r.createdAt.isBefore(todayStart) && mySaleIds.contains(r.saleId))) {
      for (final item in r.items) {
        final cur = byProduct[item.productId];
        if (cur == null) continue;
        byProduct[item.productId] = (cur.$1, cur.$2 - item.quantity);
      }
    }
    final topSellers = byProduct.values.toList()
      ..removeWhere((item) => item.$2 <= 0)
      ..sort((a, b) {
        final byQty = b.$2.compareTo(a.$2);
        return byQty != 0 ? byQty : a.$1.compareTo(b.$1);
      });

    final inStockCount =
        store.products.where((p) => p.quantity > 0 && !p.isLowStock).length;
    final lowCount =
        store.products.where((p) => p.quantity > 0 && p.isLowStock).length;
    final outCount = store.products.where((p) => p.quantity == 0).length;
    final low = store.products.where((p) => p.isLowStock).toList()
      ..sort((a, b) {
        final byStatus =
            (a.quantity == 0 ? 0 : 1).compareTo(b.quantity == 0 ? 0 : 1);
        if (byStatus != 0) return byStatus;
        final byQty = a.quantity.compareTo(b.quantity);
        return byQty != 0 ? byQty : a.name.compareTo(b.name);
      });

    final firstName = _firstName(operatorName);
    final list = ListView(
      physics: onRefresh == null ? null : const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        Text('Attendant dashboard', style: textTheme.headlineSmall),
        const SizedBox(height: 4),
        Text(
          firstName != null
              ? 'Hi $firstName — here\'s your shift at a glance.'
              : 'Here\'s your shift at a glance.',
          style: textTheme.bodySmall,
        ),
        if (widget.backupShopId != null) ...[
          const SizedBox(height: 8),
          _syncLine(context),
        ],
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
              onPressed: onViewPos,
              iconAlignment: IconAlignment.start,
              icon: const Icon(Icons.point_of_sale, size: 22),
              label: const Text('Record a sale')),
        ),
        if (_showTips) ...[
          const SizedBox(height: 16),
          ShopCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Expanded(
                      child: Text('Getting started',
                          style: textTheme.titleMedium)),
                  IconButton(
                    tooltip: 'Dismiss tips',
                    onPressed: _dismissTips,
                    icon: const Icon(Icons.close),
                  ),
                ]),
                _tipRow(Icons.point_of_sale_outlined,
                    'Record a sale from the button above — it saves on this phone, even offline.'),
                _tipRow(Icons.inventory_2_outlined,
                    'Check prices and stock levels in the Stock list tab.'),
                _tipRow(Icons.notifications_none_outlined,
                    'Out or low? Ask for a restock there and the owner will see it.'),
              ],
            ),
          ),
        ],
        const SizedBox(height: 20),
        Text('Your sales today', style: textTheme.titleLarge),
        const SizedBox(height: 8),
        if (myToday.isEmpty)
          const ShopCard(
            child: Text('No sales recorded by you yet today. Sales you record '
                'will appear here, so you can check what you collected '
                'before handing over.'),
          )
        else
          ShopCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('You collected today', style: textTheme.bodySmall),
                const SizedBox(height: 4),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    money(activity.cash + activity.mpesa),
                    style: textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(child: _moneyStat(context, 'Cash', activity.cash)),
                  Expanded(
                      child: _moneyStat(context, 'M-Pesa', activity.mpesa)),
                ]),
                const SizedBox(height: 12),
                Text(
                  '${activity.salesCount} ${activity.salesCount == 1 ? 'sale' : 'sales'} · '
                  '${activity.itemCount} ${activity.itemCount == 1 ? 'item' : 'items'} sold',
                  style: textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => _shareHandover(context, activity),
                    icon: const Icon(Icons.share_outlined, size: 18),
                    label: const Text('Share handover'),
                  ),
                ),
              ],
            ),
          ),
        Text('Shop stock', style: textTheme.titleLarge),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
              child: _CountTile(
            label: 'In stock',
            value: '$inStockCount',
            color: DukenyiColors.success,
            onTap: onViewStock,
          )),
          const SizedBox(width: 8),
          Expanded(
              child: _CountTile(
            label: 'Low',
            value: '$lowCount',
            color: DukenyiColors.accent,
            onTap: onViewStock,
          )),
          const SizedBox(width: 8),
          Expanded(
              child: _CountTile(
            label: 'Out',
            value: '$outCount',
            color: DukenyiColors.error,
            onTap: onViewStock,
          )),
        ]),
        const SizedBox(height: 20),
        Row(children: [
          Expanded(
              child: Text('Needs restocking', style: textTheme.titleLarge)),
          if (onViewStock != null)
            TextButton(onPressed: onViewStock, child: const Text('View list')),
        ]),
        if (low.isEmpty) const EmptyState('No products need restocking'),
        for (final p in low.take(5))
          ShopCard(
              child: Row(children: [
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text(
                    'Alert at ${p.lowStockThreshold} · restock to ${p.reorderTarget}',
                    style: textTheme.bodySmall,
                  ),
                ])),
            BadgeLabel(p.quantity == 0 ? 'Out of stock' : '${p.quantity} left',
                color: p.quantity == 0
                    ? DukenyiColors.error
                    : DukenyiColors.accent),
          ])),
        if (topSellers.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text('Selling well today', style: textTheme.titleLarge),
          const SizedBox(height: 8),
          for (final t in topSellers.take(5))
            ShopCard(
                child: Row(children: [
              Expanded(
                  child:
                      Text(t.$1, maxLines: 1, overflow: TextOverflow.ellipsis)),
              BadgeLabel('${t.$2} sold', color: DukenyiColors.primary),
            ])),
        ],
        if (recent.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text('Your recent sales', style: textTheme.titleLarge),
          const SizedBox(height: 8),
          for (final sale in recent.take(3))
            ShopCard(
              child: Material(
                type: MaterialType.transparency,
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    sale.items
                        .map((i) => '${i.quantity}× ${i.productName}')
                        .join(', '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                      '${dateLabel(sale.createdAt)} · ${sale.paymentMethod.label} · #${sale.reference}'),
                  trailing: Text(
                    money(sale.total),
                    style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontFeatures: [FontFeature.tabularFigures()]),
                  ),
                  onTap: () => showSaleReceipt(context, sale),
                ),
              ),
            ),
        ],
      ],
    );
    return onRefresh == null
        ? list
        : RefreshIndicator(onRefresh: onRefresh, child: list);
  }
}

enum _AttendantStockFilter { all, low, out }

/// Stock lookup for attendants: selling prices and quantities on hand
/// (what they need at the counter), with stock status, and a restock
/// *request* for low/out items. Costs, suppliers and actually buying
/// stock stay with the owner — a request is a zero-cost purchase order
/// the owner completes or cancels.
class AttendantStockScreen extends StatefulWidget {
  final ShopStore store;
  const AttendantStockScreen({super.key, required this.store});

  @override
  State<AttendantStockScreen> createState() => _AttendantStockScreenState();
}

class _AttendantStockScreenState extends State<AttendantStockScreen> {
  final _searchController = TextEditingController();
  String _query = '';
  _AttendantStockFilter _filter = _AttendantStockFilter.all;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool _matchesQuery(Product product) {
    if (_query.isEmpty) return true;
    final q = _query.toLowerCase();
    return product.name.toLowerCase().contains(q) ||
        (product.sku?.toLowerCase().contains(q) ?? false) ||
        (product.barcode?.toLowerCase().contains(q) ?? false) ||
        (product.category?.toLowerCase().contains(q) ?? false);
  }

  /// Enter key on an exact SKU/barcode (typed or from a barcode-scanner
  /// gun, which acts as a keyboard) isolates that product, mirroring
  /// the POS code entry.
  void _onSearchSubmitted(String value) {
    final code = value.trim().toLowerCase();
    if (code.isEmpty) return;
    final matches = widget.store.products
        .where((p) =>
            p.sku?.trim().toLowerCase() == code ||
            p.barcode?.trim().toLowerCase() == code)
        .toList();
    if (matches.length > 1) {
      showMessage(context, 'This code matches more than one product.');
      return;
    }
    if (matches.isNotEmpty) {
      setState(() {
        _searchController.text = matches.single.name;
        _query = matches.single.name;
      });
    }
  }

  Future<void> _requestRestock(Product p) async {
    final needed = p.reorderTarget - p.quantity;
    try {
      widget.store.createPurchaseOrder(
        p.id,
        'To be confirmed by owner',
        needed > 0 ? needed : p.reorderTarget,
        0,
        actorRole: 'attendant',
      );
    } on ArgumentError catch (e) {
      showMessage(context, e.message.toString());
      return;
    }
    await persistChanges(context, widget.store,
        successMessage:
            'Restock requested for ${p.name}. The shop owner will see it.');
  }

  Widget _productCard(BuildContext context, Product p, bool hasOpenOrder) {
    final textTheme = Theme.of(context).textTheme;
    final details = [
      if (p.category != null && p.category!.trim().isNotEmpty)
        p.category!.trim(),
      if (p.sku != null && p.sku!.trim().isNotEmpty) 'SKU ${p.sku!.trim()}',
      if (p.quantity == 0 || p.isLowStock) 'Alert at ${p.lowStockThreshold}',
    ].join(' · ');
    return ShopCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  p.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                if (details.isNotEmpty)
                  Text(details,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall),
                if (p.quantity == 0 || p.isLowStock) ...[
                  const SizedBox(height: 4),
                  if (hasOpenOrder)
                    Text('Restock on order',
                        style: textTheme.bodySmall?.copyWith(
                            color: DukenyiColors.primary,
                            fontWeight: FontWeight.w600))
                  else
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => _requestRestock(p),
                        icon: const Icon(Icons.add_box_outlined, size: 16),
                        label: const Text('Request restock'),
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                money(p.sellingPrice),
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 4),
              BadgeLabel(
                p.quantity == 0
                    ? 'Out of stock'
                    : p.isLowStock
                        ? '${p.quantity} left'
                        : '${p.quantity} in stock',
                color: p.quantity == 0
                    ? DukenyiColors.error
                    : p.isLowStock
                        ? DukenyiColors.accent
                        : DukenyiColors.success,
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.store,
        builder: (context, _) => _build(context),
      );

  Widget _build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final products = widget.store.products;
    final lowCount =
        products.where((p) => p.quantity > 0 && p.isLowStock).length;
    final outCount = products.where((p) => p.quantity == 0).length;

    final openOrderProductIds = {
      for (final o in widget.store.purchaseOrders)
        if (o.isOpen) o.productId,
    };

    final visible = products.where((p) {
      if (!_matchesQuery(p)) return false;
      return switch (_filter) {
        _AttendantStockFilter.all => true,
        _AttendantStockFilter.low => p.quantity > 0 && p.isLowStock,
        _AttendantStockFilter.out => p.quantity == 0,
      };
    }).toList()
      ..sort((a, b) {
        int rank(Product p) => p.quantity == 0 ? 0 : (p.isLowStock ? 1 : 2);
        final byStatus = rank(a).compareTo(rank(b));
        if (byStatus != 0) return byStatus;
        final byQty = a.quantity.compareTo(b.quantity);
        return byQty != 0
            ? byQty
            : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Stock & prices', style: textTheme.headlineSmall),
        const SizedBox(height: 4),
        Text(
          'Selling prices and quantities on hand. Items marked Out or '
          'Low need the shop owner to restock them.',
          style: textTheme.bodySmall,
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _searchController,
          onChanged: (value) => setState(() => _query = value.trim()),
          onSubmitted: _onSearchSubmitted,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: 'Search name, SKU or scan barcode',
            isDense: true,
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    onPressed: () => setState(() {
                      _searchController.clear();
                      _query = '';
                    }),
                    icon: const Icon(Icons.close),
                  ),
          ),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: _CountTile(
              label: 'All products',
              value: '${products.length}',
              selected: _filter == _AttendantStockFilter.all,
              onTap: () => setState(() => _filter = _AttendantStockFilter.all),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _CountTile(
              label: 'Low',
              value: '$lowCount',
              color: DukenyiColors.accent,
              selected: _filter == _AttendantStockFilter.low,
              onTap: () => setState(() => _filter = _AttendantStockFilter.low),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _CountTile(
              label: 'Out',
              value: '$outCount',
              color: DukenyiColors.error,
              selected: _filter == _AttendantStockFilter.out,
              onTap: () => setState(() => _filter = _AttendantStockFilter.out),
            ),
          ),
        ]),
        const SizedBox(height: 16),
        if (products.isEmpty)
          const EmptyState(
              'No products yet. Ask the shop owner to add products.')
        else if (visible.isEmpty)
          EmptyState(
            _query.isNotEmpty
                ? 'No products match “$_query”.'
                : _filter == _AttendantStockFilter.low
                    ? 'Nothing is low right now — every product is above '
                        'its alert level.'
                    : 'No products are out of stock.',
          )
        else
          for (final p in visible)
            _productCard(context, p, openOrderProductIds.contains(p.id)),
        if (products.isNotEmpty && (lowCount > 0 || outCount > 0))
          const ShopCard(
            child: Row(children: [
              Icon(Icons.inventory_2_outlined),
              SizedBox(width: 12),
              Expanded(
                child: Text(
                    'See something Out or Low? Tap Request restock and the '
                    'shop owner will see it. Buying stock from suppliers '
                    'is handled by the owner.'),
              ),
            ]),
          ),
      ],
    );
  }
}

class _CountTile extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final bool selected;
  final VoidCallback? onTap;
  const _CountTile({
    required this.label,
    required this.value,
    this.color = DukenyiColors.primary,
    this.selected = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) => Material(
        color: selected ? color.withValues(alpha: .09) : DukenyiColors.surface,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: selected ? color : DukenyiColors.border,
                width: selected ? 1.4 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        color: color,
                        fontWeight: FontWeight.w700,
                        height: 1.1,
                      ),
                ),
                const SizedBox(height: 3),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: DukenyiColors.textSecondary,
                      ),
                ),
              ],
            ),
          ),
        ),
      );
}
