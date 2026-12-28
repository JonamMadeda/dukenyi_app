import 'package:material_ui/material_ui.dart';

import '../models/sale.dart';
import '../models/sale_return.dart';
import '../models/userrole.dart';
import '../repositories/shop_store.dart';
import '../theme/dukenyicolors.dart';
import '../theme/dukenyisizes.dart';
import '../widgets/common.dart';
import 'return_requests_screen.dart';
import 'sale_receipt_sheet.dart';

enum SalesPeriod { all, day, week, month, year, custom }

enum SaleStatusFilter { all, completed, voided, returned }

class _SalesEntry {
  final Sale? sale;
  final SaleReturn? saleReturn;
  const _SalesEntry.sale(this.sale) : saleReturn = null;
  const _SalesEntry.returned(this.saleReturn) : sale = null;
  DateTime get date => sale?.createdAt ?? saleReturn!.createdAt;
}

class SalesHistoryScreen extends StatefulWidget {
  final ShopStore store;
  final UserRole role;
  final String? operatorId;
  final String? operatorName;
  final VoidCallback? onOpenPos;
  final Future<void> Function()? onRefresh;

  /// Attendant "My sales" mode: only the signed-in operator's own sales
  /// (and returns against them) are listed, the operator filter is
  /// hidden, and rows open the receipt instead of the owner details
  /// sheet. Defaults to Today.
  final bool ownSalesOnly;
  final SalesPeriod? initialPeriod;
  const SalesHistoryScreen(
      {super.key,
      required this.store,
      this.role = UserRole.owner,
      this.operatorId,
      this.operatorName,
      this.onOpenPos,
      this.onRefresh,
      this.ownSalesOnly = false,
      this.initialPeriod});

  @override
  State<SalesHistoryScreen> createState() => _SalesHistoryScreenState();
}

class _SalesHistoryScreenState extends State<SalesHistoryScreen> {
  static const _pageSize = 15;
  late SalesPeriod period;

  @override
  void initState() {
    super.initState();
    period = widget.initialPeriod ??
        (widget.ownSalesOnly ? SalesPeriod.day : SalesPeriod.all);
  }

  /// Mirrors `_isOwnSale` in attendant_dashboard.dart: signed-in
  /// operator id when present, else attendant-role sales with no
  /// operator stamped (local preview/demo fallback).
  bool _isOwnSale(Sale sale) =>
      !widget.ownSalesOnly ||
      (widget.operatorId != null
          ? sale.operatorId == widget.operatorId
          : sale.role == UserRole.attendant && sale.operatorId == null);
  DateTime anchor = DateTime.now();
  DateTimeRange? custom;
  String query = '';
  final searchController = TextEditingController();
  final _scrollController = ScrollController();
  PaymentMethod? payment;
  SaleStatusFilter status = SaleStatusFilter.all;

  /// Per-operator filter for the owner's attendant oversight: key is
  /// the operator id when stamped, else their recorded name/role for
  /// earlier sales.
  String? operatorKey;
  int _page = 0;

  static String _operatorKeyOf(Sale sale) => sale.operatorId != null
      ? 'id:${sale.operatorId}'
      : sale.operatorName != null
          ? 'name:${sale.operatorName}'
          : 'role:${sale.role.name}';

  static String _operatorLabelOf(Sale sale) =>
      sale.operatorName ??
      (sale.operatorId != null
          ? 'Team member'
          : sale.role == UserRole.owner
              ? 'Owner'
              : 'Attendant (earlier sales)');

  String? _operatorLabelForKey(String key, List<Sale> sales) {
    for (final sale in sales) {
      if (_operatorKeyOf(sale) == key) return _operatorLabelOf(sale);
    }
    return null;
  }

  @override
  void dispose() {
    searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> filters() async {
    var selectedPayment = payment;
    var selectedStatus = status;
    var selectedOperator = operatorKey;
    final operators = <String, String>{};
    for (final sale in widget.store.sales) {
      operators[_operatorKeyOf(sale)] = _operatorLabelOf(sale);
    }
    final operatorEntries = operators.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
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
                            SaleStatusFilter.returned => 'Returns',
                          })),
                  ],
                  onChanged: (v) => update(() => selectedStatus = v!),
                ),
                if (!widget.ownSalesOnly) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String?>(
                    initialValue: selectedOperator,
                    decoration: const InputDecoration(
                      labelText: 'Operator',
                      prefixIcon: Icon(Icons.badge_outlined),
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                          value: null, child: Text('All operators')),
                      for (final entry in operatorEntries)
                        DropdownMenuItem<String?>(
                            value: entry.key, child: Text(entry.value)),
                    ],
                    onChanged: (v) => update(() => selectedOperator = v),
                  ),
                ],
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () {
                    setState(() {
                      payment = selectedPayment;
                      status = selectedStatus;
                      operatorKey = selectedOperator;
                      _page = 0;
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
                      operatorKey = null;
                      _page = 0;
                    });
                    Navigator.pop(context);
                  },
                  child: const Text('Clear all filters'),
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
      if (range != null && mounted) {
        setState(() {
          custom = range;
          _page = 0;
        });
      }
    } else {
      final date = await showDatePicker(
        context: context,
        firstDate: DateTime(2000),
        lastDate: DateTime.now(),
        initialDate: anchor,
      );
      if (date != null && mounted) {
        setState(() {
          anchor = date;
          _page = 0;
        });
      }
    }
  }

  Future<void> selectPeriod(SalesPeriod value) async {
    setState(() {
      period = value;
      anchor = DateTime.now();
      _page = 0;
      if (value == SalesPeriod.custom) {
        custom ??= DateTimeRange(
          start: DateTime(anchor.year, anchor.month, anchor.day),
          end: DateTime(anchor.year, anchor.month, anchor.day),
        );
      }
    });
    if (value == SalesPeriod.custom) await pickDate();
  }

  String get periodTitle => switch (period) {
        SalesPeriod.all => 'All time',
        SalesPeriod.day => 'Today',
        SalesPeriod.week => 'This week',
        SalesPeriod.month => 'This month',
        SalesPeriod.year => 'This year',
        SalesPeriod.custom => 'Custom',
      };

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
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.store,
        builder: (context, _) => _buildHistory(context),
      );

  Widget _buildHistory(BuildContext context) {
    final allSales = widget.store.sales;
    final salesById = {for (final sale in allSales) sale.id: sale};
    final term = query.trim().toLowerCase();
    bool matchesStatus(Sale sale) => switch (status) {
          SaleStatusFilter.all => true,
          SaleStatusFilter.completed => !sale.voided,
          SaleStatusFilter.voided => sale.voided,
          SaleStatusFilter.returned => false,
        };
    final sales = allSales.where((sale) {
      final date = sale.createdAt.toLocal();
      return _isOwnSale(sale) &&
          !date.isBefore(start) &&
          date.isBefore(end) &&
          (payment == null || sale.paymentMethod == payment) &&
          (operatorKey == null || _operatorKeyOf(sale) == operatorKey) &&
          matchesStatus(sale) &&
          (term.isEmpty ||
              sale.id.toLowerCase().contains(term) ||
              sale.reference.toLowerCase().contains(term) ||
              sale.items
                  .any((i) => i.productName.toLowerCase().contains(term)));
    }).toList();
    final returns = widget.store.saleReturns.where((saleReturn) {
      final date = saleReturn.createdAt.toLocal();
      final sale = salesById[saleReturn.saleId];
      return (!widget.ownSalesOnly || (sale != null && _isOwnSale(sale))) &&
          !date.isBefore(start) &&
          date.isBefore(end) &&
          (payment == null || saleReturn.refundMethod == payment) &&
          (operatorKey == null ||
              (sale != null && _operatorKeyOf(sale) == operatorKey)) &&
          (status == SaleStatusFilter.all ||
              status == SaleStatusFilter.returned) &&
          (term.isEmpty ||
              saleReturn.id.toLowerCase().contains(term) ||
              saleReturn.saleId.toLowerCase().contains(term) ||
              (sale?.reference.toLowerCase().contains(term) ?? false) ||
              saleReturn.reason.toLowerCase().contains(term) ||
              saleReturn.items.any(
                  (item) => item.productName.toLowerCase().contains(term)));
    }).toList();
    final completed = sales.where((sale) => !sale.voided).toList();
    final voided = sales.where((sale) => sale.voided).toList();
    final total = completed.fold<int>(0, (sum, sale) => sum + sale.total) -
        returns.fold<int>(0, (sum, saleReturn) => sum + saleReturn.refundTotal);
    final entries = <_SalesEntry>[
      for (final sale in sales) _SalesEntry.sale(sale),
      for (final saleReturn in returns) _SalesEntry.returned(saleReturn),
    ]..sort((a, b) => b.date.compareTo(a.date));
    final today = DateTime.now();
    final canNext = period != SalesPeriod.all &&
        period != SalesPeriod.custom &&
        !shifted(1).isAfter(DateTime(today.year, today.month, today.day));
    final canPrevious = period != SalesPeriod.all &&
        period != SalesPeriod.custom &&
        !shifted(-1).isBefore(DateTime(2000));
    final pageCount =
        entries.isEmpty ? 1 : (entries.length + _pageSize - 1) ~/ _pageSize;
    final currentPage = _page < 0
        ? 0
        : _page >= pageCount
            ? pageCount - 1
            : _page;
    final pageStart = currentPage * _pageSize;
    final visibleEntries = entries.skip(pageStart).take(_pageSize).toList();

    // The whole page is one scroll surface (like Stock): header, period
    // controls, search, summary and the (max 15-item) transaction list
    // scroll together, with pagination as the last item at the bottom.
    final list = ListView(
      controller: _scrollController,
      physics: widget.onRefresh == null
          ? null
          : const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 16),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.ownSalesOnly ? 'My sales' : 'Sales history',
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                  ],
                ),
              ),
              if (widget.onOpenPos != null)
                FilledButton.icon(
                  onPressed: widget.onOpenPos,
                  icon: const Icon(Icons.add_shopping_cart_outlined, size: 18),
                  label: const Text('New sale'),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Row(
            children: [
              PopupMenuButton<SalesPeriod>(
                tooltip: 'Choose date range',
                onSelected: (value) => selectPeriod(value),
                itemBuilder: (context) => [
                  for (final value in SalesPeriod.values)
                    PopupMenuItem(
                      value: value,
                      child: Text(switch (value) {
                        SalesPeriod.all => 'All time',
                        SalesPeriod.day => 'Today',
                        SalesPeriod.week => 'This week',
                        SalesPeriod.month => 'This month',
                        SalesPeriod.year => 'This year',
                        SalesPeriod.custom => 'Custom range',
                      }),
                    ),
                ],
                child: Container(
                  constraints: const BoxConstraints(
                      minHeight: DukenyiSizes.buttonHeight),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: DukenyiColors.surface,
                    border: Border.all(color: DukenyiColors.border),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.calendar_month_outlined,
                        size: 18,
                        color: DukenyiColors.primary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        periodTitle,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(width: 2),
                      const Icon(Icons.expand_more, size: 18),
                    ],
                  ),
                ),
              ),
              if (period != SalesPeriod.all) ...[
                const SizedBox(width: 4),
                if (period != SalesPeriod.custom)
                  IconButton(
                    tooltip: 'Previous period',
                    visualDensity: VisualDensity.compact,
                    onPressed: canPrevious
                        ? () => setState(() {
                              anchor = shifted(-1);
                              _page = 0;
                            })
                        : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                Expanded(
                  child: TextButton(
                    onPressed: pickDate,
                    child: Text(
                      periodLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                if (period != SalesPeriod.custom)
                  IconButton(
                    tooltip: 'Next period',
                    visualDensity: VisualDensity.compact,
                    onPressed: canNext
                        ? () => setState(() {
                              anchor = shifted(1);
                              _page = 0;
                            })
                        : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
              ] else
                const Spacer(),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: searchController,
                  onChanged: (v) => setState(() {
                    query = v;
                    _page = 0;
                  }),
                  decoration: InputDecoration(
                    hintText: 'Search products or sale reference',
                    // Global search-field size/border (theme + tokens).
                    contentPadding: DukenyiSizes.searchFieldPadding,
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            onPressed: () => setState(() {
                              searchController.clear();
                              query = '';
                              _page = 0;
                            }),
                            icon: const Icon(Icons.close),
                          ),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: filters,
                icon: Icon(
                  payment != null ||
                          status != SaleStatusFilter.all ||
                          operatorKey != null
                      ? Icons.filter_alt
                      : Icons.filter_alt_outlined,
                  size: 18,
                ),
                label: const Text('Filter'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(88, DukenyiSizes.buttonHeight),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
        ),
        // Headline KPI card: primary brown like the Summary hero, so the
        // page's key number stands apart from the cream transaction cards.
        Container(
          margin: const EdgeInsets.fromLTRB(20, 10, 20, 16),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
          decoration: BoxDecoration(
            color: DukenyiColors.primary,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${widget.ownSalesOnly ? 'Your net sales' : 'Net sales'} · $periodTitle'
                      '${operatorKey == null ? '' : ' · ${_operatorLabelForKey(operatorKey!, allSales) ?? 'Operator'}'}',
                      style: Theme.of(context)
                          .textTheme
                          .labelMedium
                          ?.copyWith(color: Colors.white70),
                    ),
                  ),
                  Text(
                    '${entries.length} ${entries.length == 1 ? 'transaction' : 'transactions'}',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: Colors.white70),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                money(total),
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      color: Colors.white,
                      fontSize: 26,
                    ),
              ),
              const SizedBox(height: 4),
              Text(
                '${completed.length} ${completed.length == 1 ? 'sale' : 'sales'} · ${returns.length} ${returns.length == 1 ? 'return' : 'returns'} · ${voided.length} ${voided.length == 1 ? 'void' : 'voids'}',
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: Colors.white70),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Text('Transaction history',
              style: Theme.of(context).textTheme.titleLarge),
        ),
        const SizedBox(height: 12),
        if (entries.isEmpty)
          _SalesEmptyState(
            filtered: term.isNotEmpty ||
                payment != null ||
                status != SaleStatusFilter.all ||
                operatorKey != null,
            onClear: () => setState(() {
              period = SalesPeriod.all;
              anchor = DateTime.now();
              custom = null;
              query = '';
              searchController.clear();
              payment = null;
              status = SaleStatusFilter.all;
              operatorKey = null;
              _page = 0;
            }),
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: _SalesTable(
              entries: visibleEntries,
              startNumber: pageStart + 1,
              salesById: salesById,
              onViewSale: widget.ownSalesOnly
                  ? (sale) => showSaleReceipt(
                        context,
                        sale,
                        returnRequestLabel:
                            returnRequestStatusLabel(widget.store, sale),
                        onRequestReturn: sale.voided ||
                                hasPendingReturnRequest(widget.store, sale.id)
                            ? null
                            : () => showReturnRequestSheet(
                                  context,
                                  widget.store,
                                  sale,
                                  requestedById: widget.operatorId,
                                  requestedByName: widget.operatorName,
                                ),
                      )
                  : showDetails,
              onViewReturn: showReturnDetails,
            ),
          ),
        if (entries.length > _pageSize)
          _SalesPagination(
            start: pageStart + 1,
            end: (pageStart + _pageSize).clamp(0, entries.length),
            total: entries.length,
            page: currentPage,
            pageCount: pageCount,
            onPrevious: () {
              setState(() => _page = currentPage - 1);
              // Pagination sits at the bottom of the page; return to the
              // top so the new page's first items are visible.
              if (_scrollController.hasClients) {
                _scrollController.jumpTo(0);
              }
            },
            onNext: () {
              setState(() => _page = currentPage + 1);
              if (_scrollController.hasClients) {
                _scrollController.jumpTo(0);
              }
            },
          ),
      ],
    );
    return widget.onRefresh == null
        ? list
        : RefreshIndicator(onRefresh: widget.onRefresh!, child: list);
  }

  Future<void> showReturnDetails(SaleReturn saleReturn, Sale? sale) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: FractionallySizedBox(
          heightFactor: .65,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text('Return details',
                  style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 8),
              Text(
                '${fullDate(saleReturn.createdAt.toLocal())} · ${timeLabel(saleReturn.createdAt.toLocal())}',
              ),
              Text(
                '${saleReturn.refundMethod.label} refund · Sale ${sale?.reference ?? saleReturn.saleId}',
              ),
              const Divider(height: 24),
              for (final item in saleReturn.items)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(item.productName),
                  subtitle: Text(
                    '${item.quantity} returned · ${item.restocked ? 'restocked' : 'not restocked'}',
                  ),
                  trailing: Text('−${money(item.refundAmount)}'),
                ),
              const Divider(),
              Text('Reason: ${saleReturn.reason}'),
              Text(
                'Processed by: ${saleReturn.actorName ?? (saleReturn.actorRole == UserRole.owner ? 'Owner' : 'Attendant')}',
              ),
              const SizedBox(height: 12),
              Text(
                'Refund total: ${money(saleReturn.refundTotal)}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> showDetails(Sale sale) async {
    final hasReturns = widget.store.saleReturns
        .any((saleReturn) => saleReturn.saleId == sale.id);
    final action = await showModalBottomSheet<String>(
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
              Text('Sale reference: ${sale.reference}'),
              if (sale.operatorName != null)
                Text('Attendant: ${sale.operatorName}'),
              if (sale.paymentReference != null)
                Text('Payment reference: ${sale.paymentReference}'),
              if (sale.cashReceived != null)
                Text('Cash received: ${money(sale.cashReceived!)}'),
              if (sale.changeDue != null)
                Text('Change due: ${money(sale.changeDue!)}'),
              if (sale.discountReason != null)
                Text('Discount reason: ${sale.discountReason}'),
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
              if (sale.discountAmount > 0) ...[
                Row(
                  children: [
                    const Expanded(child: Text('Subtotal')),
                    Text(money(sale.grossTotal)),
                  ],
                ),
                Row(
                  children: [
                    const Expanded(child: Text('Discount')),
                    Text('−${money(sale.discountAmount)}'),
                  ],
                ),
              ],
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
              if (sale.voided && sale.voidReason != null)
                Text('Void reason: ${sale.voidReason}'),
              if (widget.role == UserRole.owner && !sale.voided && !hasReturns)
                TextButton(
                  onPressed: () => Navigator.pop(context, 'void'),
                  child: const Text('Void sale',
                      style: TextStyle(color: DukenyiColors.error)),
                ),
              if (widget.role == UserRole.owner && !sale.voided)
                FilledButton.tonalIcon(
                  onPressed: () => Navigator.pop(context, 'return'),
                  icon: const Icon(Icons.assignment_return_outlined),
                  label: const Text('Record return'),
                ),
            ],
          ),
        ),
      ),
    );
    if (action == null || !mounted) return;
    if (action == 'return') {
      await recordReturn(sale);
      return;
    }
    if (action != 'void') return;
    var reasonText = '';
    final reason = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Void sale?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Sold quantities will return to stock and this sale will be excluded from totals. Enter a reason for the audit record.',
              ),
              const SizedBox(height: 12),
              TextField(
                autofocus: true,
                maxLength: 200,
                onChanged: (value) => update(() => reasonText = value),
                decoration: const InputDecoration(labelText: 'Void reason'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: reasonText.trim().isEmpty
                  ? null
                  : () => Navigator.pop(context, reasonText.trim()),
              child: const Text('Void sale'),
            ),
          ],
        ),
      ),
    );
    if (reason != null && mounted) {
      try {
        widget.store.voidSale(
          sale.id,
          reason: reason,
          actorId: widget.operatorId,
          actorName: widget.operatorName,
          actorRole: widget.role,
        );
      } on ArgumentError catch (error) {
        showMessage(context, error.message.toString());
        return;
      }
      await persistChanges(context, widget.store,
          successMessage: 'Sale voided and stock restored.');
    }
  }

  Future<void> recordReturn(Sale sale) async {
    final priorReturns = widget.store.saleReturns
        .where((saleReturn) => saleReturn.saleId == sale.id);
    final alreadyReturned = <String, int>{};
    for (final saleReturn in priorReturns) {
      for (final item in saleReturn.items) {
        alreadyReturned.update(
          item.productId,
          (quantity) => quantity + item.quantity,
          ifAbsent: () => item.quantity,
        );
      }
    }
    final quantities = <String, int>{};
    final restock = <String, bool>{
      for (final item in sale.items) item.productId: true,
    };
    var reasonText = '';
    var method = sale.paymentMethod;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Record return'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final item in sale.items)
                    if (item.quantity - (alreadyReturned[item.productId] ?? 0) >
                        0)
                      Column(
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${item.productName}\n${item.quantity - (alreadyReturned[item.productId] ?? 0)} available to return',
                                ),
                              ),
                              IconButton(
                                tooltip: 'Remove one',
                                onPressed: (quantities[item.productId] ?? 0) ==
                                        0
                                    ? null
                                    : () => update(() {
                                          final next =
                                              quantities[item.productId]! - 1;
                                          if (next == 0) {
                                            quantities.remove(item.productId);
                                          } else {
                                            quantities[item.productId] = next;
                                          }
                                        }),
                                icon: const Icon(Icons.remove_circle_outline),
                              ),
                              Text('${quantities[item.productId] ?? 0}'),
                              IconButton(
                                tooltip: 'Add one',
                                onPressed: (quantities[item.productId] ?? 0) >=
                                        item.quantity -
                                            (alreadyReturned[item.productId] ??
                                                0)
                                    ? null
                                    : () => update(() {
                                          quantities.update(
                                            item.productId,
                                            (quantity) => quantity + 1,
                                            ifAbsent: () => 1,
                                          );
                                        }),
                                icon: const Icon(Icons.add_circle_outline),
                              ),
                            ],
                          ),
                          CheckboxListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            value: restock[item.productId] ?? true,
                            title: const Text('Return to stock'),
                            onChanged: (value) => update(
                              () => restock[item.productId] = value ?? false,
                            ),
                          ),
                        ],
                      ),
                  DropdownButtonFormField<PaymentMethod>(
                    initialValue: method,
                    decoration:
                        const InputDecoration(labelText: 'Refund method'),
                    items: PaymentMethod.values
                        .map((value) => DropdownMenuItem(
                              value: value,
                              child: Text(value.label),
                            ))
                        .toList(),
                    onChanged: (value) {
                      if (value != null) update(() => method = value);
                    },
                  ),
                  TextField(
                    maxLength: 200,
                    onChanged: (value) => update(() => reasonText = value),
                    decoration: const InputDecoration(
                      labelText: 'Return reason',
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: quantities.isEmpty || reasonText.trim().isEmpty
                  ? null
                  : () => Navigator.pop(context, true),
              child: const Text('Save return'),
            ),
          ],
        ),
      ),
    );
    final reason = reasonText.trim();
    if (confirmed != true || !mounted) return;
    try {
      widget.store.recordSaleReturn(
        sale.id,
        quantities,
        restockByProduct: restock,
        reason: reason,
        refundMethod: method,
        actorId: widget.operatorId,
        actorName: widget.operatorName,
        actorRole: widget.role,
      );
    } on ArgumentError catch (error) {
      showMessage(context, error.message.toString());
      return;
    }
    await persistChanges(context, widget.store,
        successMessage: 'Return recorded.');
  }
}

/// Transaction history as a table, in the same visual language as the
/// stock table: heading row, two-line cells, pill status, and a View
/// action that opens the itemized details for that transaction.
class _SalesTable extends StatelessWidget {
  final List<_SalesEntry> entries;
  final int startNumber;
  final Map<String, Sale> salesById;
  final ValueChanged<Sale> onViewSale;
  final void Function(SaleReturn, Sale?) onViewReturn;

  const _SalesTable({
    required this.entries,
    required this.startNumber,
    required this.salesById,
    required this.onViewSale,
    required this.onViewReturn,
  });

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.only(top: 4, bottom: 12),
        child: DataTable(
          headingRowHeight: 36,
          dataRowMinHeight: 50,
          dataRowMaxHeight: 68,
          horizontalMargin: 8,
          columnSpacing: 12,
          columns: const [
            DataColumn(
              label: SizedBox(
                width: 48,
                child: Center(child: Text('#')),
              ),
            ),
            DataColumn(label: Text('DATE')),
            DataColumn(label: Text('TRANSACTION')),
            DataColumn(label: Text('PAYMENT')),
            DataColumn(label: Text('TOTAL')),
            DataColumn(label: Text('ACTIONS')),
          ],
          rows: [
            for (var index = 0; index < entries.length; index++)
              _entryRow(context, entries[index], index),
          ],
        ),
      );

  Widget _pill(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .12),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.w600,
            fontSize: 11,
          ),
        ),
      );

  Widget _viewButton(String tooltip, VoidCallback onPressed) => SizedBox(
        width: 118,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Expanded(
              child: Tooltip(
                message: tooltip,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: const Size(0, DukenyiSizes.denseButtonHeight),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: onPressed,
                  icon: const Icon(Icons.visibility_outlined, size: 16),
                  label: const Text('View'),
                ),
              ),
            ),
          ],
        ),
      );

  DataRow _entryRow(BuildContext context, _SalesEntry entry, int index) {
    final sale = entry.sale;
    if (sale == null) {
      final saleReturn = entry.saleReturn!;
      final reason = saleReturn.reason.trim();
      return DataRow(cells: [
        DataCell(
          SizedBox(
            width: 48,
            child: Center(
              child: Text(
                '${startNumber + index}',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
          ),
        ),
        DataCell(
          SizedBox(
            width: 112,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  fullDate(saleReturn.createdAt.toLocal()),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  timeLabel(saleReturn.createdAt.toLocal()),
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
          ),
        ),
        DataCell(
          SizedBox(
            width: 172,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Return',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  reason.isEmpty ? 'For sale ${saleReturn.saleId}' : reason,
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
        DataCell(
          SizedBox(
            width: 132,
            child: _pill(
              'Return · ${saleReturn.refundMethod.label}',
              DukenyiColors.error,
            ),
          ),
        ),
        DataCell(
          SizedBox(
            width: 112,
            child: Text(
              '−${money(saleReturn.refundTotal)}',
              style: const TextStyle(
                color: DukenyiColors.error,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        DataCell(_viewButton(
          'View return',
          () => onViewReturn(saleReturn, salesById[saleReturn.saleId]),
        )),
      ]);
    }

    final count = sale.items.fold<int>(0, (sum, item) => sum + item.quantity);
    final statusColor =
        sale.voided ? DukenyiColors.error : DukenyiColors.primary;
    final status = sale.voided ? 'Voided' : sale.paymentMethod.label;
    return DataRow(cells: [
      DataCell(
        SizedBox(
          width: 48,
          child: Center(
            child: Text(
              '${startNumber + index}',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ),
        ),
      ),
      DataCell(
        SizedBox(
          width: 112,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                fullDate(sale.createdAt.toLocal()),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              Text(
                timeLabel(sale.createdAt.toLocal()),
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ],
          ),
        ),
      ),
      DataCell(
        SizedBox(
          width: 172,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Sale ${sale.reference}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              Text(
                '$count ${count == 1 ? 'item' : 'items'}'
                '${sale.operatorName == null ? '' : ' · ${sale.operatorName}'}',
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
      DataCell(
        SizedBox(width: 132, child: _pill(status, statusColor)),
      ),
      DataCell(
        SizedBox(
          width: 112,
          child: Text(
            money(sale.total),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      ),
      DataCell(_viewButton(
        'View sale ${sale.reference}',
        () => onViewSale(sale),
      )),
    ]);
  }
}

class _SalesPagination extends StatelessWidget {
  final int start;
  final int end;
  final int total;
  final int page;
  final int pageCount;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  const _SalesPagination({
    required this.start,
    required this.end,
    required this.total,
    required this.page,
    required this.pageCount,
    required this.onPrevious,
    required this.onNext,
  });

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Row(
          children: [
            Expanded(child: Text('$start–$end of $total transactions')),
            IconButton(
              tooltip: 'Previous page',
              onPressed: page == 0 ? null : onPrevious,
              icon: const Icon(Icons.chevron_left),
            ),
            Text('${page + 1} / $pageCount'),
            IconButton(
              tooltip: 'Next page',
              onPressed: page + 1 >= pageCount ? null : onNext,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
      );
}

class _SalesEmptyState extends StatelessWidget {
  final bool filtered;
  final VoidCallback onClear;

  const _SalesEmptyState({
    required this.filtered,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                filtered ? Icons.search_off : Icons.receipt_long_outlined,
                size: 40,
                color: DukenyiColors.textSecondary,
              ),
              const SizedBox(height: 12),
              Text(
                filtered
                    ? 'No transactions match these filters.'
                    : 'No transactions in this period.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: DukenyiColors.textSecondary),
              ),
              if (filtered) ...[
                const SizedBox(height: 8),
                TextButton(
                  onPressed: onClear,
                  child: const Text('Clear filters and date range'),
                ),
              ],
            ],
          ),
        ),
      );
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
