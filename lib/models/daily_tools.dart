class ClosingRecord {
  final String id;
  final DateTime day;
  final DateTime recordedAt;
  final int expectedCash;
  final int expectedMpesa;
  final int actualCash;
  final int actualMpesa;
  const ClosingRecord({
    required this.id,
    required this.day,
    required this.recordedAt,
    required this.expectedCash,
    required this.expectedMpesa,
    required this.actualCash,
    required this.actualMpesa,
  });
  int get cashDifference => actualCash - expectedCash;
  int get mpesaDifference => actualMpesa - expectedMpesa;
}

class CountLine {
  final String productId;
  final String productName;
  final int expected;
  final int actual;
  const CountLine({
    required this.productId,
    required this.productName,
    required this.expected,
    required this.actual,
  });
  int get difference => actual - expected;
}

class StockCountRecord {
  final String id;
  final DateTime date;
  final List<CountLine> lines;
  final String actorRole;
  const StockCountRecord(
      {required this.id,
      required this.date,
      required this.lines,
      this.actorRole = 'unknown'});
}
