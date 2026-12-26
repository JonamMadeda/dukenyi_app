class DailySummary {
  final int cashSales;
  final int mpesaSales;
  final int profit;
  final int restockSpend;
  final int expenses;
  final int previousTotalSales;
  final int previousNetProfit;
  const DailySummary({
    required this.cashSales,
    required this.mpesaSales,
    required this.profit,
    required this.restockSpend,
    this.expenses = 0,
    this.previousTotalSales = 0,
    this.previousNetProfit = 0,
  });
  int get totalSales => cashSales + mpesaSales;
  int get netProfit => profit - expenses;
  int get marginPercent =>
      totalSales <= 0 ? 0 : (profit * 100 / totalSales).round();
  double? get salesChangePercent => previousTotalSales <= 0
      ? null
      : (totalSales - previousTotalSales) * 100 / previousTotalSales;
  double? get netProfitChangePercent => previousNetProfit <= 0
      ? null
      : (netProfit - previousNetProfit) * 100 / previousNetProfit;
}

enum SummaryPeriod { today, week, month, year }
