/// One restorable backup point (local phone backup or cloud version).
class BackupPoint {
  final String key;
  final DateTime createdAt;
  const BackupPoint(this.key, this.createdAt);
}

String _dayKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String _monthKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}';

String _weekKey(DateTime d) {
  // Monday of the week containing [d] (matches Postgres date_trunc('week')).
  final monday = DateTime(d.year, d.month, d.day - (d.weekday - 1));
  return _dayKey(monday);
}

/// Grandfather-father-son retention shared by local backups and cloud
/// versions: keep the newest 3 overall, every backup from the last 7 days,
/// the newest per week for 12 weeks, the newest per month for 36 months,
/// and the newest per year. Returns the points to keep, newest first.
/// (Daily window trimmed from 30 to 7 days: with weekly/monthly copies
/// also retained, 30 daily full copies costs too much phone storage and
/// exceeds Android's 25 MB Auto Backup quota.)
List<BackupPoint> selectBackupsToKeep(List<BackupPoint> backups, DateTime now) {
  if (backups.isEmpty) return const [];
  final sorted = [...backups]
    ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  final keep = <String>{
    for (final b in sorted.take(3)) b.key,
  };

  void keepNewestPer(String Function(DateTime) bucket, Duration within) {
    final seen = <String>{};
    for (final b in sorted) {
      if (b.createdAt.isBefore(now.subtract(within))) continue;
      if (seen.add(bucket(b.createdAt))) keep.add(b.key);
    }
  }

  keepNewestPer(_dayKey, const Duration(days: 7));
  keepNewestPer(_weekKey, const Duration(days: 84));
  keepNewestPer(_monthKey, const Duration(days: 366 * 3));
  keepNewestPer((d) => '${d.year}', const Duration(days: 366 * 10));

  // Everything from the last 7 days is kept, not just one per day.
  for (final b in sorted) {
    if (!b.createdAt.isBefore(now.subtract(const Duration(days: 7)))) {
      keep.add(b.key);
    }
  }
  return [
    for (final b in sorted)
      if (keep.contains(b.key)) b
  ];
}
