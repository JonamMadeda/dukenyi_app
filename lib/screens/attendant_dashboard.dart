import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/backup_status_store.dart';
import '../models/product.dart';
import '../models/purchase_order.dart';
import '../models/sale.dart';
import '../models/userrole.dart';
import '../repositories/shop_store.dart';
import '../theme/dukenyicolors.dart';
import '../widgets/common.dart';
import 'barcode_scanner_screen.dart';
import 'return_requests_screen.dart';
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
  final VoidCallback? onViewMySales;
  final VoidCallback? onViewHandover;

  /// Opens the Stock tab with a specific filter applied (deep links
  /// from the needs-restocking section).
  final void Function(AttendantStockFilter)? onViewStockFilter;
  final Future<void> Function()? onRefresh;

  /// "Sync now" action for the sync strip; null hides the button.
  final Future<void> Function()? onSyncNow;
  final String? operatorId;
  final String? operatorName;

  /// Shop whose cloud-backup status the sync line reports. Null in
  /// local preview/demo, where the line is hidden.
  final String? backupShopId;
  const AttendantDashboard({
    super.key,
    required this.store,
    this.onViewPos,
    this.onViewMySales,
    this.onViewHandover,
    this.onViewStockFilter,
    this.onRefresh,
    this.onSyncNow,
    this.operatorId,
    this.operatorName,
    this.backupShopId,
  });

  @override
  State<AttendantDashboard> createState() => _AttendantDashboardState();
}

const _weekdayNames = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];
const _monthNames = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

String _greetingFor(DateTime now) => now.hour < 12
    ? 'Good morning'
    : now.hour < 17
        ? 'Good afternoon'
        : 'Good evening';

String _fullDateLabel(DateTime d) =>
    '${_weekdayNames[d.weekday - 1]} ${d.day} ${_monthNames[d.month - 1]}';

class _AttendantDashboardState extends State<AttendantDashboard> {
  late final Future<BackupStatus> _backupFuture;

  @override
  void initState() {
    super.initState();
    _backupFuture = BackupStatusStore.get(shopId: widget.backupShopId);
  }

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
          if (pending > 0 && widget.onSyncNow != null)
            TextButton(
              onPressed: widget.onSyncNow,
              child: const Text('Sync now'),
            ),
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
    await shareText(
      context,
      text,
      subject: 'Dukenyi handover',
      fallbackMessage:
          'Handover copied. Paste it into a message to the shop owner.',
    );
  }

  /// Cash/M-Pesa figure inside the brown collections hero (white on
  /// primary, mirroring the owner Summary hero).
  Widget _moneyStat(BuildContext context, String label, int amount) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
                color: Colors.white70,
                fontSize: 13,
                fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              money(amount),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w700,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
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
    final onViewMySales = widget.onViewMySales;
    final onViewStockFilter = widget.onViewStockFilter;
    final onRefresh = widget.onRefresh;
    final textTheme = Theme.of(context).textTheme;
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final activity = attendantTodayActivity(store, operatorId);
    final handedOverToday = store.handovers.where((h) {
      final mine = operatorId != null
          ? h.operatorId == operatorId
          : h.operatorId == null && h.operatorName == operatorName;
      return mine &&
          h.day.year == now.year &&
          h.day.month == now.month &&
          h.day.day == now.day;
    }).firstOrNull;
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

    final low = store.products.where((p) => p.isLowStock).toList()
      ..sort((a, b) {
        final byStatus =
            (a.quantity == 0 ? 0 : 1).compareTo(b.quantity == 0 ? 0 : 1);
        if (byStatus != 0) return byStatus;
        final byQty = a.quantity.compareTo(b.quantity);
        return byQty != 0 ? byQty : a.name.compareTo(b.name);
      });

    final firstName = _firstName(operatorName);
    final greeting = _greetingFor(now);
    final list = ListView(
      physics: onRefresh == null ? null : const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          firstName != null ? '$greeting, $firstName' : greeting,
          style: textTheme.headlineSmall,
        ),
        const SizedBox(height: 4),
        Text(_fullDateLabel(now), style: textTheme.bodySmall),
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
              label: const Text('New sale')),
        ),
        const SizedBox(height: 16),
        // Collections hero — always present (even at zero) so the
        // handover figures are checkable at any point in the shift.
        Container(
          padding: const EdgeInsets.all(20),
          margin: const EdgeInsets.only(bottom: 20),
          decoration: BoxDecoration(
              color: DukenyiColors.primary,
              borderRadius: BorderRadius.circular(16)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('EXPECTED TO HAND OVER',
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
                  money(activity.cash + activity.mpesa),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 32,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.5,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              if (myToday.isEmpty) ...[
                const SizedBox(height: 6),
                const Text(
                  'No sales recorded by you yet today.',
                  style: TextStyle(color: Colors.white70, fontSize: 13),
                ),
              ],
              const SizedBox(height: 14),
              Container(height: 1, color: Colors.white24),
              const SizedBox(height: 14),
              Row(children: [
                Expanded(child: _moneyStat(context, 'Cash', activity.cash)),
                Container(width: 1, height: 38, color: Colors.white24),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 16),
                    child: _moneyStat(context, 'M-Pesa', activity.mpesa),
                  ),
                ),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: Text(
                    '${activity.salesCount} ${activity.salesCount == 1 ? 'sale' : 'sales'} · '
                    '${activity.itemCount} ${activity.itemCount == 1 ? 'item' : 'items'} sold today',
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                ),
                TextButton.icon(
                  onPressed: () => _shareHandover(context, activity),
                  icon: const Icon(Icons.share_outlined, size: 18),
                  label: const Text('Share handover'),
                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                ),
                if (handedOverToday == null && widget.onViewHandover != null)
                  FilledButton(
                    onPressed: widget.onViewHandover,
                    style: FilledButton.styleFrom(
                      backgroundColor: DukenyiColors.surface,
                      foregroundColor: DukenyiColors.primary,
                    ),
                    child: const Text('Hand over'),
                  ),
              ]),
              if (handedOverToday != null) ...[
                const SizedBox(height: 10),
                Row(children: [
                  const Icon(Icons.check_circle_outline,
                      size: 16, color: Colors.white70),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Handed over today — cash ${money(handedOverToday.declaredCash)} · ${dateLabel(handedOverToday.recordedAt)}',
                      style:
                          const TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                  ),
                ]),
              ],
            ],
          ),
        ),
        SectionHeader(
          'Needs restocking',
          actionLabel: low.isEmpty ? null : 'View list',
          onAction: low.isEmpty
              ? null
              : () =>
                  onViewStockFilter?.call(AttendantStockFilter.needsRestock),
        ),
        if (low.isEmpty)
          const ShopCard(
            child: Row(children: [
              Icon(Icons.check_circle_outline, color: DukenyiColors.success),
              SizedBox(width: 12),
              Expanded(child: Text('Nothing needs restocking right now.')),
            ]),
          )
        else
          ShopCard(
            child: Column(children: [
              for (var i = 0; i < low.take(5).length; i++) ...[
                if (i > 0) const Divider(height: 20),
                Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    onTap: () => onViewStockFilter
                        ?.call(AttendantStockFilter.needsRestock),
                    child: Row(children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(low[i].name,
                                maxLines: 1, overflow: TextOverflow.ellipsis),
                            Text(
                              low[i].quantity == 0
                                  ? 'Out of stock'
                                  : 'Only ${low[i].quantity} left',
                              style: textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      BadgeLabel(
                        low[i].quantity == 0
                            ? 'Out of stock'
                            : '${low[i].quantity} left',
                        color: low[i].quantity == 0
                            ? DukenyiColors.error
                            : DukenyiColors.accent,
                      ),
                    ]),
                  ),
                ),
              ],
            ]),
          ),
        SectionHeader(
          'Your recent sales',
          actionLabel: recent.isEmpty ? null : 'View all',
          onAction: recent.isEmpty ? null : onViewMySales,
        ),
        if (recent.isEmpty)
          ShopCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(children: [
                  Icon(Icons.receipt_long_outlined,
                      color: DukenyiColors.textSecondary),
                  SizedBox(width: 12),
                  Expanded(
                      child: Text('No sales recorded by you yet. '
                          'Sales you record will appear here.')),
                ]),
                if (onViewPos != null) ...[
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: onViewPos,
                    icon: const Icon(Icons.point_of_sale, size: 18),
                    label: const Text('New sale'),
                  ),
                ],
              ],
            ),
          )
        else
          ShopCard(
            child: Column(children: [
              for (var i = 0; i < recent.take(3).length; i++) ...[
                if (i > 0) const Divider(height: 20),
                Material(
                  type: MaterialType.transparency,
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      recent[i]
                          .items
                          .map(
                              (item) => '${item.quantity}× ${item.productName}')
                          .join(', '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                        '${dateLabel(recent[i].createdAt)} · ${recent[i].paymentMethod.label} · #${recent[i].reference}'),
                    trailing: Text(
                      money(recent[i].total),
                      style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontFeatures: [FontFeature.tabularFigures()]),
                    ),
                    onTap: () => showSaleReceipt(
                      context,
                      recent[i],
                      returnRequestLabel:
                          returnRequestStatusLabel(store, recent[i]),
                      onRequestReturn:
                          hasPendingReturnRequest(store, recent[i].id)
                              ? null
                              : () => showReturnRequestSheet(
                                    context,
                                    store,
                                    recent[i],
                                    requestedById: operatorId,
                                    requestedByName: operatorName,
                                  ),
                    ),
                  ),
                ),
              ],
            ]),
          ),
        if (topSellers.isNotEmpty) ...[
          const SectionHeader('Selling well today'),
          ShopCard(
            child: Column(children: [
              for (var i = 0; i < topSellers.take(5).length; i++) ...[
                if (i > 0) const Divider(height: 20),
                Row(children: [
                  Expanded(
                    child: Text(topSellers[i].$1,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  BadgeLabel('${topSellers[i].$2} sold',
                      color: DukenyiColors.primary),
                ]),
              ],
            ]),
          ),
        ],
      ],
    );
    return onRefresh == null
        ? list
        : RefreshIndicator(onRefresh: onRefresh, child: list);
  }
}

/// Attendant stock segments. [needsRestock] (low or out) is only used
/// as a deep-link entry filter from Home — the segment tiles select
/// All/Low/Out, and a removable chip shows the needs-restock filter.
enum AttendantStockFilter { all, low, out, needsRestock, requested }

/// Stock lookup for attendants: selling prices and quantities on hand
/// (what they need at the counter), with stock status, and a restock
/// *request* for low/out items. Costs, suppliers and actually buying
/// stock stay with the owner — a request is a zero-cost purchase order
/// the owner completes or cancels.
class AttendantStockScreen extends StatefulWidget {
  final ShopStore store;

  /// Filter applied when the page is first built (Home deep links).
  /// Changing tabs back does not reset a filter the attendant picked.
  final AttendantStockFilter initialFilter;
  const AttendantStockScreen({
    super.key,
    required this.store,
    this.initialFilter = AttendantStockFilter.all,
  });

  @override
  State<AttendantStockScreen> createState() => _AttendantStockScreenState();
}

class _AttendantStockScreenState extends State<AttendantStockScreen> {
  final _searchController = TextEditingController();
  String _query = '';
  late AttendantStockFilter _filter;

  @override
  void initState() {
    super.initState();
    _filter = widget.initialFilter;
  }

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
    } else {
      setState(() {
        _searchController.text = value.trim();
        _query = value.trim();
      });
    }
  }

  Future<void> _scanCode() async {
    final code = await showBarcodeScanner(context);
    if (code == null || !mounted) return;
    _onSearchSubmitted(code);
  }

  Future<void> _showRestockRequest(Product p) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => _RestockRequestSheet(store: widget.store, product: p),
      );

  Future<void> _showProductDetail(Product p, bool hasOpenOrder) {
    final textTheme = Theme.of(context).textTheme;
    final isOut = p.quantity == 0;
    final needsRestock = isOut || p.isLowStock;
    Widget copyableRow(String label, String value) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            SizedBox(
              width: 90,
              child: Text(label, style: textTheme.bodySmall),
            ),
            Expanded(child: Text(value)),
            IconButton(
              tooltip: 'Copy $label',
              iconSize: 18,
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: value));
                if (mounted) showSuccess(context, '$label copied.');
              },
              icon: const Icon(Icons.copy_outlined),
            ),
          ]),
        );
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(20),
          children: [
            Row(children: [
              Expanded(
                child: Text(p.name, style: textTheme.headlineSmall),
              ),
              IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.pop(sheetContext),
                icon: const Icon(Icons.close),
              ),
            ]),
            const SizedBox(height: 8),
            Text(
              money(p.sellingPrice),
              style: textTheme.titleLarge?.copyWith(
                color: DukenyiColors.primary,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 4),
            Text('Selling price', style: textTheme.bodySmall),
            const SizedBox(height: 12),
            Row(children: [
              BadgeLabel(
                isOut
                    ? 'Out of stock'
                    : p.isLowStock
                        ? 'Only ${p.quantity} left'
                        : '${p.quantity} in stock',
                color: isOut
                    ? DukenyiColors.error
                    : p.isLowStock
                        ? DukenyiColors.accent
                        : DukenyiColors.success,
              ),
              const SizedBox(width: 8),
              Text(
                isOut ? 'None on hand' : '${p.quantity} on hand',
                style: textTheme.bodySmall,
              ),
            ]),
            if (hasOpenOrder) ...[
              const SizedBox(height: 12),
              Row(children: [
                const Icon(Icons.inventory_2_outlined,
                    size: 18, color: DukenyiColors.primary),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text('Restock on order — the shop owner has it.'),
                ),
              ]),
            ],
            const Divider(height: 24),
            if (p.category != null && p.category!.trim().isNotEmpty)
              copyableRow('Category', p.category!.trim()),
            if (p.sku != null && p.sku!.trim().isNotEmpty)
              copyableRow('SKU', p.sku!.trim()),
            if (p.barcode != null && p.barcode!.trim().isNotEmpty)
              copyableRow('Barcode', p.barcode!.trim()),
            const SizedBox(height: 16),
            if (needsRestock && !hasOpenOrder)
              FilledButton.icon(
                onPressed: () {
                  Navigator.pop(sheetContext);
                  _showRestockRequest(p);
                },
                icon: const Icon(Icons.add_box_outlined),
                label: const Text('Request restock'),
              )
            else if (!needsRestock)
              Text('In stock — no restock needed right now.',
                  style: textTheme.bodySmall),
          ],
        ),
      ),
    );
  }

  Widget _requestCard(PurchaseOrder order) {
    final textTheme = Theme.of(context).textTheme;
    final (statusLabel, statusColor) = order.cancelled
        ? ('Cancelled', DukenyiColors.error)
        : order.isOpen
            ? order.receivedQuantity > 0
                ? ('Partly delivered', DukenyiColors.primary)
                : ('Requested', DukenyiColors.accent)
            : ('Delivered', DukenyiColors.success);
    return ShopCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  order.productName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  '${dateLabel(order.createdAt)} · Requested ${order.quantity}'
                  '${order.receivedQuantity > 0 ? ' · Received ${order.receivedQuantity} of ${order.quantity}' : ''}',
                  style: textTheme.bodySmall,
                ),
                if (order.note.isNotEmpty)
                  Text('“${order.note}”', style: textTheme.bodySmall),
              ],
            ),
          ),
          const SizedBox(width: 12),
          BadgeLabel(statusLabel, color: statusColor),
        ],
      ),
    );
  }

  Widget _productCard(BuildContext context, Product p, bool hasOpenOrder) {
    final textTheme = Theme.of(context).textTheme;
    final details = [
      if (p.category != null && p.category!.trim().isNotEmpty)
        p.category!.trim(),
      if (p.sku != null && p.sku!.trim().isNotEmpty) 'SKU ${p.sku!.trim()}',
    ].join(' · ');
    return ShopCard(
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: () => _showProductDetail(p, hasOpenOrder),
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
                            onPressed: () {
                              _showRestockRequest(p);
                            },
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
        ),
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

    // Restock requests raised by attendants (zero-cost orders the
    // owner fulfils), newest first, with live status per request.
    final attendantRequests = widget.store.purchaseOrders
        .where((o) => o.actorRole == 'attendant')
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final visibleRequests = attendantRequests.where((o) {
      if (_query.isEmpty) return true;
      final q = _query.toLowerCase();
      return o.productName.toLowerCase().contains(q) ||
          o.note.toLowerCase().contains(q);
    }).toList();

    final visible = products.where((p) {
      if (!_matchesQuery(p)) return false;
      return switch (_filter) {
        AttendantStockFilter.all => true,
        AttendantStockFilter.low => p.quantity > 0 && p.isLowStock,
        AttendantStockFilter.out => p.quantity == 0,
        AttendantStockFilter.needsRestock => p.isLowStock,
        AttendantStockFilter.requested => false,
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
      padding: const EdgeInsets.all(20),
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
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Scan barcode',
                  onPressed: _scanCode,
                  icon: const Icon(Icons.qr_code_scanner),
                ),
                if (_query.isNotEmpty)
                  IconButton(
                    tooltip: 'Clear search',
                    onPressed: () => setState(() {
                      _searchController.clear();
                      _query = '';
                    }),
                    icon: const Icon(Icons.close),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: _CountTile(
              label: 'All',
              value: '${products.length}',
              selected: _filter == AttendantStockFilter.all,
              onTap: () => setState(() => _filter = AttendantStockFilter.all),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _CountTile(
              label: 'Low',
              value: '$lowCount',
              color: DukenyiColors.accent,
              selected: _filter == AttendantStockFilter.low,
              onTap: () => setState(() => _filter = AttendantStockFilter.low),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _CountTile(
              label: 'Out',
              value: '$outCount',
              color: DukenyiColors.error,
              selected: _filter == AttendantStockFilter.out,
              onTap: () => setState(() => _filter = AttendantStockFilter.out),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _CountTile(
              label: 'Requested',
              value: '${attendantRequests.length}',
              color: DukenyiColors.primary,
              selected: _filter == AttendantStockFilter.requested,
              onTap: () =>
                  setState(() => _filter = AttendantStockFilter.requested),
            ),
          ),
        ]),
        if (_filter == AttendantStockFilter.needsRestock) ...[
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: InputChip(
              label: const Text('Needs restocking'),
              onDeleted: () =>
                  setState(() => _filter = AttendantStockFilter.all),
            ),
          ),
        ],
        const SizedBox(height: 16),
        if (products.isEmpty)
          const EmptyState(
              'No products yet. Ask the shop owner to add products.')
        else if (_filter == AttendantStockFilter.requested)
          if (visibleRequests.isEmpty)
            EmptyState(
              _query.isNotEmpty
                  ? 'No restock requests match “$_query”.'
                  : 'No restock requests yet. When something is low or '
                      'out, tap Request restock on it and its status will '
                      'show here.',
            )
          else
            for (final order in visibleRequests) _requestCard(order)
        else if (visible.isEmpty)
          EmptyState(
            _query.isNotEmpty
                ? 'No products match “$_query”.'
                : _filter == AttendantStockFilter.needsRestock
                    ? 'Nothing needs restocking right now.'
                    : _filter == AttendantStockFilter.low
                        ? 'Nothing is low right now — every product is above '
                            'its alert level.'
                        : 'No products are out of stock.',
          )
        else
          for (final p in visible)
            _productCard(context, p, openOrderProductIds.contains(p.id)),
        if (products.isNotEmpty &&
            _filter != AttendantStockFilter.requested &&
            (lowCount > 0 || outCount > 0))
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

/// Attendant restock request: editable quantity (suggested to reach
/// the reorder target) plus an optional note for the owner. Creates a
/// zero-cost purchase order the owner completes or cancels; its status
/// then shows in the Stock tab's Requested segment.
class _RestockRequestSheet extends StatefulWidget {
  final ShopStore store;
  final Product product;
  const _RestockRequestSheet({required this.store, required this.product});

  @override
  State<_RestockRequestSheet> createState() => _RestockRequestSheetState();
}

class _RestockRequestSheetState extends State<_RestockRequestSheet> {
  late final TextEditingController _quantityController;
  final _noteController = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final p = widget.product;
    final needed = p.reorderTarget - p.quantity;
    final suggested = needed > 0 ? needed : p.reorderTarget;
    _quantityController =
        TextEditingController(text: '${suggested > 0 ? suggested : 1}');
  }

  @override
  void dispose() {
    _quantityController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final quantity = int.tryParse(_quantityController.text.trim());
    if (quantity == null || quantity <= 0) {
      setState(() => _error = 'Enter a quantity greater than zero.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      widget.store.createPurchaseOrder(
        widget.product.id,
        'To be confirmed by owner',
        quantity,
        0,
        actorRole: 'attendant',
        note: _noteController.text,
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
    final saved = await persistChanges(
      context,
      widget.store,
      successMessage:
          'Restock requested for ${widget.product.name}. The shop owner will see it.',
    );
    if (!mounted) return;
    if (saved) {
      Navigator.pop(context, true);
    } else {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.product;
    final textTheme = Theme.of(context).textTheme;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
            20, 12, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(
                child: Text('Request restock', style: textTheme.headlineSmall),
              ),
              IconButton(
                tooltip: 'Close',
                onPressed: _busy ? null : () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ]),
            Text(p.name, style: textTheme.titleMedium),
            Text(
              p.quantity == 0
                  ? 'Out of stock right now'
                  : '${p.quantity} on hand',
              style: textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _quantityController,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onChanged: (_) => setState(() => _error = null),
              decoration: const InputDecoration(
                labelText: 'Quantity needed',
                helperText: 'Suggested amount to bring stock back up. '
                    'The owner confirms the final order.',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _noteController,
              enabled: !_busy,
              maxLength: 200,
              maxLines: 2,
              onChanged: (_) => setState(() => _error = null),
              decoration: const InputDecoration(
                labelText: 'Note for the owner (optional)',
                hintText: 'e.g. A customer is waiting for this',
                counterText: '',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: const TextStyle(color: DukenyiColors.error)),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy ? null : _submit,
              child: Text(_busy ? 'Sending…' : 'Send request'),
            ),
          ],
        ),
      ),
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
