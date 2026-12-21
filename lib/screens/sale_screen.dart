import 'package:material_ui/material_ui.dart';

import '../models/product.dart';
import '../models/userrole.dart';
import '../repositories/shop_store.dart';
import '../theme/dukenyicolors.dart';
import '../widgets/common.dart';

class SaleScreen extends StatefulWidget {
  final ShopStore store;
  final UserRole role;
  const SaleScreen({super.key, required this.store, required this.role});

  @override
  State<SaleScreen> createState() => _SaleScreenState();
}

class _SaleScreenState extends State<SaleScreen> {
  final search = TextEditingController();
  final Map<String, int> cart = {};
  String query = '';

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void add(Product product) {
    final selected = cart[product.id] ?? 0;
    if (selected >= product.quantity) {
      showMessage(context, 'All available stock is already in the basket.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => cart[product.id] = selected + 1);
  }

  Future<void> checkout() async {
    if (cart.isEmpty) return;
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: DukenyiColors.background,
      builder: (_) => _CheckoutSheet(
        store: widget.store,
        role: widget.role,
        initialCart: cart,
        onCartChanged: (items) {
          if (!mounted) return;
          setState(() {
            cart
              ..clear()
              ..addAll(items);
          });
        },
      ),
    );
    if (saved == true && mounted) {
      setState(() {
        cart.clear();
        search.clear();
        query = '';
      });
      showMessage(context, 'Sale recorded.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final products = widget.store.products;
    final filtered = products
        .where((p) => p.name.toLowerCase().contains(query.trim().toLowerCase()))
        .toList();
    final count = cart.values.fold<int>(0, (a, b) => a + b);
    final total = products.fold<int>(
      0,
      (sum, p) => sum + p.sellingPrice * (cart[p.id] ?? 0),
    );

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: TextField(
            controller: search,
            onChanged: (value) => setState(() => query = value),
            decoration: InputDecoration(
              hintText: 'Search products',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear search',
                      onPressed: () => setState(() {
                        search.clear();
                        query = '';
                      }),
                      icon: const Icon(Icons.close),
                    ),
              isDense: true,
            ),
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? const EmptyState('No matching products')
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
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      crossAxisSpacing: 10,
                      mainAxisSpacing: 10,
                      mainAxisExtent: 124,
                    ),
                    itemCount: filtered.length,
                    itemBuilder: (context, index) {
                      final product = filtered[index];
                      return _ProductTile(
                        product: product,
                        showQuantity: widget.role == UserRole.owner,
                        selected: cart[product.id] ?? 0,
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
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                            '$count ${count == 1 ? 'item' : 'items'} in basket',
                            style: const TextStyle(
                              color: DukenyiColors.textSecondary,
                              fontSize: 12,
                            )),
                        Text(money(total),
                            style: const TextStyle(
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
                    label: const Text('Checkout'),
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
  final VoidCallback onAdd;
  const _ProductTile({
    required this.product,
    required this.selected,
    required this.showQuantity,
    required this.onAdd,
  });

  @override
  Widget build(BuildContext context) {
    final available = product.quantity - selected;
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
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      available == 0
                          ? (selected > 0 ? 'All in basket' : 'Out of stock')
                          : showQuantity
                              ? '$available available'
                              : 'Available',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: DukenyiColors.textSecondary,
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

class _CheckoutSheet extends StatefulWidget {
  final ShopStore store;
  final UserRole role;
  final Map<String, int> initialCart;
  final ValueChanged<Map<String, int>> onCartChanged;
  const _CheckoutSheet({
    required this.store,
    required this.role,
    required this.initialCart,
    required this.onCartChanged,
  });

  @override
  State<_CheckoutSheet> createState() => _CheckoutSheetState();
}

class _CheckoutSheetState extends State<_CheckoutSheet> {
  late final Map<String, int> cart = Map.of(widget.initialCart);
  PaymentMethod payment = PaymentMethod.cash;
  String? error;
  bool recorded = false;
  bool busy = false;

  void change(Product product, int delta) {
    final next = (cart[product.id] ?? 0) + delta;
    if (next > product.quantity) return;
    setState(() {
      if (next <= 0) {
        cart.remove(product.id);
      } else {
        cart[product.id] = next;
      }
      error = null;
    });
    widget.onCartChanged(cart);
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
        widget.store.recordSale(cart, payment, widget.role);
        recorded = true;
      }
      await widget.store.flush();
      if (mounted) Navigator.pop(context, true);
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
  Widget build(BuildContext context) {
    final products = widget.store.products;
    final lines = [
      for (final p in products)
        if (cart.containsKey(p.id)) p,
    ];
    final total = lines.fold<int>(
      0,
      (sum, p) => sum + p.sellingPrice * cart[p.id]!,
    );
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
                        child: Text('Checkout',
                            style: Theme.of(context).textTheme.headlineSmall)),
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
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(p.name,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 16,
                                    )),
                                Row(
                                  children: [
                                    Expanded(
                                        child: Text(money(p.sellingPrice * qty),
                                            style: const TextStyle(
                                              color: DukenyiColors.primary,
                                              fontWeight: FontWeight.w600,
                                            ))),
                                    IconButton(
                                      tooltip: 'Remove one ${p.name}',
                                      onPressed: recorded || busy
                                          ? null
                                          : () => change(p, -1),
                                      icon: const Icon(
                                          Icons.remove_circle_outline),
                                    ),
                                    Text('$qty',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                        )),
                                    IconButton(
                                      tooltip: 'Add one ${p.name}',
                                      onPressed:
                                          !recorded && !busy && qty < p.quantity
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
                const Divider(),
                Row(
                  children: [
                    const Expanded(
                        child: Text('Total',
                            style: TextStyle(
                                fontSize: 18, fontWeight: FontWeight.w600))),
                    Text(money(total),
                        style: const TextStyle(
                          fontSize: 23,
                          fontWeight: FontWeight.bold,
                          color: DukenyiColors.primary,
                        )),
                  ],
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
                      : (value) => setState(() => payment = value.first),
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
                  child: Text(busy
                      ? 'Saving…'
                      : recorded
                          ? 'Retry save'
                          : 'Record sale'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
