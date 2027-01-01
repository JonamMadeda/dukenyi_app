import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../background/background_service.dart';
import '../data/backup_status_store.dart';
import '../data/canonical_json.dart';
import '../data/ids.dart';
import '../data/shop_snapshot.dart';
import '../neon/neon_api.dart';
import '../repositories/shop_store.dart';
import 'shop_event.dart';
import 'snapshot_merge.dart';

enum ShopSyncState { idle, syncing, synced, error }

class ShopSyncStatus {
  final ShopSyncState state;
  final String? message;
  final DateTime? lastPushAt;
  final int? generation;
  const ShopSyncStatus({
    this.state = ShopSyncState.idle,
    this.message,
    this.lastPushAt,
    this.generation,
  });
  bool get isSynced => state == ShopSyncState.synced;
}

/// Offline-first cloud sync for one signed-in shop.
///
/// The local store is always the working copy (sales never wait for the
/// network). Two replication mechanisms share the work:
///
/// - **Events (everyday):** pending journal events are pushed in batches
///   and new events pulled by sequence cursor, applied idempotently.
///   This is how owner and attendant phones converge record-by-record
///   without either overwriting the other's sales.
/// - **Snapshots (baseline):** immutable versioned snapshots in Neon
///   bootstrap fresh/legacy devices (union-merged once, with the event
///   cursor baselined at the snapshot's event sequence), carry whole-shop
///   replacement generations after an owner restore, and are pushed on
///   app pause / manual cloud backup so a new device can start from a
///   snapshot instead of replaying history.
///
/// Pushes are debounced after local changes and run on pause/resume.
/// Failures never touch local data; the next change/resume retries.
class ShopSyncService extends ChangeNotifier {
  final NeonApi _api;
  final NeonSession _session;
  final ShopStore _store;
  final Future<void> Function(String reason)? _onBeforeReplace;

  ShopSyncStatus _status = const ShopSyncStatus();
  Timer? _debounce;
  Timer? _pollTimer;
  Timer? _retryTimer;
  bool _foregroundPolling = false;
  int _retryAttempt = 0;
  bool _nextForceSnapshot = false;
  Future<ShopSyncStatus>? _running;
  bool _disposed = false;

  ShopSyncService({
    required NeonApi api,
    required NeonSession session,
    required ShopStore store,
    Future<void> Function(String reason)? onBeforeReplace,
  })  : _api = api,
        _session = session,
        _store = store,
        _onBeforeReplace = onBeforeReplace {
    _store.addListener(_onStoreChanged);
  }

  ShopSyncStatus get status => _status;
  String get shopId => _session.shopId;

  void _onStoreChanged() => schedulePush();

  /// Enables or pauses periodic foreground polling (every 45 s) so an open
  /// dashboard/POS screen automatically pulls changes made by other devices.
  void setForegroundPolling(bool active) {
    if (_disposed) return;
    _foregroundPolling = active;
    if (active) {
      _pollTimer ??= Timer.periodic(const Duration(seconds: 45), (_) {
        if (!_disposed && _foregroundPolling && _running == null) {
          unawaited(syncNow());
        }
      });
    } else {
      _pollTimer?.cancel();
      _pollTimer = null;
      _retryTimer?.cancel();
      _retryTimer = null;
    }
  }

  void _scheduleRetry() {
    if (_disposed || !_foregroundPolling) return;
    if (_retryTimer?.isActive == true) return;
    const delays = [15, 30, 60, 120];
    final seconds = delays[_retryAttempt.clamp(0, delays.length - 1)];
    if (_retryAttempt < delays.length - 1) _retryAttempt++;
    _retryTimer = Timer(Duration(seconds: seconds), () {
      if (!_disposed && _foregroundPolling && _running == null) {
        unawaited(syncNow());
      }
    });
  }

  /// Debounced sync: waits briefly after local changes so a rapid multi-item
  /// checkout pushes cleanly without hammering the API.
  void schedulePush({
    Duration delay = const Duration(seconds: 4),
    bool forceSnapshot = false,
  }) {
    if (_disposed) return;
    _nextForceSnapshot = _nextForceSnapshot || forceSnapshot;
    _debounce?.cancel();
    _debounce = Timer(delay, () {
      final force = _nextForceSnapshot;
      _nextForceSnapshot = false;
      unawaited(syncNow(forceSnapshot: force));
    });
  }

  /// [manualSnapshot] bypasses the snapshot-push throttle (used by the
  /// explicit “Back up to cloud now” action; app-pause pushes are
  /// throttled to protect the free-tier transfer quota).
  Future<ShopSyncStatus> syncNow({
    bool forceSnapshot = false,
    bool manualSnapshot = false,
  }) =>
      _running ??= _runInBackground(forceSnapshot, manualSnapshot)
          .whenComplete(() => _running = null);

  /// Runs [syncNow]'s work under a foreground service when it takes more
  /// than a few seconds, so a long sync (e.g. a multi-megabyte snapshot
  /// download) is not frozen when the screen turns off. Short syncs
  /// finish before the delay and never show a notification.
  Future<ShopSyncStatus> _runInBackground(
      bool forceSnapshot, bool manualSnapshot) async {
    var foregroundStarted = false;
    final starter = Timer(const Duration(milliseconds: 500), () {
      foregroundStarted = true;
      unawaited(BackgroundService.start('Syncing shop data…'));
    });
    try {
      return await _run(forceSnapshot, manualSnapshot);
    } finally {
      starter.cancel();
      // BackgroundService is reference-counted (an update download may
      // hold it too): only release a hold this sync actually took.
      if (foregroundStarted) await BackgroundService.stop();
    }
  }

  Future<ShopSyncStatus> _run(bool forceSnapshot, bool manualSnapshot) async {
    _set(ShopSyncStatus(
      state: ShopSyncState.syncing,
      lastPushAt: _status.lastPushAt,
      generation: _status.generation,
    ));
    try {
      final prefs = await BackupStatusStore.get(shopId: shopId);
      final token = await _api.fetchToken();
      final deviceId = await BackupStatusStore.deviceId();
      final meta = await _api.pullSnapshotMeta(token, shopId);

      // Never merge this shop into a phone whose local records belong to
      // a different shop (e.g. after switching accounts on one device).
      final local = _store.exportSnapshot();
      final localIsEmpty = local.products.isEmpty &&
          local.sales.isEmpty &&
          local.restocks.isEmpty &&
          local.expenses.isEmpty;
      if (prefs.activeShopId != null && prefs.activeShopId != shopId) {
        if (!localIsEmpty) {
          _setError('This phone last synced a different shop, so sync is '
              'paused. Export a backup of the other shop first, or sign '
              'in to this shop on a phone with no other shop data.');
          return _status;
        }
      }
      if (prefs.activeShopId != shopId && localIsEmpty) {
        await BackupStatusStore.recordActiveShop(shopId);
      }

      if (meta == null) {
        // No cloud baseline yet: publish one, then sync events.
        final localSnapshot = _store.exportSnapshot();
        final isEmpty = localSnapshot.products.isEmpty &&
            localSnapshot.sales.isEmpty &&
            localSnapshot.restocks.isEmpty &&
            localSnapshot.expenses.isEmpty;
        if (isEmpty) {
          _set(const ShopSyncStatus(state: ShopSyncState.idle));
          return _status;
        }
        final generation = prefs.generation ?? 1;
        await _push(token, localSnapshot, deviceId, generation: generation);
        await _syncEvents(
          token,
          deviceId,
          generation: generation,
          cursor: prefs.eventCursor ?? 0,
          eventGeneration: prefs.eventGeneration,
        );
        _finishSynced(generation, prefs);
        return _status;
      }

      final serverGeneration = meta.generation ?? 1;

      // Whole-shop replacement (owner restored/published on another
      // device): adopt the snapshot after a safety backup, reset the
      // event cursor to the snapshot baseline, then catch up on events.
      if (prefs.generation != null && serverGeneration > prefs.generation!) {
        final cloud = await _api.pullSnapshotRecord(token, shopId);
        if (cloud == null) {
          _setError('Cloud backup could not be read. Your phone data is safe.');
          return _status;
        }
        final ShopSnapshot cloudSnapshot;
        try {
          cloudSnapshot =
              ShopSnapshot.fromJson(Map<String, Object?>.from(cloud.data));
        } catch (_) {
          _setError('The cloud backup is damaged, so it was not applied. '
              'Your phone data is unchanged; back up again from Shop tools.');
          return _status;
        }
        await _onBeforeReplace?.call('cloud-replace');
        _store.restoreSnapshot(cloudSnapshot);
        await _store.flush();
        final adoptedHash = _hashOf(_store.exportSnapshot());
        await BackupStatusStore.recordCloudPush(
            cloud.updatedAt ?? DateTime.now(), adoptedHash, serverGeneration,
            shopId: shopId);
        final baseline = meta.eventSeq ?? cloud.eventSeq ?? 0;
        await BackupStatusStore.recordEventCursor(baseline, serverGeneration,
            shopId: shopId);
        await _syncEvents(
          token,
          deviceId,
          generation: serverGeneration,
          cursor: baseline,
          eventGeneration: serverGeneration,
        );
        _finishSynced(serverGeneration, prefs, metaUpdatedAt: cloud.updatedAt);
        return _status;
      }

      // Bootstrap (fresh device, legacy device syncing events for the
      // first time, or a device whose event history was pruned server-side
      // while it was offline): union-merge the snapshot once, then
      // baseline the event cursor at the snapshot's event sequence.
      if (prefs.eventGeneration == null) {
        final bootstrapped = await _bootstrapFromSnapshot(
            token, meta, serverGeneration, deviceId);
        if (bootstrapped == null) return _status;
        await _syncEvents(
          token,
          deviceId,
          generation: serverGeneration,
          cursor: bootstrapped.baseline,
          eventGeneration: serverGeneration,
        );
        _finishSynced(serverGeneration, prefs, metaUpdatedAt: meta.updatedAt);
        return _status;
      }

      // Everyday path: events both ways.
      final cursor = prefs.eventGeneration == serverGeneration
          ? (prefs.eventCursor ?? 0)
          : 0;
      var effectiveMetaHash = meta.hash;
      final gap = await _syncEvents(
        token,
        deviceId,
        generation: serverGeneration,
        cursor: cursor,
        eventGeneration: prefs.eventGeneration,
      );
      if (gap) {
        // Events this device missed were pruned server-side (it was
        // offline a long time): re-baseline from the snapshot, whose
        // union-merge cannot lose local records.
        final bootstrapped = await _bootstrapFromSnapshot(
            token, meta, serverGeneration, deviceId);
        if (bootstrapped == null) return _status;
        effectiveMetaHash = bootstrapped.hash;
        await _syncEvents(
          token,
          deviceId,
          generation: serverGeneration,
          cursor: bootstrapped.baseline,
          eventGeneration: serverGeneration,
        );
      }

      if (forceSnapshot) {
        // Throttle automatic snapshot pushes (app pause) to at most one
        // per 6 hours: events already replicate every change, snapshots
        // are only a bootstrap aid, and full-snapshot uploads are the
        // main bandwidth cost on the free tier. Manual pushes bypass.
        final lastPush = prefs.lastCloudPushAt;
        final throttled = !manualSnapshot &&
            lastPush != null &&
            prefs.lastPushedHash != null &&
            DateTime.now().difference(lastPush) < const Duration(hours: 6);
        if (!throttled) {
          final afterEvents = _store.exportSnapshot();
          final hash = _hashOf(afterEvents);
          if (hash != effectiveMetaHash) {
            await _push(token, afterEvents, deviceId,
                generation: serverGeneration);
          }
        }
      }
      _finishSynced(serverGeneration, prefs, metaUpdatedAt: meta.updatedAt);
      return _status;
    } on NeonApiException catch (e) {
      final retryable = e.statusCode != 401 && e.statusCode != 403;
      if (retryable) _scheduleRetry();
      _setError(switch (e.statusCode) {
        409 => 'The cloud copy changed on another device. It will merge on '
            'the next sync — keep this phone open if you can.',
        401 || 403 => 'Your sign-in has expired, so cloud backup paused. '
            'Sign out and sign in again, then tap Sync now. '
            'Sales stay saved on this phone.',
        _ => 'Cloud backup was rejected by the server '
            '(HTTP ${e.statusCode}: ${e.message}). Sales stay saved on '
            'this phone; tap Sync now again, and quote that message to '
            'support if it keeps happening.',
      });
      return _status;
    } catch (_) {
      // Timeouts and socket failures land here.
      _scheduleRetry();
      _setError('Cloud backup is waiting for a connection. '
          'Sales stay saved on this phone.');
      return _status;
    }
  }

  /// Union-merges the latest cloud snapshot into the local store (once),
  /// publishes the merge if it differs, and baselines the event cursor.
  /// Returns the baseline cursor and resulting snapshot hash, or null
  /// after setting an error status.
  Future<({int baseline, String hash})?> _bootstrapFromSnapshot(
    String token,
    NeonSnapshotPull meta,
    int serverGeneration,
    String deviceId,
  ) async {
    final initialHash = _hashOf(_store.exportSnapshot());
    final String resultHash;
    if (meta.hash == initialHash) {
      await BackupStatusStore.recordCloudPush(
          meta.updatedAt ?? DateTime.now(), initialHash, serverGeneration,
          shopId: shopId);
      resultHash = initialHash;
    } else {
      final cloud = await _api.pullSnapshotRecord(token, shopId);
      if (cloud == null) {
        _setError('Cloud backup could not be read. Your phone data is safe.');
        return null;
      }
      final ShopSnapshot cloudSnapshot;
      try {
        cloudSnapshot =
            ShopSnapshot.fromJson(Map<String, Object?>.from(cloud.data));
      } catch (_) {
        _setError('The cloud backup is damaged, so it was not applied. '
            'Your phone data is unchanged; back up again from Shop tools.');
        return null;
      }
      // Re-read the local store after the network pull so any sales
      // recorded while downloading are preserved in the merge.
      final latestLocal = _store.exportSnapshot();
      final latestLocalHash = _hashOf(latestLocal);
      var merged = mergeShopSnapshots(latestLocal, cloudSnapshot);
      var mergedHash = _hashOf(merged);
      final cloudHash = cloud.hash ?? _hashOf(cloudSnapshot);
      if (mergedHash != latestLocalHash) {
        await _onBeforeReplace?.call('pre-bootstrap-merge');
        // Re-merge synchronously after the backup await so no sale
        // recorded during the backup write can be dropped.
        final afterBackupLocal = _store.exportSnapshot();
        if (_hashOf(afterBackupLocal) != latestLocalHash) {
          merged = mergeShopSnapshots(afterBackupLocal, cloudSnapshot);
          mergedHash = _hashOf(merged);
        }
        _store.restoreSnapshot(merged);
        await _store.flush();
      }
      if (mergedHash != cloudHash) {
        await _push(token, merged, deviceId, generation: serverGeneration);
      } else {
        await BackupStatusStore.recordCloudPush(
            cloud.updatedAt ?? DateTime.now(), mergedHash, serverGeneration,
            shopId: shopId);
      }
      resultHash = mergedHash;
    }
    final baseline = meta.eventSeq ?? 0;
    await BackupStatusStore.recordEventCursor(baseline, serverGeneration,
        shopId: shopId);
    return (baseline: baseline, hash: resultHash);
  }

  /// Pulls new events (applying them in sequence order), then pushes the
  /// local pending journal. Advances and stores the event cursor.
  /// Returns true when the server no longer holds events this device
  /// missed (pruned while offline) and a snapshot re-bootstrap is needed.
  Future<bool> _syncEvents(
    String token,
    String deviceId, {
    required int generation,
    required int cursor,
    int? eventGeneration,
  }) async {
    var currentCursor = cursor;
    var currentGeneration = eventGeneration ?? generation;

    for (var batch = 0; batch < 200; batch++) {
      final page = await _api.pullEvents(
        token,
        shopId,
        afterSeq: currentCursor,
        limit: 200,
      );
      if (page.generation > currentGeneration) {
        // Server generation moved on: restart the pull in the new one.
        currentGeneration = page.generation;
        currentCursor = 0;
        await BackupStatusStore.recordEventCursor(0, currentGeneration,
            shopId: shopId);
        continue;
      }
      if (currentCursor > 0 && page.oldestSeq > currentCursor + 1) {
        return true; // Missed events were pruned: caller re-bootstraps.
      }
      for (final record in page.events) {
        if (record.seq > currentCursor) currentCursor = record.seq;
        final event = _toShopEvent(record.data);
        if (event != null) _store.applyRemoteEvent(event);
      }
      if (page.events.isEmpty) {
        currentCursor = page.latestSeq;
        break;
      }
      if (page.events.length < 200) {
        currentCursor = page.latestSeq;
        break;
      }
    }
    // Persist applied remote events before advancing the cursor, so a
    // crash cannot leave the cursor ahead of the on-disk state.
    await _store.flush();
    await BackupStatusStore.recordEventCursor(currentCursor, currentGeneration,
        shopId: shopId);

    final pending = _store.pendingEvents();
    if (pending.isNotEmpty) {
      // Server caps POST /events at 500 events per request; chunk uploads
      // so long offline periods never wedge event sync.
      const chunkSize = 250;
      var latestGeneration = currentGeneration;
      for (var i = 0; i < pending.length; i += chunkSize) {
        final end =
            i + chunkSize > pending.length ? pending.length : i + chunkSize;
        final batch = pending.sublist(i, end);
        final stamped = [for (final e in batch) e.stamped(deviceId)];
        final result = await _api.pushEvents(
          token,
          shopId,
          [for (final e in stamped) _dynamicMap(e.toJson())],
        );
        _store.markEventsSynced(batch.map((e) => e.eventId));
        latestGeneration = result.generation;
      }
      // Cursor stays where the pull left it (our just-pushed events will
      // be pulled back and deduped next sync); only the generation may
      // have rolled forward server-side, and sequence order is global.
      await BackupStatusStore.recordEventCursor(currentCursor, latestGeneration,
          shopId: shopId);
    }
    return false;
  }

  ShopEvent? _toShopEvent(Map<String, dynamic> data) {
    try {
      return ShopEvent.fromJson(data);
    } catch (_) {
      return null; // Unknown/malformed future event: cursor still advances.
    }
  }

  Future<void> _push(
    String token,
    ShopSnapshot snapshot,
    String deviceId, {
    required int generation,
    bool replace = false,
  }) async {
    final data = _dynamicMap(snapshot.toJson());
    final hash = canonicalJsonHash(data);
    final response = await _api.pushSnapshot(
      token,
      shopId,
      data,
      versionId: newUuid(),
      dataHash: hash,
      deviceId: deviceId,
      generation: replace ? null : generation,
      replace: replace,
    );
    final newGeneration = (response['generation'] as num?)?.toInt() ??
        (replace ? generation + 1 : generation);
    await BackupStatusStore.recordCloudPush(DateTime.now(), hash, newGeneration,
        shopId: shopId);
    _set(ShopSyncStatus(
      state: ShopSyncState.synced,
      lastPushAt: DateTime.now(),
      generation: newGeneration,
    ));
  }

  /// Publishes the current local snapshot as a replacement generation.
  /// Other devices adopt it wholesale at their next sync (after taking
  /// their own safety backup) instead of union-merging across it.
  /// Owner-only, enforced server-side.
  Future<void> publishReplacement() async {
    final token = await _api.fetchToken();
    final deviceId = await BackupStatusStore.deviceId();
    final prefs = await BackupStatusStore.get(shopId: shopId);
    await _push(token, _store.exportSnapshot(), deviceId,
        generation: prefs.generation ?? 1, replace: true);
    final after = await BackupStatusStore.get(shopId: shopId);
    final newGeneration = after.generation ?? (prefs.generation ?? 1) + 1;
    await BackupStatusStore.recordEventCursor(0, newGeneration, shopId: shopId);
    await _syncEvents(
      token,
      deviceId,
      generation: newGeneration,
      cursor: 0,
      eventGeneration: newGeneration,
    );
    _finishSynced(newGeneration, after);
  }

  /// Lists cloud versions (metadata) for the restore picker.
  Future<List<NeonSnapshotVersion>> listCloudVersions({int limit = 200}) async {
    final token = await _api.fetchToken();
    return _api.listSnapshotVersions(token, shopId, limit: limit);
  }

  /// Restores an older cloud version on this device and publishes it as a
  /// new replacement generation, so other devices adopt it instead of
  /// resurrecting newer records through union-merge. A local backup of
  /// the current state is taken first.
  Future<void> restoreCloudVersion(String versionId) async {
    final token = await _api.fetchToken();
    final cloud =
        await _api.pullSnapshotRecord(token, shopId, versionId: versionId);
    if (cloud == null) {
      throw const FormatException('That cloud version no longer exists.');
    }
    final snapshot =
        ShopSnapshot.fromJson(Map<String, Object?>.from(cloud.data));
    await _onBeforeReplace?.call('pre-cloud-restore');
    _store.restoreSnapshot(snapshot);
    await _store.flush();
    await publishReplacement();
  }

  void _finishSynced(int generation, BackupStatus prefs,
      {DateTime? metaUpdatedAt}) {
    _retryAttempt = 0;
    _retryTimer?.cancel();
    _retryTimer = null;
    _set(ShopSyncStatus(
      state: ShopSyncState.synced,
      lastPushAt: _status.lastPushAt ?? prefs.lastCloudPushAt ?? metaUpdatedAt,
      generation: generation,
    ));
  }

  String _hashOf(ShopSnapshot snapshot) =>
      canonicalJsonHash(_dynamicMap(snapshot.toJson()));

  static Map<String, dynamic> _dynamicMap(Map<String, Object?> map) =>
      Map<String, dynamic>.from(jsonDecode(jsonEncode(map)) as Map);

  void _setError(String message) {
    _set(ShopSyncStatus(
      state: ShopSyncState.error,
      message: message,
      lastPushAt: _status.lastPushAt,
      generation: _status.generation,
    ));
  }

  void _set(ShopSyncStatus status) {
    if (_disposed) return;
    _status = status;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _foregroundPolling = false;
    _debounce?.cancel();
    _pollTimer?.cancel();
    _retryTimer?.cancel();
    _store.removeListener(_onStoreChanged);
    super.dispose();
  }
}
