import 'package:material_ui/material_ui.dart';

import '../models/sale.dart';
import '../models/userrole.dart';
import '../repositories/shop_store.dart';
import '../theme/dukenyicolors.dart';
import '../widgets/common.dart';

enum SalesPeriod { all, day, week, month, year, custom }

enum SaleStatusFilter { all, completed, voided }

class SalesHistoryScreen extends StatefulWidget {
  final ShopStore store;
  final UserRole role;
  const SalesHistoryScreen(
      {super.key, required this.store, this.role = UserRole.owner});

  @override
  State<SalesHistoryScreen> createState() => _SalesHistoryScreenState();
}

class _SalesHistoryScreenState extends State<SalesHistoryScreen> {
  SalesPeriod period = SalesPeriod.all;
  DateTime anchor = DateTime.now();
  DateTimeRange? custom;
  String query = '';
  PaymentMethod? payment;
  SaleStatusFilter status = SaleStatusFilter.all;

  Future<void> filters() async {
    var selectedPayment = payment;
    var selectedStatus = status;
    await showModalBottomSheet<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Filter sales',
                    style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 12),
                DropdownButtonFormField<PaymentMethod?>(
                  initialValue: selectedPayment,
                  decoration: const InputDecoration(labelText: 'Payment'),
                  items: [
                    const DropdownMenuItem<PaymentMethod?>(
                        value: null, child: Text('All payments')),
                    for (final method in PaymentMethod.values)
                      DropdownMenuItem<PaymentMethod?>(
                          value: method, child: Text(method.label)),
                  ],
                  onChanged: (v) => update(() => selectedPayment = v),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<SaleStatusFilter>(
                  initialValue: selectedStatus,
                  decoration: const InputDecoration(labelText: 'Status'),
                  items: [
                    for (final s in SaleStatusFilter.values)
                      DropdownMenuItem(
                          value: s,
                          child: Text(switch (s) {
                            SaleStatusFilter.all => 'All statuses',
                            SaleStatusFilter.completed => 'Completed',
                            SaleStatusFilter.voided => 'Voided',
                          })),
                  ],
                  onChanged: (v) => update(() => selectedStatus = v!),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () {
                    setState(() {
                      payment = selectedPayment;
                      status = selectedStatus;
                    });
                    Navigator.pop(context);
                  },
                  child: const Text('Apply filters'),
                ),
                TextButton(
                  onPressed: () {
                    setState(() {
                      payment = null;
                      status = SaleStatusFilter.all;
                    });
                    Navigator.pop(context);
                  },
                  child: const Text('Clear filters'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  DateTime get start => switch (period) {
        SalesPeriod.all => DateTime(1),
        SalesPeriod.day => DateTime(anchor.year, anchor.month, anchor.day),
        SalesPeriod.week =>
          DateTime(anchor.year, anchor.month, anchor.day - anchor.weekday + 1),
        SalesPeriod.month => DateTime(anchor.year, anchor.month),
        SalesPeriod.year => DateTime(anchor.year),
        SalesPeriod.custom => custom == null
            ? DateTime(anchor.year, anchor.month, anchor.day)
            : DateTime(
                custom!.start.year, custom!.start.month, custom!.start.day),
      };

  DateTime get end => switch (period) {
        SalesPeriod.all => DateTime(9999),
        SalesPeriod.day => DateTime(start.year, start.month, start.day + 1),
        SalesPeriod.week => DateTime(start.year, start.month, start.day + 7),
        SalesPeriod.month => DateTime(start.year, start.month + 1),
        SalesPeriod.year => DateTime(start.year + 1),
        SalesPeriod.custom => custom == null
            ? DateTime(start.year, start.month, start.day + 1)
            : DateTime(
                custom!.end.year, custom!.end.month, custom!.end.day + 1),
      };

  DateTime shifted(int amount) => switch (period) {
        SalesPeriod.day =>
          DateTime(start.year, start.month, start.day + amount),
        SalesPeriod.week =>
          DateTime(start.year, start.month, start.day + 7 * amount),
        SalesPeriod.month => DateTime(start.year, start.month + amount),
        SalesPeriod.year => DateTime(start.year + amount),
        _ => anchor,
      };

  Future<void> pickDate() async {
    if (period == SalesPeriod.custom) {
      final range = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2000),
        lastDate: DateTime.now(),
        initialDateRange: custom,
      );
      if (range != null && mounted) setState(() => custom = range);
    } else {
      final date = await showDatePicker(
        context: context,
        firstDate: DateTime(2000),
        lastDate: DateTime.now(),
        initialDate: anchor,
      );
      if (date != null && mounted) setState(() => anchor = date);
    }
  }

  String get periodLabel => switch (period) {
        SalesPeriod.all => 'All time',
        SalesPeriod.day => fullDate(start),
        SalesPeriod.week =>
          '${shortDate(start)} – ${fullDate(DateTime(end.year, end.month, end.day - 1))}',
        SalesPeriod.month => '${months[start.month - 1]} ${start.year}',
        SalesPeriod.year => '${start.year}',
        SalesPeriod.custom =>
          '${shortDate(start)} – ${fullDate(DateTime(end.year, end.month, end.day - 1))}',
      };

  @override
  Widget build(BuildContext context) {
    final sales = widget.store.sales.where((sale) {
      final date = sale.createdAt.toLocal();
      final term = query.trim().toLowerCase();
      return !date.isBefore(start) &&
          date.isBefore(end) &&
          (payment == null || sale.paymentMethod == payment) &&
          (status == SaleStatusFilter.all ||
              (status == SaleStatusFilter.voided
                  ? sale.voided
                  : !sale.voided)) &&
          (term.isEmpty ||
              sale.id.toLowerCase().contains(term) ||
              sale.items
                  .any((i) => i.productName.toLowerCase().contains(term)));
    }).toList();
    final valid = sales.where((sale) => !sale.voided);
    final total = valid.fold<int>(0, (sum, sale) => sum + sale.total);
    final today = DateTime.now();
    final canNext = period != SalesPeriod.all &&
        period != SalesPeriod.custom &&
        !shifted(1).isAfter(DateTime(today.year, today.month, today.day));
    final canPrevious = period != SalesPeriod.all &&
        period != SalesPeriod.custom &&
        !shifted(-1).isBefore(DateTime(2000));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              for (final option in SalesPeriod.values)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(switch (option) {
                      SalesPeriod.all => 'All time',
                      SalesPeriod.day => 'Day',
                      SalesPeriod.week => 'Week',
                      SalesPeriod.month => 'Month',
                      SalesPeriod.year => 'Year',
                      SalesPeriod.custom => 'Custom',
                    }),
                    selected: period == option,
                    onSelected: (_) async {
                      setState(() {
                        period = option;
                        anchor = DateTime.now();
                        if (option == SalesPeriod.custom) {
                          custom ??= DateTimeRange(
                            start:
                                DateTime(anchor.year, anchor.month, anchor.day),
                            end:
                                DateTime(anchor.year, anchor.month, anchor.day),
                          );
                        }
                      });
                      if (option == SalesPeriod.custom) await pickDate();
                    },
                  ),
                ),
            ],
          ),
        ),
        if (period != SalesPeriod.all)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                if (period != SalesPeriod.custom)
                  IconButton(
                    tooltip: 'Previous period',
                    onPressed: canPrevious
                        ? () => setState(() => anchor = shifted(-1))
                        : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                Expanded(
                  child: TextButton.icon(
                    onPressed: pickDate,
                    icon: const Icon(Icons.calendar_today_outlined, size: 17),
                    label: Text(periodLabel, overflow: TextOverflow.ellipsis),
                  ),
                ),
                if (period != SalesPeriod.custom)
                  IconButton(
                    tooltip: 'Next period',
                    onPressed: canNext
                        ? () => setState(() => anchor = shifted(1))
                        : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  onChanged: (v) => setState(() => query = v),
                  decoration: const InputDecoration(
                    hintText: 'Search product or sale ID',
                    prefixIcon: Icon(Icons.search),
                    isDense: true,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Filter sales',
                onPressed: filters,
                icon: Icon(payment != null || status != SaleStatusFilter.all
                    ? Icons.filter_alt
                    : Icons.filter_alt_outlined),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: ShopCard(
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Sales total',
                          style: TextStyle(
                            color: DukenyiColors.textSecondary,
                            fontSize: 12,
                          )),
                      Text(money(total),
                          style: const TextStyle(
                            color: DukenyiColors.primary,
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                          )),
                    ],
                  ),
                ),
                Text('${valid.length} ${valid.length == 1 ? 'sale' : 'sales'}',
                    style: const TextStyle(fontWeight: FontWeight.w600)),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text('Transaction history',
              style: Theme.of(context).textTheme.titleLarge),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: sales.isEmpty
              ? const EmptyState('No sales in this period')
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  itemCount: sales.length,
                  itemBuilder: (context, index) {
                    final sale = sales[index];
                    final count = sale.items
                        .fold<int>(0, (sum, item) => sum + item.quantity);
                    return InkWell(
                      onTap: () => showDetails(sale),
                      borderRadius: BorderRadius.circular(16),
                      child: ShopCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                    child: Text(
                                        fullDate(sale.createdAt.toLocal()),
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w600))),
                                BadgeLabel(
                                  sale.voided
                                      ? 'Voided'
                                      : sale.paymentMethod.label,
                                  color: sale.voided
                                      ? DukenyiColors.error
                                      : DukenyiColors.primary,
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                                '$count ${count == 1 ? 'item' : 'items'} · ${timeLabel(sale.createdAt.toLocal())}',
                                style: const TextStyle(
                                    color: DukenyiColors.textSecondary)),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Expanded(
                                    child: Text(money(sale.total),
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 18,
                                        ))),
                                const Icon(Icons.chevron_right,
                                    color: DukenyiColors.textSecondary),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Future<void> showDetails(Sale sale) async {
    final shouldVoid = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: FractionallySizedBox(
          heightFactor: .7,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text('Sale details',
                  style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 8),
              Text(
                  '${fullDate(sale.createdAt.toLocal())} · ${timeLabel(sale.createdAt.toLocal())}'),
              Text(
                  '${sale.voided ? 'Voided' : sale.paymentMethod.label} · ${sale.role == UserRole.owner ? 'Owner' : 'Attendant'}'),
              const Divider(height: 24),
              for (final item in sale.items)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(item.productName),
                  subtitle: Text(
                      '${item.quantity} × ${money(item.sellingPriceAtSale)}'),
                  trailing: Text(money(item.total)),
                ),
              const Divider(),
              Row(
                children: [
                  const Expanded(
                      child: Text('Total',
                          style: TextStyle(fontWeight: FontWeight.bold))),
                  Text(money(sale.total),
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 20)),
                ],
              ),
              Text('Sale ID: ${sale.id}',
                  style: const TextStyle(color: DukenyiColors.textSecondary)),
              if (widget.role == UserRole.owner && !sale.voided)
                TextButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Void sale',
                      style: TextStyle(color: DukenyiColors.error)),
                ),
            ],
          ),
        ),
      ),
    );
    if (shouldVoid != true || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Void sale?'),
        content: const Text(
            'Sold quantities will return to stock and this sale will be excluded from totals.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Void sale')),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      widget.store.voidSale(sale.id);
      final saved = await persistChanges(context, widget.store);
      if (saved && mounted) {
        showMessage(context, 'Sale voided and stock restored.');
      }
    }
  }
}

const months = [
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

String shortDate(DateTime d) =>
    '${d.day} ${months[d.month - 1].substring(0, 3)}';
String fullDate(DateTime d) => '${shortDate(d)} ${d.year}';
String timeLabel(DateTime d) =>
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
