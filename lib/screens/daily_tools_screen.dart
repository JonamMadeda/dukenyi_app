import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../data/backup_status_store.dart';
import '../data/shop_backup.dart';
import '../data/shop_csv.dart';
import '../data/shop_export_archive.dart';
import '../models/product.dart';
import '../models/userrole.dart';
import '../neon/neon_api.dart';
import '../repositories/persistent_shop_store.dart';
import '../repositories/shop_store.dart';
import '../sync/shop_sync_service.dart';
import '../widgets/common.dart';

String _day(DateTime d) => '${d.day}/${d.month}/${d.year}';
String _signed(int value) => value > 0 ? '+$value' : '$value';
DateTime _date(DateTime d) => DateTime(d.year, d.month, d.day);

// The shop-tools hub page itself lives in shop_tools_screen.dart
// (ShopToolsScreen, opened from the top-bar menu); this file holds the
// individual tool pages it links to.

class RestockChecklistScreen extends StatefulWidget {
  final ShopStore store;
  const RestockChecklistScreen({super.key, required this.store});
  @override
  State<RestockChecklistScreen> createState() => _RestockChecklistScreenState();
}

class _RestockChecklistScreenState extends State<RestockChecklistScreen> {
  late final List<Product> products;
  final quantities = <String, TextEditingController>{};
  final supplier = TextEditingController();
  final selected = <String>{};
  DateTime? expectedAt;
  bool orderRecorded = false;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    final incoming = <String, int>{};
    for (final order in widget.store.purchaseOrders.where((o) => o.isOpen)) {
      incoming.update(
        order.productId,
        (value) => value + order.outstandingQuantity,
        ifAbsent: () => order.outstandingQuantity,
      );
    }
    products = widget.store.products
        .where((p) =>
            p.isLowStock &&
            p.quantity + (incoming[p.id] ?? 0) <= p.lowStockThreshold)
        .toList()
      ..sort((a, b) => a.quantity.compareTo(b.quantity));
    for (final p in products) {
      quantities[p.id] = TextEditingController(
          text: '${p.reorderTarget - p.quantity - (incoming[p.id] ?? 0)}');
      selected.add(p.id);
    }
  }

  @override
  void dispose() {
    supplier.dispose();
    for (final c in quantities.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> createOrders() async {
    if (busy) return;
    if (!orderRecorded) {
      final amounts = {
        for (final id in selected)
          id: int.tryParse(quantities[id]!.text.trim()) ?? 0
      };
      if (supplier.text.trim().isEmpty ||
          amounts.isEmpty ||
          amounts.values.any((n) => n <= 0)) {
        showMessage(context, 'Enter a supplier and positive order quantities.');
        return;
      }
      final current = {for (final p in widget.store.products) p.id: p};
      if (amounts.keys.any((id) => !current.containsKey(id))) {
        showMessage(context, 'Products changed. Reopen the checklist.');
        return;
      }
      for (final entry in amounts.entries) {
        widget.store.createPurchaseOrder(
          entry.key,
          supplier.text,
          entry.value,
          current[entry.key]!.buyingPrice,
          expectedAt: expectedAt,
        );
      }
      orderRecorded = true;
    }
    setState(() => busy = true);
    // No successMessage here: on save this screen pops, and the Shop
    // Tools hub shows the confirmation from its own context instead
    // (which also covers a later successful Retry save).
    final saved = await persistChanges(context, widget.store);
    if (!mounted) return;
    setState(() => busy = false);
    if (saved) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Restock checklist')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          const Text(
              'Suggestions fill the gap to each target after existing orders. Creating an order does not increase on-hand stock; record deliveries from Purchase Orders as goods arrive.'),
          const SizedBox(height: 12),
          if (products.isEmpty)
            const EmptyState('No products need restocking.'),
          for (final p in products)
            ShopCard(
                child: Column(children: [
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: selected.contains(p.id),
                onChanged: orderRecorded
                    ? null
                    : (v) => setState(() {
                          if (v == true) {
                            selected.add(p.id);
                          } else {
                            selected.remove(p.id);
                          }
                        }),
                title: Text(p.name),
                subtitle: Text(
                    '${p.quantity} on hand · level ${p.lowStockThreshold}'),
              ),
              TextField(
                controller: quantities[p.id],
                enabled: !orderRecorded && selected.contains(p.id),
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Quantity to order',
                ),
              ),
            ])),
        ]),
        bottomNavigationBar: products.isEmpty
            ? null
            : SafeArea(
                child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton.icon(
                          onPressed: !orderRecorded
                              ? () async {
                                  final today = DateTime.now();
                                  final date = await showDatePicker(
                                    context: context,
                                    initialDate: expectedAt ??
                                        today.add(const Duration(days: 7)),
                                    firstDate: DateTime(
                                        today.year, today.month, today.day),
                                    lastDate: DateTime(today.year + 5),
                                  );
                                  if (date != null && mounted) {
                                    setState(() => expectedAt = date);
                                  }
                                }
                              : null,
                          icon: const Icon(Icons.event_outlined),
                          label: Text(expectedAt == null
                              ? 'Set expected delivery date'
                              : 'Expected ${_day(expectedAt!)}'),
                        ),
                        TextField(
                          controller: supplier,
                          enabled: !orderRecorded,
                          decoration: const InputDecoration(
                            labelText: 'Supplier (for purchase order)',
                          ),
                        ),
                        const SizedBox(height: 8),
                        FilledButton(
                          onPressed: busy ? null : createOrders,
                          child: Text(orderRecorded
                              ? 'Retry order save'
                              : 'Create purchase order'),
                        ),
                      ],
                    )),
              ),
      );
}

class StockCountScreen extends StatefulWidget {
  final ShopStore store;
  final ShopSyncService? syncService;
  const StockCountScreen({super.key, required this.store, this.syncService});
  @override
  State<StockCountScreen> createState() => _StockCountScreenState();
}

enum _CountFilter { all, low, out, selected }

class _StockCountScreenState extends State<StockCountScreen> {
  late List<Product> products;
  final counts = <String, TextEditingController>{};
  final selected = <String>{};
  final _searchController = TextEditingController();
  String _query = '';
  String? _category;
  _CountFilter _filter = _CountFilter.all;
  bool recorded = false;
  bool busy = false;
  bool syncing = false;

  @override
  void initState() {
    super.initState();
    _loadProducts();
  }

  void _loadProducts() {
    products = widget.store.products;
    for (final p in products) {
      counts.putIfAbsent(
          p.id, () => TextEditingController(text: '${p.quantity}'));
      if (!selected.contains(p.id)) {
        counts[p.id]!.text = '${p.quantity}';
      }
    }
  }

  Future<void> _syncBeforeCount() async {
    final sync = widget.syncService;
    if (sync == null || syncing || recorded) return;
    setState(() => syncing = true);
    try {
      final status = await sync.syncNow();
      if (!mounted) return;
      _loadProducts();
      if (status.isSynced) {
        showSuccess(context, 'Stock synced with cloud.');
      } else {
        showMessage(context, status.message ?? 'Could not reach cloud sync.');
      }
    } finally {
      if (mounted) setState(() => syncing = false);
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    for (final c in counts.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// Name, SKU, barcode and category are all searchable identifiers.
  bool _matchesQuery(Product p) {
    if (_query.isEmpty) return true;
    final q = _query.toLowerCase();
    return p.name.toLowerCase().contains(q) ||
        (p.sku?.toLowerCase().contains(q) ?? false) ||
        (p.barcode?.toLowerCase().contains(q) ?? false) ||
        (p.category?.toLowerCase().contains(q) ?? false);
  }

  List<Product> _visibleProducts(String? activeCategory) => products.where((p) {
        if (!_matchesQuery(p)) return false;
        if (activeCategory != null && p.category?.trim() != activeCategory) {
          return false;
        }
        return switch (_filter) {
          _CountFilter.all => true,
          _CountFilter.low => p.quantity > 0 && p.isLowStock,
          _CountFilter.out => p.quantity == 0,
          _CountFilter.selected => selected.contains(p.id),
        };
      }).toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  Future<void> save() async {
    if (busy) return;
    if (!recorded) {
      final actual = {
        for (final id in selected)
          id: int.tryParse(counts[id]!.text.trim()) ?? -1
      };
      final expected = {
        for (final p in products.where((p) => selected.contains(p.id)))
          p.id: p.quantity
      };
      try {
        widget.store.recordStockCount(actual, expected);
        recorded = true;
      } on ArgumentError catch (e) {
        showMessage(context, e.message.toString());
        return;
      }
    }
    setState(() => busy = true);
    // No successMessage here: on save this screen pops, and the Shop
    // Tools hub shows the confirmation from its own context instead
    // (which also covers a later successful Retry save).
    final saved = await persistChanges(context, widget.store);
    if (!mounted) return;
    setState(() => busy = false);
    if (saved) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final categories = <String>{
      for (final p in products)
        if (p.category != null && p.category!.trim().isNotEmpty)
          p.category!.trim(),
    }.toList()
      ..sort();
    final activeCategory =
        _category != null && categories.contains(_category) ? _category : null;
    final visible = _visibleProducts(activeCategory);
    return Scaffold(
      appBar: AppBar(title: const Text('Stock count')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const Text(
            'Select the products you physically counted. Saving updates their stock quantities.'),
        if (widget.syncService != null) ...[
          const SizedBox(height: 12),
          ShopCard(
            child: Row(
              children: [
                const Icon(Icons.sync, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    widget.syncService!.status.lastPushAt == null
                        ? 'Sync before counting stock so offline sales from other devices are included.'
                        : 'Last synced ${dateLabel(widget.syncService!.status.lastPushAt!.toLocal())}. Sync before counting if other devices sold offline.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                TextButton(
                  onPressed: (syncing || recorded) ? null : _syncBeforeCount,
                  child: Text(syncing ? 'Syncing…' : 'Sync'),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        if (products.isNotEmpty) ...[
          TextField(
            controller: _searchController,
            enabled: !recorded,
            onChanged: (value) => setState(() => _query = value.trim()),
            decoration: InputDecoration(
              hintText: 'Search name, SKU or barcode',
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
          if (categories.isNotEmpty)
            DropdownButtonFormField<String?>(
              initialValue: activeCategory,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Category',
                prefixIcon: Icon(Icons.sell_outlined),
              ),
              items: [
                const DropdownMenuItem<String?>(
                    value: null, child: Text('All categories')),
                for (final c in categories)
                  DropdownMenuItem<String?>(value: c, child: Text(c)),
              ],
              onChanged: recorded
                  ? null
                  : (value) => setState(() => _category = value),
            ),
          const SizedBox(height: 12),
          Wrap(spacing: 8, children: [
            for (final entry in [
              (_CountFilter.all, 'All'),
              (_CountFilter.low, 'Low stock'),
              (_CountFilter.out, 'Out of stock'),
              (_CountFilter.selected, 'Selected only'),
            ])
              ChoiceChip(
                label: Text(entry.$2),
                selected: _filter == entry.$1,
                onSelected:
                    recorded ? null : (_) => setState(() => _filter = entry.$1),
              ),
          ]),
          const SizedBox(height: 8),
          Text(
            '${visible.length} of ${products.length} products shown · '
            '${selected.length} selected',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
        ],
        if (products.isEmpty)
          const EmptyState('Add products before counting stock.')
        else if (visible.isEmpty)
          const EmptyState('No products match your search or filters.'),
        for (final p in visible)
          ShopCard(
              child: Column(children: [
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: selected.contains(p.id),
              onChanged: recorded
                  ? null
                  : (v) => setState(() {
                        if (v == true) {
                          selected.add(p.id);
                        } else {
                          selected.remove(p.id);
                        }
                      }),
              title: Text(p.name),
              subtitle: Text(
                'Expected ${p.quantity}'
                '${p.sku == null ? '' : ' · SKU ${p.sku}'}'
                '${p.category == null ? '' : ' · ${p.category}'}',
              ),
            ),
            TextField(
              controller: counts[p.id],
              enabled: !recorded && selected.contains(p.id),
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                  labelText: 'Counted quantity',
                  helperText: selected.contains(p.id) &&
                          int.tryParse(counts[p.id]!.text) != null
                      ? 'Difference ${_signed(int.parse(counts[p.id]!.text) - p.quantity)}'
                      : null),
            ),
          ])),
        const SizedBox(height: 16),
        Text('Past counts', style: Theme.of(context).textTheme.titleLarge),
        if (widget.store.stockCounts.isEmpty)
          const EmptyState('No counts recorded yet.'),
        for (final c in widget.store.stockCounts)
          ShopCard(
              child: ExpansionTile(
            title: Text(_day(c.date)),
            subtitle: Text('${c.lines.length} products · ${c.actorRole}'),
            children: [
              for (final l in c.lines)
                ListTile(
                    title: Text(l.productName),
                    subtitle: Text(
                        'Expected ${l.expected} · counted ${l.actual} · ${_signed(l.difference)}')),
            ],
          )),
      ]),
      bottomNavigationBar: products.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: FilledButton(
                    onPressed: busy ? null : save,
                    child: Text(recorded
                        ? 'Retry saving'
                        : selected.isEmpty
                            ? 'Save stock count'
                            : 'Save stock count (${selected.length} selected)'),
                  )),
            ),
    );
  }
}

class DailyClosingScreen extends StatefulWidget {
  final ShopStore store;
  const DailyClosingScreen({super.key, required this.store});
  @override
  State<DailyClosingScreen> createState() => _DailyClosingScreenState();
}

class _DailyClosingScreenState extends State<DailyClosingScreen> {
  DateTime day = _date(DateTime.now());
  final cash = TextEditingController();
  final mpesa = TextEditingController();
  bool recorded = false;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    loadDay();
  }

  void loadDay() {
    final existing =
        widget.store.closings.where((c) => _date(c.day) == day).firstOrNull;
    cash.text = existing?.actualCash.toString() ?? '';
    mpesa.text = existing?.actualMpesa.toString() ?? '';
  }

  @override
  void dispose() {
    cash.dispose();
    mpesa.dispose();
    super.dispose();
  }

  Future<void> chooseDay() async {
    final picked = await showDatePicker(
        context: context,
        initialDate: day,
        firstDate: DateTime(2000),
        lastDate: DateTime.now());
    if (picked == null || !mounted) return;
    setState(() {
      day = _date(picked);
      loadDay();
    });
  }

  (int, int) get expected {
    var c = 0, m = 0;
    for (final s in widget.store.sales
        .where((s) => !s.voided && _date(s.createdAt) == day)) {
      if (s.paymentMethod == PaymentMethod.cash) {
        c += s.total;
      } else {
        m += s.total;
      }
    }
    for (final saleReturn
        in widget.store.saleReturns.where((r) => _date(r.createdAt) == day)) {
      if (saleReturn.refundMethod == PaymentMethod.cash) {
        c -= saleReturn.refundTotal;
      } else {
        m -= saleReturn.refundTotal;
      }
    }
    return (c, m);
  }

  Future<void> save() async {
    if (busy) return;
    if (!recorded) {
      final c = int.tryParse(cash.text.trim()),
          m = int.tryParse(mpesa.text.trim());
      if (c == null || m == null || c < 0 || m < 0) {
        showMessage(context, 'Enter both totals, using 0 where needed.');
        return;
      }
      widget.store.recordClosing(day, c, m);
      recorded = true;
    }
    setState(() => busy = true);
    // No successMessage here: on save this screen pops, and the Shop
    // Tools hub shows the confirmation from its own context instead
    // (which also covers a later successful Retry save).
    final saved = await persistChanges(context, widget.store);
    if (!mounted) return;
    setState(() => busy = false);
    if (saved) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final (c, m) = expected;
    return Scaffold(
      appBar: AppBar(title: const Text('Daily closing')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        OutlinedButton.icon(
            onPressed: recorded ? null : chooseDay,
            icon: const Icon(Icons.calendar_today),
            label: Text(_day(day))),
        const SizedBox(height: 12),
        const Text(
            'Enter the collections actually received for the day. Expected amounts use recorded sales less recorded refunds; they exclude any opening cash float.'),
        const SizedBox(height: 12),
        for (final entry in [(cash, 'Cash', c), (mpesa, 'M-Pesa', m)])
          ShopCard(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text('${entry.$2} · expected ${money(entry.$3)}'),
                TextField(
                    controller: entry.$1,
                    enabled: !recorded,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setState(() {}),
                    decoration:
                        InputDecoration(labelText: 'Actual ${entry.$2}')),
                if (int.tryParse(entry.$1.text) != null)
                  Text(
                      'Difference ${money(int.parse(entry.$1.text) - entry.$3)}'),
              ])),
        const SizedBox(height: 16),
        Text('Closing history', style: Theme.of(context).textTheme.titleLarge),
        if (widget.store.closings.isEmpty)
          const EmptyState('No closings recorded yet.'),
        for (final closing in widget.store.closings)
          ShopCard(
              child: ListTile(
                  title: Text(_day(closing.day)),
                  subtitle: Text(
                      'Cash difference ${money(closing.cashDifference)} · M-Pesa difference ${money(closing.mpesaDifference)}'))),
        const SizedBox(height: 16),
        Text('Attendant handovers',
            style: Theme.of(context).textTheme.titleLarge),
        if (widget.store.handovers.where((h) => _date(h.day) == day).isEmpty)
          const EmptyState('No attendant handovers for this day.'),
        for (final handover
            in widget.store.handovers.where((h) => _date(h.day) == day))
          ShopCard(
            child: ListTile(
              title: Text(
                  '${handover.operatorName ?? 'Attendant'} · cash ${money(handover.declaredCash)}'),
              subtitle: Text(
                'Expected till ${money(handover.expectedTillCash)} '
                '(sales ${money(handover.expectedCash)} + float ${money(handover.openingFloat)}) · '
                'difference ${_signed(handover.cashDifference)}'
                '${handover.note.isEmpty ? '' : ' · “${handover.note}”'}',
              ),
            ),
          ),
      ]),
      bottomNavigationBar: SafeArea(
          child: Padding(
              padding: const EdgeInsets.all(12),
              child: FilledButton(
                  onPressed: busy ? null : save,
                  child: Text(recorded ? 'Retry saving' : 'Save closing')))),
    );
  }
}

class ProductPerformanceScreen extends StatefulWidget {
  final ShopStore store;
  const ProductPerformanceScreen({super.key, required this.store});
  @override
  State<ProductPerformanceScreen> createState() =>
      _ProductPerformanceScreenState();
}

class _ProductPerformanceScreenState extends State<ProductPerformanceScreen> {
  int days = 30;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day - days + 1);
    final units = <String, int>{};
    final revenue = <String, int>{};
    for (final sale in widget.store.sales
        .where((s) => !s.voided && !s.createdAt.isBefore(start))) {
      for (final item in sale.items) {
        units.update(item.productId, (v) => v + item.quantity,
            ifAbsent: () => item.quantity);
        revenue.update(item.productId, (v) => v + item.total,
            ifAbsent: () => item.total);
      }
    }
    for (final saleReturn in widget.store.saleReturns
        .where((r) => !r.createdAt.isBefore(start))) {
      for (final item in saleReturn.items) {
        units.update(
          item.productId,
          (value) => value - item.quantity,
          ifAbsent: () => -item.quantity,
        );
        revenue.update(
          item.productId,
          (value) => value - item.refundAmount,
          ifAbsent: () => -item.refundAmount,
        );
      }
    }
    final products = widget.store.products.toList();
    int compare(Product a, Product b) {
      final result = (units[a.id] ?? 0).compareTo(units[b.id] ?? 0);
      return result == 0 ? a.name.compareTo(b.name) : result;
    }

    final least = [...products]..sort(compare);
    final most = [...products]..sort((a, b) => compare(b, a));
    return Scaffold(
      appBar: AppBar(title: const Text('Product performance')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Wrap(spacing: 8, children: [
          for (final n in [7, 30])
            ChoiceChip(
                label: Text('Last $n days'),
                selected: days == n,
                onSelected: (_) => setState(() => days = n)),
        ]),
        const SizedBox(height: 16),
        if (products.isEmpty) const EmptyState('No products yet.'),
        for (final section in [
          ('Most sold', most.where((p) => (units[p.id] ?? 0) > 0)),
          ('Least sold', least)
        ]) ...[
          Text(section.$1, style: Theme.of(context).textTheme.titleLarge),
          if (section.$2.isEmpty) const EmptyState('No sales in this period.'),
          for (final p in section.$2.take(5))
            ShopCard(
                child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(p.name),
                    subtitle: Text(money(revenue[p.id] ?? 0)),
                    trailing: Text('${units[p.id] ?? 0} sold'))),
          const SizedBox(height: 16),
        ],
      ]),
    );
  }
}

class BackupScreen extends StatefulWidget {
  final ShopStore store;
  final ShopSyncService? syncService;
  final String? shopId;
  final bool demoData;
  const BackupScreen({
    super.key,
    required this.store,
    this.syncService,
    this.shopId,
    this.demoData = false,
  });
  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  bool busy = false;
  List<LocalBackupInfo> _localBackups = const [];
  List<NeonSnapshotVersion>? _cloudVersions;
  bool _cloudLoadFailed = false;
  BackupStatus _prefs = const BackupStatus();

  PersistentShopStore? get _persistent => widget.store is PersistentShopStore
      ? widget.store as PersistentShopStore
      : null;

  @override
  void initState() {
    super.initState();
    widget.syncService?.addListener(_onSyncChanged);
    _load();
  }

  @override
  void dispose() {
    widget.syncService?.removeListener(_onSyncChanged);
    super.dispose();
  }

  void _onSyncChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    final prefs = await BackupStatusStore.get(shopId: widget.shopId);
    final local = _persistent == null
        ? const <LocalBackupInfo>[]
        : await _persistent!.listLocalBackups();
    List<NeonSnapshotVersion>? cloud;
    var cloudFailed = false;
    if (widget.syncService != null) {
      try {
        cloud = await widget.syncService!.listCloudVersions(limit: 200);
      } catch (_) {
        cloudFailed = true;
      }
    }
    if (!mounted) return;
    setState(() {
      _prefs = prefs;
      _localBackups = local;
      _cloudVersions = cloud;
      _cloudLoadFailed = cloudFailed;
    });
  }

  String _when(DateTime? d) {
    if (d == null) return 'Never';
    final hh = d.hour.toString().padLeft(2, '0');
    final mm = d.minute.toString().padLeft(2, '0');
    return '${_day(d)} $hh:$mm';
  }

  String get _kind => widget.demoData ? 'demo' : 'live';

  Future<void> backupPhone() async {
    final persistent = _persistent;
    if (persistent == null || busy) return;
    setState(() => busy = true);
    try {
      await persistent.createLocalBackup(reason: 'manual');
      await _load();
      if (mounted) showSuccess(context, 'Backup saved on this phone.');
    } catch (_) {
      if (mounted) showMessage(context, 'Could not save the phone backup.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> backupCloud() async {
    final sync = widget.syncService;
    if (sync == null || busy) return;
    setState(() => busy = true);
    try {
      final status =
          await sync.syncNow(forceSnapshot: true, manualSnapshot: true);
      await _load();
      if (!mounted) return;
      if (status.isSynced) {
        showSuccess(context, 'Cloud backup is up to date.');
      } else {
        showMessage(context, status.message ?? 'Cloud backup is waiting.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> exportCsv() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final day = _date(DateTime.now()).toIso8601String().substring(0, 10);
      final file = await FilePicker.saveFile(
          fileName: 'dukenyi-$_kind-sales-$day.csv',
          bytes: utf8.encode(salesLedgerCsv(widget.store.exportSnapshot())),
          mimeType: 'text/csv');
      if (mounted && file != null) {
        showSuccess(context, 'Sales spreadsheet saved.');
      }
    } catch (_) {
      if (mounted) showMessage(context, 'Could not save the spreadsheet.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> exportExpensesCsv() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final day = _date(DateTime.now()).toIso8601String().substring(0, 10);
      final file = await FilePicker.saveFile(
          fileName: 'dukenyi-$_kind-expenses-$day.csv',
          bytes: utf8.encode(expensesCsv(widget.store.exportSnapshot())),
          mimeType: 'text/csv');
      if (mounted && file != null) {
        showSuccess(context, 'Expenses spreadsheet saved.');
      }
    } catch (_) {
      if (mounted) showMessage(context, 'Could not save the spreadsheet.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<String?> _promptExportPassphrase() async {
    final controller = TextEditingController();
    // Dispose only after the dialog route has finished leaving the
    // tree (see stock_screen edit()): the popped future completes
    // before the exit animation, while the field is still mounted.
    ModalRoute<dynamic>? dialogRoute;
    final result = await showDialog<String?>(
      context: context,
      builder: (dialogContext) => Builder(
        builder: (innerContext) {
          dialogRoute ??= ModalRoute.of(innerContext);
          return AlertDialog(
            title: const Text('Protect exported file?'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Optional: enter a passphrase to lock this file with AES '
                  'encryption, or leave blank to export an unlocked file.',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Passphrase (optional)',
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, null),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, controller.text),
                child: const Text('Continue'),
              ),
            ],
          );
        },
      ),
    );
    await dialogRoute?.completed;
    controller.dispose();
    return result;
  }

  Future<String?> _promptRestorePassphrase() async {
    final controller = TextEditingController();
    // Dispose only after the dialog route has finished leaving the
    // tree (see stock_screen edit()): the popped future completes
    // before the exit animation, while the field is still mounted.
    ModalRoute<dynamic>? dialogRoute;
    final result = await showDialog<String?>(
      context: context,
      builder: (dialogContext) => Builder(
        builder: (innerContext) {
          dialogRoute ??= ModalRoute.of(innerContext);
          return AlertDialog(
            title: const Text('Enter backup passphrase'),
            content: TextField(
              controller: controller,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Passphrase'),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, null),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, controller.text),
                child: const Text('Unlock'),
              ),
            ],
          );
        },
      ),
    );
    await dialogRoute?.completed;
    controller.dispose();
    return result;
  }

  Future<void> exportAllData() async {
    if (busy) return;
    final passphrase = await _promptExportPassphrase();
    if (passphrase == null || !mounted) return;
    setState(() => busy = true);
    try {
      final day = _date(DateTime.now()).toIso8601String().substring(0, 10);
      final snapshot = widget.store.exportSnapshot();
      final backupBytes = ShopBackup.encode(
        snapshot,
        shopId: widget.shopId,
        sourceDatabase: _kind,
      );
      final bytes = shopDataExportArchive(
        snapshot,
        backupBytes: backupBytes,
        passphrase: passphrase,
      );
      final file = await FilePicker.saveFile(
        fileName: 'dukenyi-$_kind-all-data-$day.zip',
        bytes: bytes,
        mimeType: 'application/zip',
      );
      if (file != null) {
        await BackupStatusStore.recordExport(DateTime.now());
        await _load();
      }
      if (mounted && file != null) {
        showSuccess(context, 'Complete data archive saved.');
      }
    } catch (_) {
      if (mounted) showMessage(context, 'Could not export the data archive.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// After a manual restore on this device, publish the restored records
  /// as a replacement generation so other devices adopt them instead of
  /// resurrecting pre-restore records. Best-effort: owners only (the
  /// server rejects attendant replacements), and the local restore has
  /// already succeeded if publishing fails.
  Future<void> _publishRestored() async {
    final sync = widget.syncService;
    if (sync == null) return;
    try {
      await sync.publishReplacement();
    } catch (_) {}
  }

  Future<bool> _confirm({
    required String title,
    required String content,
    String action = 'Restore',
  }) async {
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
              title: Text(title),
              content: Text(content),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Cancel')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(action)),
              ],
            ));
    return confirmed == true;
  }

  Future<void> export() async {
    if (busy) return;
    final passphrase = await _promptExportPassphrase();
    if (passphrase == null || !mounted) return;
    setState(() => busy = true);
    try {
      final day = _date(DateTime.now()).toIso8601String().substring(0, 10);
      final file = await FilePicker.saveFile(
          fileName: 'dukenyi-$_kind-$day.json',
          bytes: ShopBackup.encode(
            widget.store.exportSnapshot(),
            shopId: widget.shopId,
            sourceDatabase: _kind,
            passphrase: passphrase,
          ),
          mimeType: 'application/json');
      if (file != null) {
        await BackupStatusStore.recordExport(DateTime.now());
        await _load();
      }
      if (mounted && file != null) showSuccess(context, 'Backup saved.');
    } catch (_) {
      if (mounted) showMessage(context, 'Could not save the backup.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> restoreLocal(LocalBackupInfo backup) async {
    final persistent = _persistent;
    if (persistent == null || busy) return;
    final confirmed = await _confirm(
      title: 'Restore this phone backup?',
      content: 'Taken ${_when(backup.createdAt)} (${backup.reason}) with '
          '${backup.products} products and ${backup.sales} sales. '
          'Current records are backed up first, then replaced.',
    );
    if (!confirmed || !mounted) return;
    setState(() => busy = true);
    try {
      await persistent.restoreLocalBackup(backup.key);
      await _publishRestored();
      await _load();
      if (mounted) showSuccess(context, 'Shop records restored.');
    } catch (_) {
      if (mounted) showMessage(context, 'Could not restore that backup.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> restoreCloud(NeonSnapshotVersion version) async {
    final sync = widget.syncService;
    if (sync == null || busy) return;
    final confirmed = await _confirm(
      title: 'Restore this cloud backup?',
      content: 'Taken ${_when(version.createdAt)} with '
          '${version.products} products and ${version.sales} sales. '
          'Current records are backed up on this phone first. Other '
          'devices will adopt the restored records at their next sync.',
    );
    if (!confirmed || !mounted) return;
    setState(() => busy = true);
    try {
      await sync.restoreCloudVersion(version.id);
      await _load();
      if (mounted) showSuccess(context, 'Shop records restored from cloud.');
    } on FormatException catch (e) {
      if (mounted) showMessage(context, e.message);
    } catch (_) {
      if (mounted) showMessage(context, 'Could not restore that cloud backup.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> restore() async {
    setState(() => busy = true);
    try {
      final file = await FilePicker.pickFile(
          type: FileType.custom, allowedExtensions: ['json']);
      if (file == null || !mounted) return;
      final rawBytes = await file.readAsBytes();
      String? passphrase;
      if (ShopBackup.isEncrypted(rawBytes)) {
        if (!mounted) return;
        passphrase = await _promptRestorePassphrase();
        if (passphrase == null || !mounted) return;
      }
      final decoded = ShopBackup.decodeWithInfo(
        rawBytes,
        passphrase: passphrase,
      );
      final snapshot = decoded.snapshot;
      if (!mounted) return;
      final warnings = <String>[
        if (decoded.info.shopId != null &&
            widget.shopId != null &&
            decoded.info.shopId != widget.shopId)
          'Warning: this backup belongs to a different shop.',
        if (decoded.info.sourceDatabase != null &&
            decoded.info.sourceDatabase != _kind)
          'Warning: this is a ${decoded.info.sourceDatabase} backup, but '
              'you are using $_kind data.',
        if (decoded.info.legacyWithoutExpenses)
          'Warning: this is a very old backup format that has no expense '
              'records. Expenses from that time cannot be restored from '
              'this file.',
      ];
      final warningsText = warnings.isEmpty ? '' : '\n\n${warnings.join('\n')}';
      final confirmed = await _confirm(
          title: 'Replace shop records?',
          content:
              'This backup contains ${snapshot.products.length} products and '
              '${snapshot.sales.length} sales'
              '${decoded.info.createdAt == null ? '' : ', taken ${_when(decoded.info.createdAt)}'}. '
              'Restoring replaces all current records in this shop. A backup '
              'of the current records is saved on this phone first.'
              '$warningsText');
      if (!confirmed || !mounted) return;
      await _persistent?.createLocalBackup(reason: 'pre-restore');
      if (!mounted) return;
      widget.store.restoreSnapshot(snapshot);
      // The records are restored as soon as the local save lands; the
      // cloud publish below is best-effort follow-up, so confirming
      // here (retry-safe) does not wait for it.
      final saved = await persistChanges(
        context,
        widget.store,
        successMessage: 'Shop records restored.',
      );
      if (mounted && saved) {
        await _publishRestored();
        await _load();
      }
    } on FormatException catch (e) {
      if (mounted) showMessage(context, e.message);
    } catch (_) {
      if (mounted) showMessage(context, 'Could not read a valid shop backup.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// Cloud versions grouped by month (newest first) so an owner can find
  /// “the backup from last March” without scrolling years of dailies.
  List<MapEntry<String, List<NeonSnapshotVersion>>> _groupCloudVersions(
      List<NeonSnapshotVersion> versions) {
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
    final groups = <String, List<NeonSnapshotVersion>>{};
    for (final v in versions) {
      final at = v.createdAt;
      final label =
          at == null ? 'Unknown date' : '${months[at.month - 1]} ${at.year}';
      groups.putIfAbsent(label, () => []).add(v);
    }
    return groups.entries.toList();
  }

  Widget _cloudVersionTile(NeonSnapshotVersion v) => ShopCard(
          child: ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.cloud_outlined),
        title: Text(
            '${_when(v.createdAt)}${v.generation == null ? '' : ' · generation ${v.generation}'}'),
        subtitle: Text('${v.products} products · ${v.sales} sales'),
        trailing: TextButton(
          onPressed: busy ? null : () => restoreCloud(v),
          child: const Text('Restore'),
        ),
      ));

  Widget _statusTile(IconData icon, String title, String subtitle,
      {bool warn = false}) {
    final scheme = Theme.of(context).colorScheme;
    return ShopCard(
        child: ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: Icon(
        warn ? Icons.warning_amber_outlined : Icons.check_circle_outline,
        color: warn ? scheme.error : scheme.primary,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final syncStatus = widget.syncService?.status;
    final localAt = _localBackups.isEmpty
        ? _prefs.lastLocalBackupAt
        : _localBackups.first.createdAt;
    final cloudAt = syncStatus?.lastPushAt ?? _prefs.lastCloudPushAt;
    final exportAt = _prefs.lastExportAt;
    final exportStale = exportAt == null ||
        DateTime.now().difference(exportAt) > const Duration(days: 30);
    final cloudSubtitle = syncStatus?.state == ShopSyncState.error
        ? (syncStatus!.message ?? 'Waiting to back up')
        : _when(cloudAt);

    return Scaffold(
      appBar: AppBar(title: const Text('Backup and restore')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const Text('Your shop records live on this phone first. Backups below '
            'protect them if the phone, the app, or the cloud copy fails. '
            'Keep an exported file somewhere you own — and keep it private: '
            'anyone who gets an exported backup file can read your shop '
            'records.'),
        const SizedBox(height: 16),
        Text('Protection status',
            style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        _statusTile(
          Icons.phone_android_outlined,
          'This phone',
          localAt == null
              ? 'No phone backup yet — tap Back up now below'
              : 'Last backup ${_when(localAt)}',
          warn: localAt == null,
        ),
        const SizedBox(height: 8),
        _statusTile(
          Icons.cloud_outlined,
          'Cloud backup',
          widget.syncService == null
              ? 'Not signed in — sign in to enable'
              : 'Last backed up $cloudSubtitle',
          warn: widget.syncService != null &&
              (cloudAt == null || syncStatus?.state == ShopSyncState.error),
        ),
        const SizedBox(height: 8),
        _statusTile(
          Icons.folder_outlined,
          'Your own file',
          exportAt == null
              ? 'No export yet — save one to Downloads or Drive'
              : exportStale
                  ? 'Last exported ${_when(exportAt)} — export again this month'
                  : 'Last exported ${_when(exportAt)}',
          warn: exportStale,
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
            onPressed: (busy || _persistent == null) ? null : backupPhone,
            icon: const Icon(Icons.save_outlined),
            label: const Text('Back up now (this phone)')),
        const SizedBox(height: 12),
        OutlinedButton.icon(
            onPressed:
                (busy || widget.syncService == null) ? null : backupCloud,
            icon: const Icon(Icons.cloud_upload_outlined),
            label: const Text('Back up to cloud now')),
        const SizedBox(height: 12),
        FilledButton.icon(
            onPressed: busy ? null : export,
            icon: const Icon(Icons.download),
            label: const Text('Export backup file')),
        const SizedBox(height: 12),
        OutlinedButton.icon(
            onPressed: busy ? null : exportAllData,
            icon: const Icon(Icons.folder_zip_outlined),
            label: const Text('Export all shop data (ZIP)')),
        const SizedBox(height: 4),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 8),
          child: Text(
            'Includes a restorable JSON backup and spreadsheets for all shop records. '
            'The files are readable, so keep the archive private.',
          ),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
            onPressed: busy ? null : exportCsv,
            icon: const Icon(Icons.table_chart_outlined),
            label: const Text('Export sales spreadsheet (CSV)')),
        const SizedBox(height: 12),
        OutlinedButton.icon(
            onPressed: busy ? null : exportExpensesCsv,
            icon: const Icon(Icons.table_chart_outlined),
            label: const Text('Export expenses spreadsheet (CSV)')),
        const SizedBox(height: 12),
        OutlinedButton.icon(
            onPressed: busy ? null : restore,
            icon: const Icon(Icons.upload_file),
            label: const Text('Restore from backup file')),
        if (_persistent != null) ...[
          const SizedBox(height: 24),
          Text('Phone backups', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (_localBackups.isEmpty)
            const Text('No phone backups yet.')
          else
            for (final b in _localBackups)
              ShopCard(
                  child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.history_outlined),
                title: Text('${_when(b.createdAt)} · ${b.reason}'),
                subtitle: Text('${b.products} products · ${b.sales} sales'),
                trailing: TextButton(
                  onPressed: busy ? null : () => restoreLocal(b),
                  child: const Text('Restore'),
                ),
              )),
        ],
        if (widget.syncService != null) ...[
          const SizedBox(height: 24),
          Text('Cloud backups', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (_cloudLoadFailed)
            const Text(
                'Could not load cloud backups. Check your connection and reopen this screen.')
          else if (_cloudVersions == null)
            const Text('Loading cloud backups…')
          else if (_cloudVersions!.isEmpty)
            const Text('No cloud backups yet. Tap Back up to cloud now.')
          else ...[
            for (final group in _groupCloudVersions(_cloudVersions!)) ...[
              Padding(
                padding: const EdgeInsets.only(top: 12, bottom: 4),
                child: Text(group.key,
                    style: Theme.of(context).textTheme.titleSmall),
              ),
              for (final v in group.value) _cloudVersionTile(v),
            ],
            if (_cloudVersions!.length >= 200)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text('Showing the newest 200 cloud backups.'),
              ),
          ],
        ],
      ]),
    );
  }
}
