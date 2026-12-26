import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../data/product_csv_import.dart';
import '../models/product.dart';
import '../models/userrole.dart';
import '../repositories/shop_store.dart';
import '../theme/dukenyicolors.dart';
import '../theme/dukenyisizes.dart';
import '../widgets/common.dart';
import 'restock_screen.dart';
import 'stock_movements_sheet.dart';

enum _StockFilter { all, low, out }

enum _StockSort { stock, name, highest }

class StockScreen extends StatefulWidget {
  final ShopStore store;
  final UserRole role;
  final Future<void> Function()? onRefresh;
  const StockScreen(
      {super.key, required this.store, required this.role, this.onRefresh});
  @override
  State<StockScreen> createState() => _StockScreenState();
}

class _StockScreenState extends State<StockScreen> {
  static const _pageSize = 15;
  final _searchController = TextEditingController();
  final _scrollController = ScrollController();
  String query = '';
  _StockFilter filter = _StockFilter.all;
  _StockSort sort = _StockSort.stock;
  String? _category;
  int _page = 0;

  /// Name, SKU, barcode and category are all searchable identifiers.
  bool _matchesQuery(Product product) {
    if (query.isEmpty) return true;
    final q = query.toLowerCase();
    return product.name.toLowerCase().contains(q) ||
        (product.sku?.toLowerCase().contains(q) ?? false) ||
        (product.barcode?.toLowerCase().contains(q) ?? false) ||
        (product.category?.toLowerCase().contains(q) ?? false);
  }

  Future<void> _confirmDelete(Product product) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete product?'),
        content: Text(
          'Delete "${product.name}"? This removes it from stock on this '
          'phone and other devices. Products with sales, restocks, '
          'purchase orders or stock-count history cannot be deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: DukenyiColors.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      widget.store.deleteProduct(product.id, actorRole: widget.role);
    } on ArgumentError catch (e) {
      if (mounted) showMessage(context, e.message.toString());
      return;
    }
    if (!mounted) return;
    await persistChanges(context, widget.store,
        successMessage: 'Product deleted.');
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _openPurchaseOrders() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PurchaseOrdersScreen(store: widget.store),
      ),
    );
  }

  Future<void> _openStockMovements() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => StockMovementsSheet(store: widget.store),
    );
  }

  Future<void> edit([Product? product]) async {
    var saved = false;
    final name = TextEditingController(text: product?.name ?? '');
    final sku = TextEditingController(text: product?.sku ?? '');
    final barcode = TextEditingController(text: product?.barcode ?? '');
    final category = TextEditingController(text: product?.category ?? '');
    final buy = TextEditingController(text: '${product?.buyingPrice ?? 0}');
    final sell = TextEditingController(text: '${product?.sellingPrice ?? 0}');
    final qty = TextEditingController(text: '${product?.quantity ?? 0}');
    final threshold = TextEditingController(
      text: '${product?.lowStockThreshold ?? 5}',
    );
    final target = TextEditingController(
      text:
          '${product?.targetStockLevel ?? ((product?.lowStockThreshold ?? 5) > 0 ? 2 * (product?.lowStockThreshold ?? 5) : 1)}',
    );
    // Captured so the controllers below are disposed only after the
    // sheet has finished leaving the tree; disposing on the sheet's
    // popped future races its exit animation (the still-mounted fields
    // then listen to disposed controllers).
    ModalRoute<dynamic>? sheetRoute;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: DukenyiColors.surface,
      builder: (context) => Builder(
        builder: (sheetContext) {
          sheetRoute ??= ModalRoute.of(sheetContext);
          return Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              20,
              20,
              20 + MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    product == null ? 'Add product' : 'Edit product',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: name,
                    decoration:
                        const InputDecoration(labelText: 'Product name'),
                  ),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(bottom: 4),
                    title: Text(
                      'Optional details',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    subtitle: const Text('SKU, barcode and category'),
                    children: [
                      for (final field in [
                        (sku, 'SKU'),
                        (barcode, 'Barcode'),
                        (category, 'Category'),
                      ])
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: TextField(
                            controller: field.$1,
                            textCapitalization: TextCapitalization.words,
                            maxLength: 64,
                            decoration: InputDecoration(
                              labelText: field.$2,
                              counterText: '',
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (product == null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: TextField(
                        controller: buy,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly
                        ],
                        decoration: const InputDecoration(
                          labelText: 'Opening unit cost (KSh)',
                        ),
                      ),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Current weighted-average cost  ${money(product.buyingPrice)}',
                        ),
                      ),
                    ),
                  for (final field in [
                    (sell, 'Selling price (KSh)'),
                    (threshold, 'Low-stock threshold'),
                    (target, 'Target stock level'),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: TextField(
                        controller: field.$1,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly
                        ],
                        decoration: InputDecoration(labelText: field.$2),
                      ),
                    ),
                  if (product == null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: TextField(
                        controller: qty,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly
                        ],
                        decoration: const InputDecoration(
                          labelText: 'Opening stock quantity',
                        ),
                      ),
                    ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () {
                      final values = [
                        buy,
                        sell,
                        qty,
                        threshold,
                        target,
                      ].map((c) => int.tryParse(c.text)).toList();
                      if (name.text.trim().isEmpty ||
                          values.any((v) => v == null) ||
                          values[4]! <= values[3]!) {
                        showMessage(context, 'Complete all product fields.');
                        return;
                      }
                      try {
                        widget.store.saveProduct(
                          Product(
                            id: product?.id ?? widget.store.newId(),
                            name: name.text.trim(),
                            buyingPrice: values[0]!,
                            sellingPrice: values[1]!,
                            quantity: values[2]!,
                            lowStockThreshold: values[3]!,
                            targetStockLevel: values[4]!,
                            sku: sku.text.trim().isEmpty
                                ? null
                                : sku.text.trim(),
                            barcode: barcode.text.trim().isEmpty
                                ? null
                                : barcode.text.trim(),
                            category: category.text.trim().isEmpty
                                ? null
                                : category.text.trim(),
                          ),
                        );
                      } on ArgumentError catch (e) {
                        showMessage(context, e.message.toString());
                        return;
                      }
                      saved = true;
                      Navigator.pop(context);
                    },
                    child: const Text('Save product'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    await sheetRoute?.completed;
    name.dispose();
    sku.dispose();
    barcode.dispose();
    category.dispose();
    buy.dispose();
    sell.dispose();
    qty.dispose();
    threshold.dispose();
    target.dispose();
    if (saved && mounted) {
      await persistChanges(
        context,
        widget.store,
        successMessage: product == null ? 'Product added.' : 'Product updated.',
      );
    }
  }

  /// Bulk-imports products from a CSV file with the same columns as the
  /// exported products.csv: preview with per-row validation first, then
  /// one batched save so sync pushes the journal events together. In
  /// update mode existing products' quantities are preserved (use the
  /// restock/adjust flows to change stock levels).
  Future<void> _importProducts() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['csv'],
    );
    if (file == null || !mounted) return;
    final bytes = await file.readAsBytes();
    if (!mounted) return;
    final String text;
    try {
      text = utf8.decode(bytes);
    } catch (_) {
      showMessage(context, 'That file is not a readable CSV (UTF-8).');
      return;
    }
    final parsed = parseProductsCsv(text);
    if (!mounted) return;
    if (parsed.headerErrors.isNotEmpty || parsed.rows.isEmpty) {
      final message = parsed.headerErrors.isNotEmpty
          ? parsed.headerErrors.join('\n')
          : 'No product rows found in that file.';
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Import products'),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Close'),
            ),
          ],
        ),
      );
      return;
    }

    final existing = widget.store.products;
    var mode = ProductImportMode.addNew;
    final decisions = await showDialog<List<ProductImportDecision>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final plan = planProductImport(
            rows: parsed.rows,
            existing: existing,
            mode: mode,
            newId: widget.store.newId,
          );
          return AlertDialog(
            title: const Text('Import products'),
            content: SizedBox(
              width: 560,
              height: 440,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('${parsed.rows.length} row(s) in file. '
                      '${plan.addCount} to add · ${plan.updateCount} to '
                      'update · ${plan.invalidRows.length} with problems.'),
                  const SizedBox(height: 12),
                  SegmentedButton<ProductImportMode>(
                    segments: const [
                      ButtonSegment(
                          value: ProductImportMode.addNew,
                          label: Text('Add new')),
                      ButtonSegment(
                          value: ProductImportMode.updateExisting,
                          label: Text('Update existing')),
                    ],
                    selected: {mode},
                    onSelectionChanged: (selected) =>
                        setDialogState(() => mode = selected.first),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    mode == ProductImportMode.addNew
                        ? 'Rows that already exist (same product ID, SKU '
                            'or barcode) are reported as problems and '
                            'skipped.'
                        : 'Matched by product ID, SKU or barcode; '
                            'unmatched rows are added. Existing stock '
                            'quantities are not changed.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: ListView(
                      children: [
                        for (final decision in plan.valid)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              decision.isUpdate
                                  ? Icons.sync_outlined
                                  : Icons.check_circle_outline,
                              color: decision.isUpdate
                                  ? DukenyiColors.accent
                                  : DukenyiColors.success,
                            ),
                            title: Text(decision.product.name),
                            subtitle: Text(
                              '${decision.isUpdate ? 'Update' : 'Add'} · '
                              '${money(decision.product.sellingPrice)} · '
                              '${decision.product.quantity} in stock'
                              '${decision.product.sku == null ? '' : ' · SKU ${decision.product.sku}'}',
                            ),
                          ),
                        for (final invalid in plan.invalidRows)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.error_outline,
                                color: DukenyiColors.error),
                            title: Text(invalid.row.name.isEmpty
                                ? 'Row ${invalid.row.line} (no name)'
                                : invalid.row.name),
                            subtitle: Text(invalid.errors.join(' ')),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: plan.valid.isEmpty
                    ? null
                    : () => Navigator.pop(dialogContext, plan.valid),
                child: Text('Import ${plan.valid.length} product(s)'),
              ),
            ],
          );
        },
      ),
    );
    if (decisions == null || decisions.isEmpty || !mounted) return;

    var saved = 0;
    var failures = 0;
    for (final decision in decisions) {
      try {
        widget.store.saveProduct(decision.product);
        saved++;
      } catch (_) {
        failures++;
      }
    }
    // A clean import confirms inside persistChanges (retry-safe); a
    // partial import is a warning, so it stays a manual message here
    // and only once the save itself has succeeded.
    final persisted = await persistChanges(
      context,
      widget.store,
      successMessage: failures == 0 ? 'Imported $saved product(s).' : null,
    );
    if (!mounted) return;
    if (persisted && failures > 0) {
      showMessage(
        context,
        'Imported $saved product(s); $failures could not be saved.',
      );
    }
  }

  Future<void> restock(Product product) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => RestockForm(store: widget.store, product: product),
    );
    if (saved == true && mounted) {
      await persistChanges(context, widget.store,
          successMessage: 'Restock saved.');
    }
  }

  Future<void> showRestockHistory() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => RestockHistory(store: widget.store),
    );
  }

  Future<void> adjust(Product p) async {
    var saved = false;
    var reason = 'Stock count';
    final controller = TextEditingController(text: '${p.quantity}');
    final note = TextEditingController();
    // See edit(): dispose only once the dialog route has finished.
    ModalRoute<dynamic>? dialogRoute;
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
          builder: (context, update) => Builder(
                builder: (dialogContext) {
                  dialogRoute ??= ModalRoute.of(dialogContext);
                  return AlertDialog(
                    title: Text('Adjust ${p.name}'),
                    content: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextField(
                          controller: controller,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly
                          ],
                          onChanged: (_) => update(() {}),
                          decoration: const InputDecoration(
                              labelText: 'Actual stock quantity'),
                        ),
                        Builder(
                          builder: (_) {
                            final value = int.tryParse(controller.text);
                            return Text(
                              value == null
                                  ? 'Current quantity: ${p.quantity}'
                                  : 'Current ${p.quantity} → $value (${value - p.quantity >= 0 ? '+' : ''}${value - p.quantity})',
                            );
                          },
                        ),
                        const SizedBox(height: 12),
                        DropdownButtonFormField<String>(
                          initialValue: reason,
                          decoration:
                              const InputDecoration(labelText: 'Reason'),
                          items: [
                            for (final r in [
                              'Stock count',
                              'Damaged',
                              'Expired',
                              'Lost',
                              'Other'
                            ])
                              DropdownMenuItem(value: r, child: Text(r)),
                          ],
                          onChanged: (v) => update(() => reason = v!),
                        ),
                        if (reason == 'Other')
                          TextField(
                            controller: note,
                            decoration: const InputDecoration(
                              labelText: 'Adjustment reason',
                            ),
                          ),
                      ],
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        onPressed: () {
                          final value = int.tryParse(controller.text);
                          if (value == null ||
                              (reason == 'Other' && note.text.trim().isEmpty)) {
                            showMessage(
                                context, 'Enter a quantity and reason.');
                            return;
                          }
                          try {
                            widget.store.adjustStock(
                              p.id,
                              value,
                              reason:
                                  reason == 'Other' ? note.text.trim() : reason,
                              expectedQuantity: p.quantity,
                              actorRole: widget.role.name,
                            );
                            saved = true;
                            Navigator.pop(context);
                          } on ArgumentError catch (error) {
                            showMessage(context, error.message.toString());
                          }
                        },
                        child: const Text('Save adjustment'),
                      ),
                    ],
                  );
                },
              )),
    );
    await dialogRoute?.completed;
    controller.dispose();
    note.dispose();
    if (saved && mounted) {
      await persistChanges(context, widget.store,
          successMessage: 'Stock adjustment saved.');
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.store,
        builder: (context, _) => _buildStock(context),
      );

  Widget _buildStock(BuildContext context) {
    final allProducts = widget.store.products;
    final lowCount =
        allProducts.where((p) => p.isLowStock && p.quantity > 0).length;
    final outCount = allProducts.where((p) => p.quantity == 0).length;
    final conflicts = allProducts
        .where((p) => (widget.store.stockLedgerBalance(p.id) ?? 0) < 0)
        .length;
    final incomingOrders =
        widget.store.purchaseOrders.where((order) => order.isOpen).length;
    final categories = <String>{
      for (final p in allProducts)
        if (p.category != null && p.category!.trim().isNotEmpty)
          p.category!.trim(),
    }.toList()
      ..sort();
    final activeCategory =
        _category != null && categories.contains(_category) ? _category : null;
    final products = allProducts.where((product) {
      if (!_matchesQuery(product)) {
        return false;
      }
      if (activeCategory != null &&
          product.category?.trim() != activeCategory) {
        return false;
      }
      return switch (filter) {
        _StockFilter.all => true,
        _StockFilter.low => product.quantity > 0 && product.isLowStock,
        _StockFilter.out => product.quantity == 0,
      };
    }).toList()
      ..sort((a, b) {
        switch (sort) {
          case _StockSort.stock:
            final byQuantity = a.quantity.compareTo(b.quantity);
            return byQuantity != 0 ? byQuantity : a.name.compareTo(b.name);
          case _StockSort.name:
            return a.name.toLowerCase().compareTo(b.name.toLowerCase());
          case _StockSort.highest:
            final byQuantity = b.quantity.compareTo(a.quantity);
            return byQuantity != 0 ? byQuantity : a.name.compareTo(b.name);
        }
      });
    final pageCount =
        products.isEmpty ? 1 : (products.length + _pageSize - 1) ~/ _pageSize;
    final currentPage = _page < 0
        ? 0
        : _page >= pageCount
            ? pageCount - 1
            : _page;
    final pageStart = currentPage * _pageSize;
    final visibleProducts = products.skip(pageStart).take(_pageSize).toList();
    return Scaffold(
      // The whole page is one scroll surface: header, metrics, search and
      // the (max 15-item) inventory list scroll together, with pagination
      // as the last item at the bottom.
      body: () {
        final list = ListView(
          controller: _scrollController,
          physics: widget.onRefresh == null
              ? null
              : const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Stock management',
                        style: Theme.of(context)
                            .textTheme
                            .headlineSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Stock history and tools',
                  onSelected: (action) {
                    if (action == 'receipts') showRestockHistory();
                    if (action == 'movements') _openStockMovements();
                    if (action == 'import') _importProducts();
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'receipts',
                      child: _StockMenuItem(
                        icon: Icons.history,
                        title: 'Restock history',
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'movements',
                      child: _StockMenuItem(
                        icon: Icons.swap_vert,
                        title: 'Stock movements',
                      ),
                    ),
                    if (widget.role == UserRole.owner)
                      const PopupMenuItem(
                        value: 'import',
                        child: _StockMenuItem(
                          icon: Icons.upload_file_outlined,
                          title: 'Import products',
                        ),
                      ),
                  ],
                  child: const Padding(
                    padding: EdgeInsets.all(10),
                    child: Icon(Icons.more_vert),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (widget.role == UserRole.owner)
                  FilledButton.icon(
                    onPressed: () => edit(),
                    icon: const Icon(Icons.add, size: 19),
                    label: const Text('Add product'),
                  ),
                OutlinedButton.icon(
                  onPressed: _openPurchaseOrders,
                  icon: const Icon(Icons.local_shipping_outlined, size: 19),
                  label: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Orders'),
                      if (incomingOrders > 0) ...[
                        const SizedBox(width: 6),
                        Text(
                          '$incomingOrders',
                          style: const TextStyle(
                            color: DukenyiColors.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: _StockMetric(
                    label: 'Products',
                    value: '${allProducts.length}',
                    selected: filter == _StockFilter.all,
                    onTap: () => setState(() {
                      filter = _StockFilter.all;
                      _page = 0;
                    }),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _StockMetric(
                    label: 'Low stock',
                    value: '$lowCount',
                    color: DukenyiColors.accent,
                    selected: filter == _StockFilter.low,
                    onTap: () => setState(() {
                      filter = _StockFilter.low;
                      _page = 0;
                    }),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _StockMetric(
                    label: 'Out of stock',
                    value: '$outCount',
                    color: DukenyiColors.error,
                    selected: filter == _StockFilter.out,
                    onTap: () => setState(() {
                      filter = _StockFilter.out;
                      _page = 0;
                    }),
                  ),
                ),
              ],
            ),
            if (conflicts > 0)
              Container(
                margin: const EdgeInsets.only(top: 10),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: DukenyiColors.error.withValues(alpha: .08),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: DukenyiColors.error.withValues(alpha: .25),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.warning_amber_rounded,
                        color: DukenyiColors.error, size: 19),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '$conflicts stock ${conflicts == 1 ? 'conflict' : 'conflicts'} need review',
                        style: const TextStyle(
                          color: DukenyiColors.error,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    onChanged: (value) => setState(() {
                      query = value.trim();
                      _page = 0;
                    }),
                    decoration: InputDecoration(
                      hintText: 'Search name, SKU or barcode',
                      // Dense search height (global size token) so the
                      // field matches the Sort button beside it; border
                      // and radius come from the global input theme.
                      isDense: true,
                      contentPadding: DukenyiSizes.searchFieldPadding,
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Clear search',
                              onPressed: () => setState(() {
                                _searchController.clear();
                                query = '';
                                _page = 0;
                              }),
                              icon: const Icon(Icons.close),
                            ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                PopupMenuButton<_StockSort>(
                  tooltip: 'Sort products',
                  initialValue: sort,
                  onSelected: (value) => setState(() {
                    sort = value;
                    _page = 0;
                  }),
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: _StockSort.stock,
                      child: Text('Lowest stock first'),
                    ),
                    PopupMenuItem(
                      value: _StockSort.name,
                      child: Text('Name A–Z'),
                    ),
                    PopupMenuItem(
                      value: _StockSort.highest,
                      child: Text('Highest stock first'),
                    ),
                  ],
                  child: Container(
                    height: DukenyiSizes.buttonHeight,
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      border: Border.all(color: DukenyiColors.border),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.sort, size: 19),
                        SizedBox(width: 6),
                        Text('Sort'),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            if (categories.isNotEmpty) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                initialValue: activeCategory,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Category',
                  prefixIcon: Icon(Icons.sell_outlined),
                  isDense: true,
                ),
                items: [
                  const DropdownMenuItem<String?>(
                      value: null, child: Text('All categories')),
                  for (final c in categories)
                    DropdownMenuItem<String?>(value: c, child: Text(c)),
                ],
                onChanged: (value) => setState(() {
                  _category = value;
                  _page = 0;
                }),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    filter == _StockFilter.all
                        ? 'Inventory'
                        : filter == _StockFilter.low
                            ? 'Low-stock items'
                            : 'Out-of-stock items',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                Text(
                  '${products.length} ${products.length == 1 ? 'item' : 'items'}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: DukenyiColors.textSecondary,
                      ),
                ),
              ],
            ),
            if (products.isEmpty)
              EmptyState(
                query.isNotEmpty
                    ? 'No products match “$query”.'
                    : filter == _StockFilter.low
                        ? 'No low-stock products.'
                        : filter == _StockFilter.out
                            ? 'No products are out of stock.'
                            : 'No products yet. Add your first product.',
              )
            else
              _StockTable(
                products: visibleProducts,
                startNumber: pageStart + 1,
                role: widget.role,
                ledgerBalanceFor: widget.store.stockLedgerBalance,
                onRestock: restock,
                onAdjust: adjust,
                onEdit: edit,
                onDelete: widget.role == UserRole.owner ? _confirmDelete : null,
              ),
            if (products.length > _pageSize)
              _StockPagination(
                start: pageStart + 1,
                end: (pageStart + _pageSize).clamp(0, products.length),
                total: products.length,
                page: currentPage,
                pageCount: pageCount,
                onPrevious: () {
                  setState(() => _page = currentPage - 1);
                  // Pagination sits at the bottom of the page; return to
                  // the top so the new page's first items are visible.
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
      }(),
    );
  }
}

class _StockMetric extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  const _StockMetric({
    required this.label,
    required this.value,
    required this.onTap,
    this.color = DukenyiColors.primary,
    this.selected = false,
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

class _StockMenuItem extends StatelessWidget {
  final IconData icon;
  final String title;
  final Color? color;

  const _StockMenuItem({
    required this.icon,
    required this.title,
    this.color,
  });

  @override
  Widget build(BuildContext context) => Row(
        children: [
          // Popup menus sit on a light surface wherever this is used,
          // so pin the icon to the dark text colour instead of
          // inheriting the (possibly AppBar-white) icon theme.
          Icon(icon, size: 19, color: color ?? DukenyiColors.textPrimary),
          const SizedBox(width: 12),
          Expanded(child: Text(title)),
        ],
      );
}

class _StockTable extends StatelessWidget {
  final List<Product> products;
  final int startNumber;
  final UserRole role;
  final int? Function(String) ledgerBalanceFor;
  final ValueChanged<Product> onRestock;
  final ValueChanged<Product> onAdjust;
  final ValueChanged<Product> onEdit;
  final ValueChanged<Product>? onDelete;

  const _StockTable({
    required this.products,
    required this.startNumber,
    required this.role,
    required this.ledgerBalanceFor,
    required this.onRestock,
    required this.onAdjust,
    required this.onEdit,
    this.onDelete,
  });

  // Horizontal-only scrolling for the wide table. Vertical scrolling is
  // the page's (see _buildStock), so the table sizes to its rows and the
  // page scrolls through all of them.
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
            DataColumn(label: Text('PRODUCT')),
            DataColumn(label: Text('ON HAND')),
            DataColumn(label: Text('STOCK STATUS')),
            DataColumn(label: Text('UNIT PRICE')),
            DataColumn(label: Text('ACTIONS')),
          ],
          rows: [
            for (var index = 0; index < products.length; index++)
              _productRow(context, products[index], index),
          ],
        ),
      );

  DataRow _productRow(BuildContext context, Product product, int index) {
    final ledgerBalance = ledgerBalanceFor(product.id);
    final statusColor = product.quantity == 0
        ? DukenyiColors.error
        : product.isLowStock
            ? DukenyiColors.accent
            : DukenyiColors.success;
    final status = product.quantity == 0
        ? 'Out'
        : product.isLowStock
            ? 'Low'
            : 'In stock';
    return DataRow(
      cells: [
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
            width: 145,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  product.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  ledgerBalance != null && ledgerBalance < 0
                      ? 'Ledger short ${-ledgerBalance}'
                      : 'Alert at ${product.lowStockThreshold}',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: ledgerBalance != null && ledgerBalance < 0
                            ? DukenyiColors.error
                            : DukenyiColors.textSecondary,
                      ),
                ),
              ],
            ),
          ),
        ),
        DataCell(
          SizedBox(
            width: 45,
            child: Text(
              '${product.quantity}',
              // Same size as the other primary cell text (product
              // name, price): bodyMedium semibold with tabular
              // figures so quantities line up across rows.
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
        DataCell(
          SizedBox(
            width: 104,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    status,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: statusColor,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
                Text(
                  'Target ${product.reorderTarget}',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
          ),
        ),
        DataCell(
          SizedBox(
            width: 106,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(money(product.sellingPrice)),
                if (role == UserRole.owner)
                  Text(
                    'Cost ${money(product.buyingPrice)}',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
              ],
            ),
          ),
        ),
        DataCell(
          SizedBox(
            width: 176,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Expanded(
                  child: Tooltip(
                    message: 'Restock ${product.name}',
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        minimumSize:
                            const Size(0, DukenyiSizes.denseButtonHeight),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: () => onRestock(product),
                      icon: const Icon(Icons.add_box_outlined, size: 16),
                      label: const Text('Restock'),
                    ),
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'More actions for ${product.name}',
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 40, minHeight: 40),
                  onSelected: (action) {
                    if (action == 'adjust') onAdjust(product);
                    if (action == 'edit') onEdit(product);
                    if (action == 'delete') onDelete?.call(product);
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'adjust',
                      child: _StockMenuItem(
                        icon: Icons.tune,
                        title: 'Adjust stock',
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'edit',
                      child: _StockMenuItem(
                        icon: Icons.edit_outlined,
                        title: 'Edit product',
                      ),
                    ),
                    if (onDelete != null)
                      const PopupMenuItem(
                        value: 'delete',
                        child: _StockMenuItem(
                          icon: Icons.delete_outline,
                          title: 'Delete product',
                          color: DukenyiColors.error,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _StockPagination extends StatelessWidget {
  final int start;
  final int end;
  final int total;
  final int page;
  final int pageCount;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  const _StockPagination({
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
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: [
            Expanded(child: Text('$start–$end of $total products')),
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
