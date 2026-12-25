import 'package:material_ui/material_ui.dart';

import '../theme/dukenyicolors.dart';
import '../theme/dukenyisizes.dart';
import '../repositories/shop_store.dart';

final _thousandsSeparator = RegExp(r'\B(?=(\d{3})+(?!\d))');

String money(int amount) =>
    'KSh ${amount.toString().replaceAllMapped(_thousandsSeparator, (_) => ',')}';
String dateLabel(DateTime d) =>
    '${d.day}/${d.month}  ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

class ShopCard extends StatelessWidget {
  final Widget child;
  const ShopCard({super.key, required this.child});
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: DukenyiColors.surface,
          border: Border.all(color: DukenyiColors.border),
          borderRadius: BorderRadius.circular(16),
        ),
        child: child,
      );
}

class BadgeLabel extends StatelessWidget {
  final String label;
  final Color color;
  const BadgeLabel(this.label, {super.key, this.color = DukenyiColors.primary});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .12),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          style: TextStyle(
              color: color, fontWeight: FontWeight.w600, fontSize: 12),
        ),
      );
}

class QuantityStepper extends StatelessWidget {
  final int quantity;
  final VoidCallback? minus;
  final VoidCallback? plus;
  const QuantityStepper({
    super.key,
    required this.quantity,
    required this.minus,
    required this.plus,
  });
  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Decrease quantity',
            onPressed: minus,
            icon: const Icon(Icons.remove_circle_outline),
          ),
          Text('$quantity',
              style: const TextStyle(fontWeight: FontWeight.bold)),
          IconButton(
            tooltip: 'Increase quantity',
            onPressed: plus,
            icon: const Icon(Icons.add_circle_outline),
          ),
        ],
      );
}

class SearchField extends StatelessWidget {
  final ValueChanged<String> onChanged;
  final String hint;
  const SearchField({
    super.key,
    required this.onChanged,
    this.hint = 'Search products',
  });
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          onChanged: onChanged,
          decoration: InputDecoration(
            hintText: hint,
            prefixIcon: const Icon(Icons.search),
            // Dense search-field height from the global size token.
            isDense: true,
            contentPadding: DukenyiSizes.searchFieldPadding,
          ),
        ),
      );
}

class EmptyState extends StatelessWidget {
  final String message;
  const EmptyState(this.message, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(24),
        child: Center(child: Text(message)),
      );
}

void showMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

Future<bool> persistChanges(BuildContext context, ShopStore store) async {
  try {
    await store.flush();
    return true;
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Could not save locally. Check device storage.'),
          action: SnackBarAction(
            label: 'Retry',
            onPressed: () {
              if (context.mounted) persistChanges(context, store);
            },
          ),
        ),
      );
    }
    return false;
  }
}
