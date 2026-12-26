import 'dart:async';

import 'package:sembast/sembast.dart';

import '../data/backup_compression.dart';
import '../data/backup_retention.dart';
import '../data/backup_status_store.dart';
import '../data/ids.dart';
import '../data/shop_snapshot.dart';
import '../sync/shop_event.dart';

import 'database_factory.dart';
import 'local_shop_store.dart';
import 'seed/shop_seed_source.dart';

typedef ShopData = Map<String, Object?>;

/// Summary of one restorable on-device backup.
class LocalBackupInfo {
  final String key;
  final DateTime createdAt;
  final String reason;
  final Map<String, int> counts;
  const LocalBackupInfo({
    required this.key,
    required this.createdAt,
    required this.reason,
    required this.counts,
  });
  int get sales => counts['sales'] ?? 0;
  int get products => counts['products'] ?? 0;
}

class _BackupEntry {
  final String key;
  final DateTime createdAt;
  final String reason;
  final ShopData data;
  const _BackupEntry(this.key, this.createdAt, this.reason, this.data);
}

/// Sembast-backed store with rotating on-device backups.
///
/// Layout: the main database (`<name>`) holds the live `state` record. A
/// separate database file (`<name>.backups`) holds timestamped snapshot
/// copies plus quarantined unreadable state, so corruption of the main
/// file does not take the backups with it. Backups are pruned with the
/// same grandfather-father-son retention used for cloud versions
/// (see `backup_retention.dart`): newest 3 always, all of the last 30
/// days, newest per week for 12 weeks, per month for 36 months, per year.
class PersistentShopStore extends LocalShopStore {
  final Database _database;
  final Database? _backupDatabase;
  static final _records = stringMapStoreFactory.store('shop');
  static final _backups = stringMapStoreFactory.store('backups');
  static final _quarantine = stringMapStoreFactory.store('quarantine');
  static final _events = stringMapStoreFactory.store('events');
  static const _key = 'state';
  Future<void> _pending = Future<void>.value();
  Future<void> _eventChain = Future<void>.value();
  Object? _lastEventError;
  StackTrace? _lastEventStack;
  Future<void>? _closing;
  Timer? _snapshotTimer;

  PersistentShopStore._(
    this._database, {
    Database? backupDatabase,
    required super.products,
    required super.sales,
    required super.restocks,
    super.saleReturns,
    super.purchaseOrders,
    super.expenses,
    super.adjustments,
    super.closings,
    super.counts,
    super.deletedProductIds,
  })  : _backupDatabase = backupDatabase,
        super.fromData(migrateStockLedger: true) {
    if (backupDatabase != null) {
      eventSink = _persistEvent;
    }
  }

  // --- Event journal persistence (in the backup database) ---

  Future<void> _enqueueEventOp(Future<void> Function() op) {
    final write = _eventChain.then((_) => op());
    _eventChain = write.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {
        _lastEventError = error;
        _lastEventStack = stack;
      },
    );
    return write;
  }

  void _persistEvent(ShopEvent event, bool pending) {
    final backups = _backupDatabase;
    if (backups == null) return;
    _enqueueEventOp(() => _events.record(event.eventId).put(backups, {
          ...event.toJson(),
          'synced': !pending,
        }));
  }

  @override
  void markEventsSynced(Iterable<String> eventIds) {
    super.markEventsSynced(eventIds);
    final backups = _backupDatabase;
    if (backups == null) return;
    final ids = List.of(eventIds);
    _enqueueEventOp(() async {
      for (final id in ids) {
        final record = _events.record(id);
        final existing = await record.get(backups);
        if (existing != null) {
          await record.put(backups, {...existing, 'synced': true});
        }
      }
    });
  }

  @override
  void restoreSnapshot(ShopSnapshot snapshot) {
    super.restoreSnapshot(snapshot);
    final backups = _backupDatabase;
    if (backups == null) {
      // No journal to fall back on: write the snapshot through now.
      unawaited(_writeSnapshotNow().catchError((Object _) {}));
      return;
    }
    // The journal is cleared by a restore, so the restored snapshot must
    // reach disk immediately after the clear — it cannot wait for the
    // coalesced snapshot timer.
    _enqueueEventOp(() async {
      final records = await _events.find(backups);
      for (final r in records) {
        await _events.record(r.key).delete(backups);
      }
      await _writeSnapshotNow();
    });
  }

  static Future<void> _loadJournalInto(PersistentShopStore store) async {
    final backups = store._backupDatabase;
    if (backups == null) return;
    try {
      await store._eventChain;
      final records = await _events.find(backups);
      final events = <ShopEvent>[];
      final pending = <String>{};
      for (final r in records) {
        try {
          final value = _stringMap(r.value);
          final event = ShopEvent.fromJson(
              value.map((k, v) => MapEntry(k, v as dynamic)));
          events.add(event);
          if (value['synced'] != true) pending.add(event.eventId);
        } catch (_) {
          // Skip unreadable journal rows; snapshot state stays authoritative.
        }
      }
      events.sort((a, b) {
        final byTime = a.createdAt.compareTo(b.createdAt);
        return byTime != 0 ? byTime : a.eventId.compareTo(b.eventId);
      });
      store.loadJournal(events, pending);
    } catch (_) {}
  }

  /// Opens the main database and its companion backup database, recovering
  /// the newest valid backup automatically if the main database cannot be
  /// opened or its state cannot be read/validated.
  static Future<PersistentShopStore> open({
    required String databaseName,
    required ShopSeedSource seedSource,
  }) async {
    Database? backups;
    try {
      backups = await openShopDatabase('$databaseName.backups');
    } catch (_) {
      backups = null;
    }
    Database? main;
    try {
      main = await openShopDatabase(databaseName);
      return await openDatabase(
        main,
        seedSource: seedSource,
        backupDatabase: backups,
      );
    } catch (_) {
      final recovered =
          backups == null ? null : await _newestValidSnapshot(backups);
      if (recovered == null) {
        try {
          await main?.close();
        } catch (_) {}
        try {
          await backups?.close();
        } catch (_) {}
        rethrow;
      }
      try {
        await main?.close();
      } catch (_) {}
      await deleteShopDatabase(databaseName);
      final fresh = await openShopDatabase(databaseName);
      // Seed the fresh database with the recovered snapshot *before*
      // calling openDatabase so the event journal in `backups` is preserved
      // and replayed on top of it (rather than wiped by restoreSnapshot).
      await _records.record(_key).put(fresh, recovered.toJson());
      final store = await openDatabase(
        fresh,
        seedSource: seedSource,
        backupDatabase: backups,
      );
      await store._writeSnapshotNow();
      await store.createLocalBackup(reason: 'recovery');
      return store;
    }
  }

  static Future<PersistentShopStore> openDatabase(
    Database database, {
    ShopSeedSource seedSource = const EmptyShopSeedSource(),
    Database? backupDatabase,
  }) async {
    ShopData? data;
    ShopSnapshot? snapshot;
    Object? loadError;
    try {
      data = await _records.record(_key).get(database);
      if (data != null) {
        snapshot = ShopSnapshot.fromJson(data,
            legacyExpenses:
                data['version'] == 1 ? seedSource.upgradeExpenses() : const []);
      }
    } catch (e) {
      loadError = e;
    }

    if (snapshot != null) {
      final store = PersistentShopStore._(
        database,
        backupDatabase: backupDatabase,
        products: snapshot.products,
        sales: snapshot.sales,
        restocks: snapshot.restocks,
        saleReturns: snapshot.saleReturns,
        purchaseOrders: snapshot.purchaseOrders,
        expenses: snapshot.expenses,
        adjustments: snapshot.adjustments,
        closings: snapshot.closings,
        counts: snapshot.counts,
        deletedProductIds: snapshot.deletedProductIds,
      );
      final rawVersion = data?['version'];
      if (rawVersion is! int || rawVersion < ShopSnapshot.currentVersion) {
        // Never rewrite/migrate the only copy in place. Write the upgraded
        // snapshot immediately so subsequent opens don't repeat this backup.
        await store.createLocalBackup(reason: 'pre-upgrade');
        await store._writeSnapshotNow();
      }
      await _loadJournalInto(store);
      store.replayJournalEvents();
      await store._maybeDailyBackup();
      return store;
    }

    if (data != null) {
      // The live state exists but is unreadable. Recover the newest valid
      // backup and quarantine the damaged record instead of overwriting it.
      final backups = backupDatabase;
      final recovered =
          backups == null ? null : await _newestValidSnapshot(backups);
      if (recovered == null || backups == null) {
        throw FormatException(
            'Local shop data is damaged and no usable backup was found on '
            'this device. Sign in to recover from the cloud backup, or '
            'restore from an exported backup file.');
      }
      await _quarantine
          .record('quarantine-${DateTime.now().toIso8601String()}')
          .put(backups, {
        'recordedAt': DateTime.now().toIso8601String(),
        'error': '$loadError',
        'data': data,
      });
      final store = PersistentShopStore._(
        database,
        backupDatabase: backupDatabase,
        products: recovered.products,
        sales: recovered.sales,
        restocks: recovered.restocks,
        saleReturns: recovered.saleReturns,
        purchaseOrders: recovered.purchaseOrders,
        expenses: recovered.expenses,
        adjustments: recovered.adjustments,
        closings: recovered.closings,
        counts: recovered.counts,
        deletedProductIds: recovered.deletedProductIds,
      );
      await _loadJournalInto(store);
      store.replayJournalEvents();
      await store.flush();
      await store.createLocalBackup(reason: 'recovery');
      return store;
    }

    final seed = seedSource.create();
    final store = PersistentShopStore._(
      database,
      backupDatabase: backupDatabase,
      products: seed.products,
      sales: seed.sales,
      saleReturns: seed.saleReturns,
      restocks: seed.restocks,
      purchaseOrders: seed.purchaseOrders,
      expenses: seed.expenses,
    );
    await store.flush();
    await _loadJournalInto(store);
    store.replayJournalEvents();
    await store._maybeDailyBackup();
    return store;
  }

  ShopData _snapshot() => exportSnapshot().toJson();

  /// Writes a timestamped backup of the current state to the backup
  /// database and prunes older backups beyond the retention policy.
  /// No-op when this store was opened without a backup database.
  Future<void> createLocalBackup({String reason = 'manual'}) async {
    final backups = _backupDatabase;
    if (backups == null) return;
    final now = DateTime.now();
    final key = 'backup-${now.toIso8601String()}-${newUuid().substring(0, 8)}';
    await _backups.record(key).put(backups, {
      'createdAt': now.toIso8601String(),
      'reason': reason,
      // Gzip on a background isolate so creating a backup never
      // blocks the UI (app start, save flows).
      ...(await compressJsonMapAsync(_snapshot())),
    });
    await BackupStatusStore.recordLocalBackup(now);
    await _pruneLocalBackups();
    await _pruneJournal();
  }

  /// Valid on-device backups, newest first.
  Future<List<LocalBackupInfo>> listLocalBackups() async {
    final entries = await _backupEntries();
    final infos = <LocalBackupInfo>[];
    for (final e in entries) {
      try {
        infos.add(LocalBackupInfo(
          key: e.key,
          createdAt: e.createdAt,
          reason: e.reason,
          counts: ShopSnapshot.fromJson(_stringMap(e.data)).recordCounts,
        ));
      } catch (_) {
        // Skip unreadable entries; they stay available for forensics.
      }
    }
    return infos;
  }

  /// Restores the backup stored under [key], first taking a fresh backup
  /// of the current state so the restore itself can be undone.
  Future<void> restoreLocalBackup(String key) async {
    final entries = await _backupEntries();
    final entry = entries.firstWhere((e) => e.key == key);
    final snapshot = ShopSnapshot.fromJson(_stringMap(entry.data));
    await createLocalBackup(reason: 'pre-restore');
    restoreSnapshot(snapshot);
    await flush();
  }

  Future<List<_BackupEntry>> _backupEntries() async {
    final backups = _backupDatabase;
    if (backups == null) return const [];
    final records = await _backups.find(backups);
    final entries = <_BackupEntry>[];
    for (final r in records) {
      final ShopData data;
      try {
        data = _decodeBackupData(r.value);
      } catch (_) {
        continue; // Unreadable copy: skip (kept on disk for forensics).
      }
      final createdAt =
          DateTime.tryParse('${r.value['createdAt'] ?? ''}') ?? DateTime(1970);
      entries.add(_BackupEntry(
        r.key,
        createdAt,
        '${r.value['reason'] ?? 'backup'}',
        data,
      ));
    }
    entries.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return entries;
  }

  /// Backup keys/dates only, without decompressing any payload.
  /// `createdAt` is stored in plaintext next to the compressed
  /// snapshot, and that is all the startup paths (daily-backup
  /// check, pruning) need. Decoding every backup at launch ran
  /// seconds of synchronous gzip/JSON work on the UI isolate and
  /// froze the loading spinner.
  Future<List<BackupPoint>> _backupPoints() async {
    final backups = _backupDatabase;
    if (backups == null) return const [];
    final records = await _backups.find(backups);
    return [
      for (final r in records)
        BackupPoint(
          r.key,
          DateTime.tryParse('${r.value['createdAt'] ?? ''}') ?? DateTime(1970),
        ),
    ];
  }

  Future<void> _pruneLocalBackups() async {
    final backups = _backupDatabase;
    if (backups == null) return;
    try {
      final points = await _backupPoints();
      final keep = selectBackupsToKeep(points, DateTime.now());
      final keepKeys = {for (final k in keep) k.key};
      for (final e in points) {
        if (!keepKeys.contains(e.key)) {
          await _backups.record(e.key).delete(backups);
        }
      }
    } catch (_) {
      // Pruning must never fail the backup that triggered it.
    }
  }

  Future<void> _maybeDailyBackup() async {
    if (_backupDatabase == null) return;
    try {
      // Metadata only: never decompress backups just to check dates.
      final points = await _backupPoints();
      final now = DateTime.now();
      final hasToday = points.any((e) =>
          e.createdAt.year == now.year &&
          e.createdAt.month == now.month &&
          e.createdAt.day == now.day);
      final latest = points.isEmpty
          ? null
          : points.reduce((a, b) => a.createdAt.isAfter(b.createdAt) ? a : b);
      final latestOld = latest == null ||
          now.difference(latest.createdAt) > const Duration(hours: 20);
      if (!hasToday || latestOld) {
        await createLocalBackup(reason: 'daily');
      }
    } catch (_) {}
  }

  /// Decodes a stored backup payload: current format is compressed
  /// (`encoding`/`payload`); records written before compression carried
  /// the raw snapshot under `data` and remain readable.
  static ShopData _decodeBackupData(Map<String, Object?> value) {
    if (value['data'] != null) return _stringMap(value['data']);
    return _stringMap(decompressJsonMap({
      'encoding': value['encoding'],
      'payload': value['payload'],
    }));
  }

  /// Deletes synced journal entries older than 90 days (from memory and
  /// the on-device event database). Pending events are never pruned.
  Future<void> _pruneJournal() async {
    final backups = _backupDatabase;
    if (backups == null) return;
    try {
      final cutoff = DateTime.now().subtract(const Duration(days: 90));
      pruneSyncedJournalBefore(cutoff);
      await _enqueueEventOp(() async {
        final records = await _events.find(backups);
        for (final r in records) {
          final createdAt = DateTime.tryParse('${r.value['createdAt'] ?? ''}');
          if (r.value['synced'] == true &&
              createdAt != null &&
              createdAt.isBefore(cutoff)) {
            await _events.record(r.key).delete(backups);
          }
        }
      });
    } catch (_) {}
  }

  static Future<ShopSnapshot?> _newestValidSnapshot(Database backups) async {
    try {
      final records = await _backups.find(backups);
      final entries = <(DateTime, ShopData)>[];
      for (final r in records) {
        try {
          entries.add((
            DateTime.tryParse('${r.value['createdAt'] ?? ''}') ??
                DateTime(1970),
            _decodeBackupData(r.value),
          ));
        } catch (_) {
          continue;
        }
      }
      entries.sort((a, b) => b.$1.compareTo(a.$1));
      for (final e in entries) {
        try {
          return ShopSnapshot.fromJson(_stringMap(e.$2));
        } catch (_) {
          continue;
        }
      }
    } catch (_) {}
    return null;
  }

  static Map<String, Object?> _stringMap(Object? value) {
    if (value is Map<String, Object?>) return value;
    if (value is Map) {
      return {
        for (final e in value.entries) e.key.toString(): _normalize(e.value),
      };
    }
    return const {};
  }

  static Object? _normalize(Object? value) {
    if (value is Map) return _stringMap(value);
    if (value is List) return [for (final v in value) _normalize(v)];
    return value;
  }

  /// Durability point for mutations. With a journal present, awaiting
  /// this guarantees the mutation's journal event is on disk (enough to
  /// reconstruct state by snapshot+journal replay on open), and the
  /// full-snapshot rewrite is coalesced to at most one per 5 seconds —
  /// rewriting an 8 MB snapshot per sale took ~0.7 s at 3-year scale.
  /// Without a backup database there is no journal, so the snapshot is
  /// written through immediately as before.
  @override
  Future<void> flush() async {
    final backups = _backupDatabase;
    if (backups != null) {
      await _eventChain;
      if (_lastEventError != null) {
        // A prior queued journal write failed (e.g. storage full). Retry
        // persisting pending events and writing the full snapshot so the
        // caller receives a real failure if the disk is still unwritable.
        try {
          await _enqueueEventOp(() async {
            for (final e in pendingEvents()) {
              await _events.record(e.eventId).put(backups, {
                ...e.toJson(),
                'synced': false,
              });
            }
          });
          await _writeSnapshotNow();
          _lastEventError = null;
          _lastEventStack = null;
        } catch (_) {
          if (_lastEventError != null && _lastEventStack != null) {
            Error.throwWithStackTrace(_lastEventError!, _lastEventStack!);
          }
          rethrow;
        }
      }
      _scheduleSnapshotWrite();
      return;
    }
    await _writeSnapshotNow();
  }

  Future<void> _writeSnapshotNow() {
    final snapshot = _snapshot();
    final write = _pending.then((_) async {
      await _records.record(_key).put(_database, snapshot);
    });
    _pending = write.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return write;
  }

  void _scheduleSnapshotWrite() {
    if (_snapshotTimer?.isActive == true) return;
    _snapshotTimer = Timer(const Duration(seconds: 5), () {
      unawaited(_writeSnapshotNow().catchError((Object _) {}));
    });
  }

  @override
  void notifyListeners() {
    unawaited(flush().catchError((Object _) {}));
    super.notifyListeners();
  }

  @override
  void dispose() {
    unawaited(close());
    super.dispose();
  }

  Future<void> close() => _closing ??= () async {
        _snapshotTimer?.cancel();
        _snapshotTimer = null;
        await _writeSnapshotNow();
        await _eventChain;
        await _database.close();
        await _backupDatabase?.close();
      }();
}
