import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../models/product.dart';
import '../models/sale.dart';
import '../models/userrole.dart';
import '../repositories/shop_store.dart';
import '../sync/shop_sync_service.dart';
import '../theme/dukenyicolors.dart';
import '../theme/dukenyisizes.dart';
import '../widgets/common.dart';
import 'barcode_scanner_screen.dart';
import 'sale_receipt_sheet.dart';

class SaleScreen extends StatefulWidget {
  final ShopStore store;
  final UserRole role;
  final String? operatorId;
  final String? operatorName;
  final ShopSyncService? syncService;
  const SaleScreen({
    super.key,
    required this.store,
    required this.role,
    this.operatorId,
    this.operatorName,
    this.syncService,
  });

  @override
  State<SaleScreen> createState() => _SaleScreenState();
}

class _SaleScreenState extends State<SaleScreen> {
  final search = TextEditingController();
  final Map<String, int> cart = {};
  final Map<String, int> cartPrices = {};
  String query = '';
  String selectedCategory = 'All';
  bool includeOutOfStock = false;

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void add(Product product) {
    if ((widget.store.stockLedgerBalance(product.id) ?? 0) < 0) {
      showMessage(context, 'Reconcile this product’s stock before selling.');
      return;
    }
    final selected = cart[product.id] ?? 0;
    if (selected >= product.quantity) {
      showMessage(context, 'All available stock is already in the basket.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      cartPrices.putIfAbsent(product.id, () => product.sellingPrice);
      cart[product.id] = selected + 1;
    });
  }

  void _onSearchSubmitted(String value) => _handleCode(value, fromScan: false);

  Future<void> _scanCode() async {
    final code = await showBarcodeScanner(context);
    if (code == null || !mounted) return;
    _handleCode(code, fromScan: true);
  }

  void _handleCode(String value, {required bool fromScan}) {
    final code = value.trim().toLowerCase();
    if (code.isEmpty) return;
    final matches = widget.store.products
        .where((product) =>
            product.sku?.trim().toLowerCase() == code ||
            product.barcode?.trim().toLowerCase() == code)
        .toList();
    if (matches.length > 1) {
      showMessage(context, 'This code matches more than one product.');
      return;
    }
    if (matches.isNotEmpty) {
      final product = matches.single;
      if (product.quantity <= 0) {
        showMessage(context, '${product.name} is out of stock.');
        return;
      }
      add(product);
      setState(() {
        search.clear();
        query = '';
      });
    } else if (fromScan) {
      // No exact SKU/barcode match — filter the grid by the scanned
      // text so partial/name matches still surface.
      setState(() {
        search.text = value.trim();
        query = value.trim();
      });
    }
  }

  Map<String, int> _recentNetUnitsSold() {
    final returned = <String, Map<String, int>>{};
    for (final saleReturn in widget.store.saleReturns) {
      final quantities = returned.putIfAbsent(saleReturn.saleId, () => {});
      for (final item in saleReturn.items) {
        quantities.update(
          item.productId,
          (quantity) => quantity + item.quantity,
          ifAbsent: () => item.quantity,
        );
      }
    }
    final since = DateTime.now().subtract(const Duration(days: 30));
    final sold = <String, int>{};
    for (final sale in widget.store.sales) {
      if (sale.voided || sale.createdAt.isBefore(since)) continue;
      for (final item in sale.items) {
        final netQuantity =
            item.quantity - (returned[sale.id]?[item.productId] ?? 0);
        if (netQuantity > 0) {
          sold.update(
            item.productId,
            (quantity) => quantity + netQuantity,
            ifAbsent: () => netQuantity,
          );
        }
      }
    }
    return sold;
  }

  Future<void> checkout() async {
    if (cart.isEmpty) return;
    final sale = await showModalBottomSheet<Sale>(
      context: context,
      isScrollControlled: true,
      backgroundColor: DukenyiColors.background,
      builder: (_) => _CheckoutSheet(
        store: widget.store,
        role: widget.role,
        initialCart: cart,
        initialPrices: cartPrices,
        operatorId: widget.operatorId,
        operatorName: widget.operatorName,
        onCartChanged: (items, prices) {
          if (!mounted) return;
          setState(() {
            cart
              ..clear()
              ..addAll(items);
            cartPrices
              ..clear()
              ..addAll(prices);
          });
        },
      ),
    );
    if (sale != null && mounted) {
      setState(() {
        cart.clear();
        cartPrices.clear();
      });
      await showSaleReceipt(context, sale, onNewSale: () {});
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        // Rebuild on store changes (sales, stock, prices) as well as sync
        // status changes; previously this relied on the scaffold-level
        // builder in main that rebuilt every tab on any change.
        listenable: widget.syncService == null
            ? widget.store
            : Listenable.merge([widget.store, widget.syncService!]),
        builder: (context, _) => _buildPos(context),
      );

  Widget _buildPos(BuildContext context) {
    final products = widget.store.products;
    final categories = products
        .map((product) => product.category?.trim() ?? '')
        .where((category) => category.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    final recentSales = _recentNetUnitsSold();
    final popularIds = recentSales.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final popular = popularIds.take(8).map((entry) => entry.key).toSet();
    final searchTerm = query.trim().toLowerCase();
    final filtered = products.where((product) {
      if (!includeOutOfStock && product.quantity <= 0) return false;
      if (searchTerm.isNotEmpty &&
          !product.name.toLowerCase().contains(searchTerm) &&
          !(product.sku?.toLowerCase().contains(searchTerm) ?? false) &&
          !(product.barcode?.toLowerCase().contains(searchTerm) ?? false)) {
        return false;
      }
      if (selectedCategory == 'Popular' && !popular.contains(product.id)) {
        return false;
      }
      if (selectedCategory != 'All' &&
          selectedCategory != 'Popular' &&
          product.category?.trim() != selectedCategory) {
        return false;
      }
      return true;
    }).toList();
    final outOfStockCount = products.where((p) => p.quantity <= 0).length;
    final count = cart.values.fold<int>(0, (a, b) => a + b);
    final pendingSyncCount = widget.store.pendingEventCount;
    final syncStatus = widget.syncService?.status;
    final lastSyncAt = syncStatus?.lastPushAt;
    // Only warn when cloud sync genuinely needs attention: it errored, or
    // nothing has synced for over a day. A merely-pending automatic sync
    // (debounced push seconds away, or the initial sync still running)
    // is normal operation and must not scare the user with a warning
    // after every sale.
    final syncIsStale = widget.syncService != null &&
        lastSyncAt != null &&
        DateTime.now().difference(lastSyncAt) > const Duration(hours: 24);
    final syncNeedsAttention =
        syncStatus?.state == ShopSyncState.error || syncIsStale;
    final pendingSyncLabel = pendingSyncCount > 0
        ? '$pendingSyncCount change(s) are waiting to sync. '
        : '';
    final conflictProducts = products
        .where(
            (product) => (widget.store.stockLedgerBalance(product.id) ?? 0) < 0)
        .toList();
    final total = products.fold<int>(
      0,
      (sum, p) => sum + p.sellingPrice * (cart[p.id] ?? 0),
    );

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: TextField(
            controller: search,
            onChanged: (value) => setState(() => query = value),
            onSubmitted: _onSearchSubmitted,
            decoration: InputDecoration(
              hintText: 'Search name, SKU or scan barcode',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Scan barcode',
                    onPressed: _scanCode,
                    icon: const Icon(Icons.qr_code_scanner),
                  ),
                  if (query.isNotEmpty)
                    IconButton(
                      tooltip: 'Clear search',
                      onPressed: () => setState(() {
                        search.clear();
                        query = '';
                      }),
                      icon: const Icon(Icons.close),
                    ),
                ],
              ),
              // Global dense search-field size (theme + tokens).
              isDense: true,
              contentPadding: DukenyiSizes.searchFieldPadding,
            ),
          ),
        ),
        SizedBox(
          height: DukenyiSizes.buttonHeight,
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            scrollDirection: Axis.horizontal,
            children: [
              for (final category in ['All', 'Popular', ...categories])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label:
                        Text(category == 'Popular' ? 'Top sellers' : category),
                    selected: selectedCategory == category,
                    onSelected: (_) =>
                        setState(() => selectedCategory = category),
                  ),
                ),
              FilterChip(
                label: Text('Out of stock ($outOfStockCount)'),
                selected: includeOutOfStock,
                onSelected: (selected) =>
                    setState(() => includeOutOfStock = selected),
              ),
            ],
          ),
        ),
        if (conflictProducts.isNotEmpty)
          _SaleNotice(
            icon: Icons.warning_amber_rounded,
            message:
                '${conflictProducts.length} product(s) need a stock count before selling.',
            isWarning: true,
          ),
        if (syncNeedsAttention)
          _SaleNotice(
            icon: Icons.cloud_off_outlined,
            message: syncStatus?.state == ShopSyncState.error
                ? '$pendingSyncLabel${syncStatus?.message ?? 'Cloud sync is unavailable.'} Avoid selling the same stock offline on another device.'
                : lastSyncAt == null
                    ? '${pendingSyncLabel}Cloud sync has not completed yet. Sales stay saved on this phone; avoid selling the same stock offline on another device.'
                    : '${pendingSyncLabel}Last cloud sync: ${dateLabel(lastSyncAt.toLocal())}. Sales stay saved here; avoid selling the same stock offline on another device.',
            isWarning: true,
            actionLabel:
                syncStatus?.state == ShopSyncState.syncing ? null : 'Sync now',
            onAction: widget.syncService == null
                ? null
                : () async {
                    final status = await widget.syncService!.syncNow();
                    if (!context.mounted) return;
                    if (status.isSynced) {
                      showSuccess(context, 'Synced with cloud.');
                    } else {
                      showMessage(
                        context,
                        status.message ?? 'Could not reach cloud sync.',
                      );
                    }
                  },
          ),
        Expanded(
          child: filtered.isEmpty
              ? EmptyState(products.isNotEmpty && !includeOutOfStock
                  ? 'No in-stock products match'
                  : 'No matching products')
              : LayoutBuilder(builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final columns = width >= 1050
                      ? 5
                      : width >= 800
                          ? 4
                          : width >= 520
                              ? 3
                              : 2;
                  return GridView.builder(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      crossAxisSpacing: 14,
                      mainAxisSpacing: 14,
                      mainAxisExtent: 124,
                    ),
                    itemCount: filtered.length,
                    itemBuilder: (context, index) {
                      final product = filtered[index];
                      return _ProductTile(
                        product: product,
                        showQuantity: widget.role == UserRole.owner,
                        selected: cart[product.id] ?? 0,
                        stockConflict:
                            (widget.store.stockLedgerBalance(product.id) ?? 0) <
                                0,
                        onAdd: () => add(product),
                      );
                    },
                  );
                }),
        ),
        Material(
          color: DukenyiColors.surface,
          elevation: 4,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                            '$count ${count == 1 ? 'item' : 'items'} in basket',
                            style: TextStyle(
                              color: DukenyiColors.textSecondary,
                              fontSize: 12,
                            )),
                        Text(money(total),
                            style: TextStyle(
                              fontSize: 23,
                              fontWeight: FontWeight.bold,
                              color: DukenyiColors.primary,
                            )),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: cart.isEmpty ? null : checkout,
                    icon: const Icon(Icons.shopping_basket_outlined),
                    label: const Text('Review & pay'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ProductTile extends StatelessWidget {
  final Product product;
  final int selected;
  final bool showQuantity;
  final bool stockConflict;
  final VoidCallback onAdd;
  const _ProductTile({
    required this.product,
    required this.selected,
    required this.showQuantity,
    required this.stockConflict,
    required this.onAdd,
  });

  @override
  Widget build(BuildContext context) {
    final available = stockConflict ? 0 : product.quantity - selected;
    final lowStock = available > 0 && available <= product.lowStockThreshold;
    return Material(
      color: selected > 0 ? const Color(0xFFFFF1E2) : DukenyiColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: selected > 0 ? DukenyiColors.accent : DukenyiColors.border,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: available > 0 ? onAdd : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      available == 0
                          ? stockConflict
                              ? 'Reconcile stock'
                              : selected > 0
                                  ? 'All in basket'
                                  : 'Out of stock'
                          : lowStock
                              ? showQuantity
                                  ? '$available · Low stock'
                                  // Attendants see the exact count only
                                  // when it is low — enough to answer
                                  // "how many are left?" at the counter.
                                  : 'Only $available left'
                              : showQuantity
                                  ? '$available available'
                                  : 'Available',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: lowStock
                            ? DukenyiColors.accent
                            : DukenyiColors.textSecondary,
                        fontWeight:
                            lowStock ? FontWeight.w700 : FontWeight.normal,
                      ),
                    ),
                  ),
                  if (selected > 0)
                    Text('×$selected',
                        style: const TextStyle(
                          color: DukenyiColors.primary,
                          fontWeight: FontWeight.bold,
                        )),
                ],
              ),
              const SizedBox(height: 6),
              Expanded(
                child: Text(product.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      height: 1.15,
                      fontWeight: FontWeight.w700,
                    )),
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(money(product.sellingPrice),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: DukenyiColors.primary,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        )),
                  ),
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: available > 0
                          ? DukenyiColors.primary
                          : DukenyiColors.border,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.add,
                        size: 20,
                        color: available > 0
                            ? Colors.white
                            : DukenyiColors.textSecondary),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SaleNotice extends StatelessWidget {
  final IconData icon;
  final String message;
  final bool isWarning;
  final String? actionLabel;
  final VoidCallback? onAction;
  const _SaleNotice({
    required this.icon,
    required this.message,
    this.isWarning = false,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.fromLTRB(20, 2, 20, 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: isWarning ? const Color(0xFFFFF1E2) : DukenyiColors.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isWarning ? DukenyiColors.accent : DukenyiColors.border,
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 18,
              color: isWarning ? DukenyiColors.accent : DukenyiColors.primary,
            ),
            const SizedBox(width: 8),
            Expanded(
                child: Text(message, style: const TextStyle(fontSize: 12))),
            if (actionLabel != null && onAction != null)
              TextButton(
                onPressed: onAction,
                child: Text(actionLabel!),
              ),
          ],
        ),
      );
}

class _CheckoutSheet extends StatefulWidget {
  final ShopStore store;
  final UserRole role;
  final Map<String, int> initialCart;
  final Map<String, int> initialPrices;
  final String? operatorId;
  final String? operatorName;
  final void Function(Map<String, int>, Map<String, int>) onCartChanged;
  const _CheckoutSheet({
    required this.store,
    required this.role,
    required this.initialCart,
    required this.initialPrices,
    required this.operatorId,
    required this.operatorName,
    required this.onCartChanged,
  });

  @override
  State<_CheckoutSheet> createState() => _CheckoutSheetState();
}

class _CheckoutSheetState extends State<_CheckoutSheet> {
  late final Map<String, int> cart = Map.of(widget.initialCart);
  late final Map<String, int> selectedPrices = Map.of(widget.initialPrices);
  final discountController = TextEditingController();
  final discountReasonController = TextEditingController();
  final paymentReferenceController = TextEditingController();
  final cashReceivedController = TextEditingController();
  PaymentMethod payment = PaymentMethod.cash;
  bool mpesaConfirmed = false;
  String? error;
  bool recorded = false;
  bool busy = false;
  Sale? recordedSale;

  @override
  void dispose() {
    discountController.dispose();
    discountReasonController.dispose();
    paymentReferenceController.dispose();
    cashReceivedController.dispose();
    super.dispose();
  }

  void change(Product product, int delta) {
    final next = (cart[product.id] ?? 0) + delta;
    if (next > product.quantity ||
        (delta > 0 && (widget.store.stockLedgerBalance(product.id) ?? 0) < 0)) {
      return;
    }
    setState(() {
      if (next <= 0) {
        cart.remove(product.id);
        selectedPrices.remove(product.id);
      } else {
        selectedPrices.putIfAbsent(product.id, () => product.sellingPrice);
        cart[product.id] = next;
      }
      error = null;
    });
    widget.onCartChanged(Map.of(cart), Map.of(selectedPrices));
    if (cart.isEmpty) Navigator.pop(context);
  }

  Future<void> setQuantity(Product product) async {
    var input = '${cart[product.id]}';
    final quantity = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Set quantity · ${product.name}'),
        content: TextFormField(
          initialValue: input,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          onChanged: (value) => input = value,
          decoration: const InputDecoration(labelText: 'Quantity'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(context, int.tryParse(input.trim()) ?? -1),
            child: const Text('Update'),
          ),
        ],
      ),
    );
    if (quantity == null || !mounted) return;
    if (quantity < 0) {
      showMessage(context, 'Enter a whole-number quantity.');
      return;
    }
    if (quantity > product.quantity ||
        (quantity > 0 &&
            (widget.store.stockLedgerBalance(product.id) ?? 0) < 0)) {
      showMessage(context, 'Quantity exceeds available stock.');
      return;
    }
    setState(() {
      if (quantity == 0) {
        cart.remove(product.id);
        selectedPrices.remove(product.id);
      } else {
        cart[product.id] = quantity;
      }
      error = null;
    });
    widget.onCartChanged(Map.of(cart), Map.of(selectedPrices));
    if (cart.isEmpty) Navigator.pop(context);
  }

  Future<void> record() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (!recorded) {
        final products = {for (final p in widget.store.products) p.id: p};
        final currentPrices = {
          for (final id in cart.keys)
            if (products[id] != null) id: products[id]!.sellingPrice,
        };
        final changed = currentPrices.entries.any(
          (entry) => selectedPrices[entry.key] != entry.value,
        );
        if (currentPrices.length != cart.length) {
          throw ArgumentError(
              'A product in this basket is no longer available.');
        }
        if (changed) {
          setState(() {
            selectedPrices
              ..clear()
              ..addAll(currentPrices);
            error =
                'A product price changed. Review the updated total, then record again.';
          });
          widget.onCartChanged(Map.of(cart), Map.of(selectedPrices));
          return;
        }
        final subtotal = cart.entries.fold<int>(
          0,
          (sum, entry) => sum + currentPrices[entry.key]! * entry.value,
        );
        final discount = int.tryParse(discountController.text.trim()) ?? 0;
        if (discountController.text.trim().isNotEmpty &&
            int.tryParse(discountController.text.trim()) == null) {
          throw ArgumentError('Enter the discount as a whole KSh amount.');
        }
        if (discount < 0 || discount > subtotal) {
          throw ArgumentError('Discount cannot exceed the sale subtotal.');
        }
        final cashReceivedText = cashReceivedController.text.trim();
        final cashReceived = payment != PaymentMethod.cash
            ? null
            : cashReceivedText.isEmpty
                ? subtotal - discount
                : int.tryParse(cashReceivedText);
        if (payment == PaymentMethod.cash && cashReceived == null) {
          throw ArgumentError('Enter cash received as a whole KSh amount.');
        }
        final reference = paymentReferenceController.text.trim();
        recordedSale = widget.store.recordSale(
          cart,
          payment,
          widget.role,
          expectedSellingPrices: selectedPrices,
          discountAmount: discount,
          discountReason: discountReasonController.text,
          paymentReference:
              payment == PaymentMethod.mpesa && reference.isNotEmpty
                  ? reference
                  : null,
          cashReceived: cashReceived,
          paymentConfirmed: payment == PaymentMethod.cash || mpesaConfirmed,
          operatorId: widget.operatorId,
          operatorName: widget.operatorName,
        );
        recorded = true;
      }
      await widget.store.flush();
      if (mounted) Navigator.pop(context, recordedSale);
    } on ArgumentError catch (e) {
      if (mounted) setState(() => error = e.message.toString());
    } catch (_) {
      if (mounted) {
        setState(
            () => error = 'Could not save locally. Check storage and retry.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.store,
        builder: (context, _) => _buildCheckout(context),
      );

  Widget _buildCheckout(BuildContext context) {
    final products = widget.store.products;
    final productsById = {for (final p in products) p.id: p};
    final lines = [
      for (final p in products)
        if (cart.containsKey(p.id)) p,
    ];
    final priceChanged = cart.entries.any(
      (entry) =>
          productsById[entry.key] != null &&
          selectedPrices[entry.key] != productsById[entry.key]!.sellingPrice,
    );
    final subtotal = lines.fold<int>(
      0,
      (sum, p) => sum + p.sellingPrice * cart[p.id]!,
    );
    final discount = int.tryParse(discountController.text.trim()) ?? 0;
    final total = discount > subtotal ? 0 : subtotal - discount;
    final cashText = cashReceivedController.text.trim();
    final previewCash = payment == PaymentMethod.cash
        ? cashText.isEmpty
            ? total
            : int.tryParse(cashText)
        : null;
    final count = cart.values.fold<int>(0, (a, b) => a + b);
    return PopScope(
      canPop: !recorded && !busy,
      child: SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .85,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Review & pay',
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close checkout',
                      onPressed: recorded || busy
                          ? null
                          : () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                Text('$count ${count == 1 ? 'item' : 'items'}',
                    style: const TextStyle(
                      color: DukenyiColors.textSecondary,
                    )),
                const Divider(),
                Flexible(
                  child: lines.isEmpty
                      ? const EmptyState('Basket is empty')
                      : ListView.separated(
                          shrinkWrap: true,
                          itemCount: lines.length,
                          separatorBuilder: (_, __) =>
                              const Divider(height: 16),
                          itemBuilder: (context, index) {
                            final p = lines[index];
                            final qty = cart[p.id]!;
                            final conflict =
                                (widget.store.stockLedgerBalance(p.id) ?? 0) <
                                    0;
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(p.name,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 16,
                                    )),
                                Text(
                                  '$qty × ${money(p.sellingPrice)}',
                                  style: const TextStyle(
                                    color: DukenyiColors.textSecondary,
                                  ),
                                ),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        money(p.sellingPrice * qty),
                                        style: const TextStyle(
                                          color: DukenyiColors.primary,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Remove one ${p.name}',
                                      onPressed: recorded || busy
                                          ? null
                                          : () => change(p, -1),
                                      icon: const Icon(
                                          Icons.remove_circle_outline),
                                    ),
                                    TextButton(
                                      onPressed: recorded || busy
                                          ? null
                                          : () => setQuantity(p),
                                      child: Text('$qty'),
                                    ),
                                    IconButton(
                                      tooltip: 'Add one ${p.name}',
                                      onPressed: !recorded &&
                                              !busy &&
                                              !conflict &&
                                              qty < p.quantity
                                          ? () => change(p, 1)
                                          : null,
                                      icon:
                                          const Icon(Icons.add_circle_outline),
                                    ),
                                  ],
                                ),
                              ],
                            );
                          },
                        ),
                ),
                if (priceChanged)
                  const _SaleNotice(
                    icon: Icons.price_change_outlined,
                    message:
                        'A product price changed. The new total is shown; confirm it before recording.',
                    isWarning: true,
                  ),
                if (widget.role == UserRole.owner && !recorded)
                  TextField(
                    controller: discountController,
                    enabled: !busy,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setState(() => error = null),
                    decoration: const InputDecoration(
                      labelText:
                          'Discount (optional, max ${SaleDiscountPolicy.maxPercent}%)',
                    ),
                  ),
                if (widget.role == UserRole.owner && discount > 0)
                  TextField(
                    controller: discountReasonController,
                    enabled: !busy,
                    maxLength: 120,
                    onChanged: (_) => setState(() => error = null),
                    decoration: InputDecoration(
                      labelText: SaleDiscountPolicy.requiresReason(
                              discount, subtotal)
                          ? 'Discount reason (required above ${SaleDiscountPolicy.reasonRequiredAbovePercent}%)'
                          : 'Discount reason (optional)',
                      counterText: '',
                    ),
                  ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Subtotal',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    Text(money(subtotal)),
                  ],
                ),
                if (discount > 0)
                  Row(
                    children: [
                      const Expanded(child: Text('Discount')),
                      Text('-${money(discount)}'),
                    ],
                  ),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Total',
                        style: TextStyle(
                            fontSize: 18, fontWeight: FontWeight.w600),
                      ),
                    ),
                    Text(money(total),
                        style: const TextStyle(
                          fontSize: 23,
                          fontWeight: FontWeight.bold,
                          color: DukenyiColors.primary,
                        )),
                  ],
                ),
                if (payment == PaymentMethod.cash && previewCash != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      previewCash >= total
                          ? 'Change due · ${money(previewCash - total)}'
                          : 'Short by · ${money(total - previewCash)}',
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                        color: DukenyiColors.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                SegmentedButton<PaymentMethod>(
                  segments: [
                    for (final method in PaymentMethod.values)
                      ButtonSegment(value: method, label: Text(method.label)),
                  ],
                  selected: {payment},
                  onSelectionChanged: recorded || busy
                      ? null
                      : (value) => setState(() {
                            payment = value.first;
                            error = null;
                          }),
                ),
                if (payment == PaymentMethod.mpesa && !recorded)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: TextField(
                      controller: paymentReferenceController,
                      enabled: !busy,
                      textCapitalization: TextCapitalization.characters,
                      maxLength: 64,
                      decoration: const InputDecoration(
                        labelText: 'M-Pesa transaction reference (required)',
                        counterText: '',
                      ),
                    ),
                  ),
                if (payment == PaymentMethod.cash && !recorded)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: TextField(
                      controller: cashReceivedController,
                      enabled: !busy,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      onChanged: (_) => setState(() => error = null),
                      decoration: const InputDecoration(
                        labelText: 'Cash received (blank = exact amount)',
                        prefixText: 'KSh ',
                      ),
                    ),
                  ),
                if (payment == PaymentMethod.mpesa && !recorded)
                  CheckboxListTile(
                    value: mpesaConfirmed,
                    onChanged: busy
                        ? null
                        : (value) => setState(() {
                              mpesaConfirmed = value ?? false;
                              error = null;
                            }),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text('I confirmed the payment was received'),
                  ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(error!,
                        style: const TextStyle(color: DukenyiColors.error)),
                  ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: cart.isEmpty || busy ? null : record,
                  child: Text(
                    busy
                        ? 'Saving…'
                        : recorded
                            ? 'Retry save'
                            : priceChanged
                                ? 'Review updated total'
                                : 'Record sale',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
