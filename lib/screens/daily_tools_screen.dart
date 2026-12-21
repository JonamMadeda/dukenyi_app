import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../data/shop_backup.dart';
import '../models/product.dart';
import '../models/userrole.dart';
import '../neon/neon_api.dart';
import '../repositories/shop_store.dart';
import '../updater/update_dialog.dart';
import '../updater/updater_config.dart';
import '../widgets/common.dart';
import 'attendant_accounts_screen.dart';

String _day(DateTime d) => '${d.day}/${d.month}/${d.year}';
String _signed(int value) => value > 0 ? '+$value' : '$value';
DateTime _date(DateTime d) => DateTime(d.year, d.month, d.day);

class DailyToolsScreen extends StatelessWidget {
  final ShopStore store;
  final NeonApi? neonApi;
  final bool showAttendantTools;
  const DailyToolsScreen(
      {super.key,
      required this.store,
      this.neonApi,
      this.showAttendantTools = false});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Shop tools')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          if (showAttendantTools && neonApi != null)
            ShopCard(
                child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.person_add_outlined),
              title: const Text('Attendant accounts'),
              subtitle:
                  const Text('Create and manage attendant logins'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => AttendantAccountsScreen(api: neonApi!))),
            )),
          if (UpdaterConfig.isConfigured)
            ShopCard(
                child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.system_update_outlined),
              title: const Text('Check for updates'),
              subtitle:
                  const Text('Get the latest version from GitHub'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => checkForUpdatesManually(context),
            )),
          for (final item in [
            (
              Icons.inventory_2_outlined,
              'Restock checklist',
              'Plan and record delivered stock',
              RestockChecklistScreen(store: store)
            ),
            (
              Icons.fact_check_outlined,
              'Stock count',
              'Count items and review differences',
              StockCountScreen(store: store)
            ),
            (
              Icons.calculate_outlined,
              'Daily closing',
              'Compare cash and M-Pesa collections',
              DailyClosingScreen(store: store)
            ),
            (
              Icons.bar_chart,
              'Product performance',
              'See the most and least sold items',
              ProductPerformanceScreen(store: store)
            ),
            (
              Icons.save_alt,
              'Backup and restore',
              'Save or recover shop records',
              BackupScreen(store: store)
            ),
          ])
            ShopCard(
                child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(item.$1),
              title: Text(item.$2),
              subtitle: Text(item.$3),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context)
                  .push(MaterialPageRoute<void>(builder: (_) => item.$4)),
            )),
        ]),
      );
}

class RestockChecklistScreen extends StatefulWidget {
  final ShopStore store;
  const RestockChecklistScreen({super.key, required this.store});
  @override
  State<RestockChecklistScreen> createState() => _RestockChecklistScreenState();
}

class _RestockChecklistScreenState extends State<RestockChecklistScreen> {
  late final List<Product> products;
  final quantities = <String, TextEditingController>{};
  final selected = <String>{};
  bool recorded = false;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    products = widget.store.products.where((p) => p.isLowStock).toList()
      ..sort((a, b) => a.quantity.compareTo(b.quantity));
    for (final p in products) {
      quantities[p.id] = TextEditingController(
          text: '${math.max(1, 2 * p.lowStockThreshold - p.quantity)}');
      selected.add(p.id);
    }
  }

  @override
  void dispose() {
    for (final c in quantities.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> save() async {
    if (busy) return;
    if (!recorded) {
      final amounts = {
        for (final id in selected)
          id: int.tryParse(quantities[id]!.text.trim()) ?? 0
      };
      if (amounts.isEmpty || amounts.values.any((n) => n <= 0)) {
        showMessage(context, 'Select items and enter positive quantities.');
        return;
      }
      final current = {for (final p in widget.store.products) p.id: p};
      if (amounts.keys.any((id) => !current.containsKey(id))) {
        showMessage(context, 'Products changed. Reopen the checklist.');
        return;
      }
      for (final entry in amounts.entries) {
        widget.store.recordRestock(
            entry.key, entry.value, current[entry.key]!.buyingPrice);
      }
      recorded = true;
    }
    setState(() => busy = true);
    final saved = await persistChanges(context, widget.store);
    if (!mounted) return;
    setState(() => busy = false);
    if (saved) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Restock checklist')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          const Text(
              'Suggested quantities bring stock toward twice its low-stock level. Edit quantities to match the delivery.'),
          const SizedBox(height: 12),
          if (products.isEmpty)
            const EmptyState('No products need restocking.'),
          for (final p in products)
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
                    '${p.quantity} on hand · level ${p.lowStockThreshold}'),
              ),
              TextField(
                controller: quantities[p.id],
                enabled: !recorded && selected.contains(p.id),
                keyboardType: TextInputType.number,
                decoration:
                    const InputDecoration(labelText: 'Delivered quantity'),
              ),
            ])),
        ]),
        bottomNavigationBar: products.isEmpty
            ? null
            : SafeArea(
                child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: FilledButton(
                      onPressed: busy ? null : save,
                      child: Text(
                          recorded ? 'Retry saving' : 'Record delivered stock'),
                    )),
              ),
      );
}

class StockCountScreen extends StatefulWidget {
  final ShopStore store;
  const StockCountScreen({super.key, required this.store});
  @override
  State<StockCountScreen> createState() => _StockCountScreenState();
}

class _StockCountScreenState extends State<StockCountScreen> {
  late final List<Product> products;
  final counts = <String, TextEditingController>{};
  final selected = <String>{};
  bool recorded = false;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    products = widget.store.products;
    for (final p in products) {
      counts[p.id] = TextEditingController(text: '${p.quantity}');
    }
  }

  @override
  void dispose() {
    for (final c in counts.values) {
      c.dispose();
    }
    super.dispose();
  }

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
    final saved = await persistChanges(context, widget.store);
    if (!mounted) return;
    setState(() => busy = false);
    if (saved) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Stock count')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          const Text(
              'Select the products you physically counted. Saving updates their stock quantities.'),
          const SizedBox(height: 12),
          if (products.isEmpty)
            const EmptyState('Add products before counting stock.'),
          for (final p in products)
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
                subtitle: Text('Expected ${p.quantity}'),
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
              subtitle: Text('${c.lines.length} products'),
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
                      child:
                          Text(recorded ? 'Retry saving' : 'Save stock count'),
                    )),
              ),
      );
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
    final saved = await persistChanges(context, widget.store);
    if (!mounted) return;
    setState(() => busy = false);
    if (saved) Navigator.of(context).pop();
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
            'Enter the collections actually received for the day. Expected amounts use recorded sales.'),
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
  const BackupScreen({super.key, required this.store});
  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  bool busy = false;

  Future<void> export() async {
    setState(() => busy = true);
    try {
      final file = await FilePicker.saveFile(
          fileName:
              'nerea-shop-${_date(DateTime.now()).toIso8601String().substring(0, 10)}.json',
          bytes: ShopBackup.encode(widget.store.exportSnapshot()),
          mimeType: 'application/json');
      if (mounted && file != null) showMessage(context, 'Backup saved.');
    } catch (_) {
      if (mounted) showMessage(context, 'Could not save the backup.');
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
      final snapshot = ShopBackup.decode(await file.readAsBytes());
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
                title: const Text('Replace shop records?'),
                content: Text(
                    'This backup contains ${snapshot.products.length} products and ${snapshot.sales.length} sales. '
                    'Restoring replaces all current records in this shop. Save a backup first if you need them.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancel')),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Restore')),
                ],
              ));
      if (confirmed != true || !mounted) return;
      widget.store.restoreSnapshot(snapshot);
      final saved = await persistChanges(context, widget.store);
      if (mounted && saved) showMessage(context, 'Shop records restored.');
    } catch (_) {
      if (mounted) showMessage(context, 'Could not read a valid shop backup.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Backup and restore')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          const Text(
              'Save a copy of products, sales, expenses, stock movements, counts and closings. Keep the file somewhere you can find it.'),
          const SizedBox(height: 16),
          FilledButton.icon(
              onPressed: busy ? null : export,
              icon: const Icon(Icons.download),
              label: const Text('Export backup')),
          const SizedBox(height: 12),
          OutlinedButton.icon(
              onPressed: busy ? null : restore,
              icon: const Icon(Icons.upload_file),
              label: const Text('Restore from backup')),
        ]),
      );
}
