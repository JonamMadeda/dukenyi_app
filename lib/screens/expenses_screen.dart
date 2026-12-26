import 'package:material_ui/material_ui.dart';

import '../repositories/shop_store.dart';
import '../theme/dukenyicolors.dart';
import '../widgets/common.dart';

class ExpensesSheet extends StatelessWidget {
  final ShopStore store;
  const ExpensesSheet({super.key, required this.store});

  Future<void> addExpense(BuildContext context) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ExpenseForm(store: store),
    );
    if (saved == true && context.mounted) {
      showSuccess(context, 'Expense recorded.');
    }
  }

  Future<void> voidExpense(BuildContext context, String id) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Void expense?'),
        content:
            const Text('This expense will be excluded from profit totals.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Void expense')),
        ],
      ),
    );
    if (confirmed == true && context.mounted) {
      store.voidExpense(id);
      await persistChanges(context, store,
          successMessage: 'Expense voided.');
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: FractionallySizedBox(
          heightFactor: .85,
          child: ListenableBuilder(
            listenable: store,
            builder: (context, _) => Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                          child: Text('Expenses',
                              style:
                                  Theme.of(context).textTheme.headlineSmall)),
                      IconButton(
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.close)),
                    ],
                  ),
                  FilledButton.icon(
                    onPressed: () => addExpense(context),
                    icon: const Icon(Icons.add),
                    label: const Text('Record expense'),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: store.expenses.isEmpty
                        ? const EmptyState('No expenses recorded')
                        : ListView.builder(
                            itemCount: store.expenses.length,
                            itemBuilder: (context, index) {
                              final expense = store.expenses[index];
                              return ShopCard(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                            child: Text(expense.description,
                                                style: const TextStyle(
                                                    fontWeight:
                                                        FontWeight.bold))),
                                        Text(money(expense.amount)),
                                      ],
                                    ),
                                    Text(
                                        '${expense.category} · ${dateLabel(expense.date)}',
                                        style: const TextStyle(
                                            color: DukenyiColors.textSecondary)),
                                    if (expense.voided)
                                      const Text('Voided',
                                          style: TextStyle(
                                              color: DukenyiColors.error))
                                    else
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: TextButton(
                                          onPressed: () =>
                                              voidExpense(context, expense.id),
                                          child: const Text('Void'),
                                        ),
                                      ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

class _ExpenseForm extends StatefulWidget {
  final ShopStore store;
  const _ExpenseForm({required this.store});
  @override
  State<_ExpenseForm> createState() => _ExpenseFormState();
}

class _ExpenseFormState extends State<_ExpenseForm> {
  final description = TextEditingController();
  final amount = TextEditingController();
  String category = 'Rent';
  DateTime date = DateTime.now();
  bool recorded = false;
  bool busy = false;
  String? error;

  @override
  void dispose() {
    description.dispose();
    amount.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (busy) return;
    final value = int.tryParse(amount.text);
    if (!recorded &&
        (value == null || value <= 0 || description.text.trim().isEmpty)) {
      setState(() => error = 'Enter a description and positive amount.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (!recorded) {
        widget.store.recordExpense(category, description.text, value!, date);
        recorded = true;
      }
      await widget.store.flush();
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Could not save locally. Please retry.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !recorded && !busy,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
              20, 20, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Record expense',
                    style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: category,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: [
                    for (final c in [
                      'Transport',
                      'Rent',
                      'Supplies',
                      'Wages',
                      'Other'
                    ])
                      DropdownMenuItem(value: c, child: Text(c)),
                  ],
                  onChanged:
                      recorded ? null : (v) => setState(() => category = v!),
                ),
                const SizedBox(height: 12),
                TextField(
                    controller: description,
                    enabled: !recorded,
                    decoration:
                        const InputDecoration(labelText: 'Description')),
                const SizedBox(height: 12),
                TextField(
                    controller: amount,
                    enabled: !recorded,
                    keyboardType: TextInputType.number,
                    decoration:
                        const InputDecoration(labelText: 'Amount (KSh)')),
                TextButton.icon(
                  onPressed: recorded
                      ? null
                      : () async {
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: date,
                            firstDate: DateTime(2000),
                            lastDate: DateTime.now(),
                          );
                          if (picked != null && mounted) {
                            setState(() => date = picked);
                          }
                        },
                  icon: const Icon(Icons.calendar_today),
                  label: Text('${date.day}/${date.month}/${date.year}'),
                ),
                if (error != null)
                  Text(error!,
                      style: const TextStyle(color: DukenyiColors.error)),
                FilledButton(
                    onPressed: busy ? null : save,
                    child: Text(busy
                        ? 'Saving…'
                        : recorded
                            ? 'Retry save'
                            : 'Save expense')),
              ],
            ),
          ),
        ),
      );
}
