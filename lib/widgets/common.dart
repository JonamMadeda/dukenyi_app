import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../theme/dukenyicolors.dart';
import '../theme/dukenyisizes.dart';
import '../repositories/shop_store.dart';

final _thousandsSeparator = RegExp(r'\B(?=(\d{3})+(?!\d))');

String money(int amount) =>
    'KSh ${amount.toString().replaceAllMapped(_thousandsSeparator, (_) => ',')}';
String dateLabel(DateTime d) =>
    '${d.day}/${d.month}  ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// First name to greet the signed-in user by on Home. Falls back to
/// the part before `@` for email-shaped names; null when there is no
/// usable name (local preview/demo), so Home shows a bare greeting.
String? firstNameOf(String? name) {
  final trimmed = name?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  final candidate =
      trimmed.contains('@') ? trimmed.split('@').first.trim() : trimmed;
  if (candidate.isEmpty) return null;
  return candidate.characters.first.toUpperCase() +
      candidate.characters.skip(1).toString();
}

/// Time-of-day greeting shared by the owner and attendant Home pages.
String greetingFor(DateTime now) => now.hour < 12
    ? 'Good morning'
    : now.hour < 17
        ? 'Good afternoon'
        : 'Good evening';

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

/// "Friday 1 January" — the Home date line under the greeting.
String fullDateLabel(DateTime d) =>
    '${_weekdayNames[d.weekday - 1]} ${d.day} ${_monthNames[d.month - 1]}';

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

/// Section heading with an optional right-aligned action ("View all") —
/// the one header pattern for home-style pages, so sections line up
/// instead of each screen inventing its own title/action row.
class SectionHeader extends StatelessWidget {
  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;
  const SectionHeader(this.title, {super.key, this.actionLabel, this.onAction});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [
          Expanded(
            child: Text(title, style: Theme.of(context).textTheme.titleMedium),
          ),
          if (actionLabel != null && onAction != null)
            TextButton(onPressed: onAction, child: Text(actionLabel!)),
        ]),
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

void _showSnackBar(BuildContext context, SnackBar snackBar) {
  final messenger = ScaffoldMessenger.of(context);
  // Replace any toast already on screen instead of queueing behind it,
  // so rapid successive actions report the latest result.
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(snackBar);
}

/// Neutral/informational and error messages (validation, failures).
/// Success confirmations should use [showSuccess] so they are visually
/// distinct (green with a check) from problems.
void showMessage(BuildContext context, String message) {
  _showSnackBar(context, SnackBar(content: Text(message)));
}

/// Success toast for a completed add/update/save: the small pop-up from
/// the bottom of the screen, green with a check so it reads as "done"
/// at a glance. Call only after the change has actually persisted
/// (usually once [persistChanges] has returned true), and from a
/// context that is still mounted (e.g. the caller that opened a sheet,
/// after the sheet has closed) — not from a screen that pops itself.
///
/// [actionLabel]/[onPressed] add a trailing action button (e.g. Undo for
/// a reversible change); the toast then stays up a little longer so
/// there is time to tap it. Only offer an action whose reversal really
/// exists — a fake Undo that does nothing is worse than none.
void showSuccess(
  BuildContext context,
  String message, {
  String? actionLabel,
  VoidCallback? onPressed,
}) {
  _showSnackBar(
    context,
    SnackBar(
      backgroundColor: DukenyiColors.success,
      duration: actionLabel == null
          ? const Duration(seconds: 4)
          : const Duration(seconds: 6),
      content: Row(
        children: [
          const Icon(Icons.check_circle, color: Colors.white),
          const SizedBox(width: 10),
          Expanded(child: Text(message)),
        ],
      ),
      action: actionLabel == null
          ? null
          : SnackBarAction(
              label: actionLabel,
              textColor: Colors.white,
              onPressed: onPressed ?? () {},
            ),
    ),
  );
}

/// Shares [text] via the platform share sheet (WhatsApp, SMS, …).
/// Falls back to copying to the clipboard with [fallbackMessage] when
/// no share target is available (e.g. desktop/web) or sharing fails —
/// the text always reaches the user either way.
Future<void> shareText(
  BuildContext context,
  String text, {
  String? subject,
  required String fallbackMessage,
}) async {
  try {
    final result = await SharePlus.instance
        .share(ShareParams(text: text, subject: subject));
    if (result.status != ShareResultStatus.unavailable) return;
  } catch (_) {
    // Fall through to the clipboard copy below.
  }
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) showSuccess(context, fallbackMessage);
}

/// Flushes the store, toasting on failure (with Retry) so a failed save
/// is never silent. When [successMessage] is given, the matching
/// success toast is shown here — including when the Retry action is
/// what finally saves — so callers do not need a second conditional
/// toast. Returns whether the save succeeded. Prefer this over calling
/// `store.flush()` + [showSuccess] separately at new call sites, but
/// keep the manual toast where the confirmation must wait for further
/// work, or happen from another screen's context after this one pops.
Future<bool> persistChanges(
  BuildContext context,
  ShopStore store, {
  String? successMessage,
}) async {
  try {
    await store.flush();
    if (successMessage != null && context.mounted) {
      showSuccess(context, successMessage);
    }
    return true;
  } catch (_) {
    if (context.mounted) {
      _showSnackBar(
        context,
        SnackBar(
          backgroundColor: DukenyiColors.error,
          content: const Text('Could not save locally. Check device storage.'),
          action: SnackBarAction(
            label: 'Retry',
            onPressed: () {
              if (context.mounted) {
                persistChanges(context, store, successMessage: successMessage);
              }
            },
          ),
        ),
      );
    }
    return false;
  }
}
