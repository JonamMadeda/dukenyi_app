class Expense {
  final String id;
  final String category;
  final String description;
  final int amount;
  final DateTime date;
  final bool voided;
  const Expense({
    required this.id,
    required this.category,
    required this.description,
    required this.amount,
    required this.date,
    this.voided = false,
  });

  Expense asVoided() => Expense(
        id: id,
        category: category,
        description: description,
        amount: amount,
        date: date,
        voided: true,
      );
}
