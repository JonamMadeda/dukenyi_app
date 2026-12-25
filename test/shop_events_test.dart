import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:dukenyi/data/shop_snapshot.dart';
import 'package:dukenyi/models/product.dart';
import 'package:dukenyi/models/sale.dart';
import 'package:dukenyi/models/saleitem.dart';
import 'package:dukenyi/models/stock_movement.dart';
import 'package:dukenyi/models/userrole.dart';
import 'package:dukenyi/neon/neon_api.dart';
import 'package:dukenyi/repositories/local_shop_store.dart';
import 'package:dukenyi/repositories/persistent_shop_store.dart';
import 'package:dukenyi/repositories/seed/sample_products.dart';
import 'package:dukenyi/repositories/seed/shop_seed_source.dart';
import 'package:dukenyi/sync/shop_event.dart';
import 'package:dukenyi/sync/shop_sync_service.dart';
import 'package:sembast/sembast_io.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _product = Product(
  id: 'p1',
  name: 'Bread',
  buyingPrice: 40,
  sellingPrice: 60,
  quantity: 10,
  lowStockThreshold: 2,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('mutations emit journal events; remote apply is idempotent', () {
    final deviceA = LocalShopStore.fromData(
      products: [_product],
      sales: const [],
      restocks: const [],
    );
    deviceA.recordSale({'p1': 2}, PaymentMethod.cash, UserRole.attendant);
    deviceA.recordExpense('Transport', 'Delivery', 100, DateTime(2026, 1, 1));
    expect(deviceA.journal.map((e) => e.type),
        [ShopEventType.saleCreated, ShopEventType.expenseCreated]);
    expect(deviceA.pendingEvents().length, 2);

    final deviceB = LocalShopStore.fromData(
      products: [_product],
      sales: const [],
      restocks: const [],
    );
    final saleEvent = deviceA.journal.first;
    deviceB.applyRemoteEvent(saleEvent);
    expect(deviceB.sales.length, 1);
    expect(deviceB.products.single.quantity, 8);
    expect(deviceB.pendingEvents(), isEmpty);

    // Re-applying the same event must not double-sell.
    deviceB.applyRemoteEvent(saleEvent);
    expect(deviceB.sales.length, 1);
    expect(deviceB.products.single.quantity, 8);

    deviceA.voidSale(deviceA.sales.single.id);
    expect(deviceA.journal.last.type, ShopEventType.saleVoided);
    deviceB.applyRemoteEvent(deviceA.journal.last);
    expect(deviceB.sales.single.voided, isTrue);
    expect(deviceB.products.single.quantity, 10);

    deviceA.dispose();
    deviceB.dispose();
  });

  test('sale return events restore only selected stock and apply once', () {
    final source = LocalShopStore.fromData(
      products: [_product],
      sales: const [],
      restocks: const [],
    );
    final target = LocalShopStore.fromData(
      products: [_product],
      sales: const [],
      restocks: const [],
    );
    final sale = source.recordSale(
      {'p1': 2},
      PaymentMethod.cash,
      UserRole.owner,
    );
    final saleEvent = source.journal.last;
    final saleReturn = source.recordSaleReturn(
      sale.id,
      {'p1': 1},
      restockByProduct: {'p1': true},
      reason: 'Damaged',
      refundMethod: PaymentMethod.cash,
      actorRole: UserRole.owner,
    );
    final returnEvent = source.journal.last;

    target.applyRemoteEvent(saleEvent);
    target.applyRemoteEvent(returnEvent);
    target.applyRemoteEvent(returnEvent);
    expect(target.saleReturns.single.id, saleReturn.id);
    expect(target.products.single.quantity, 9);

    source.dispose();
    target.dispose();
  });

  test('remote sale preserves an observable negative stock ledger balance', () {
    final source = LocalShopStore.fromData(
      products: const [],
      sales: const [],
      restocks: const [],
    );
    source.saveProduct(_product);
    final target = LocalShopStore.fromData(
      products: const [],
      sales: const [],
      restocks: const [],
    );
    target.saveProduct(_product);
    target.markEventsSynced(target.pendingEvents().map((e) => e.eventId));
    source.markEventsSynced(source.pendingEvents().map((e) => e.eventId));

    source.recordSale({'p1': 6}, PaymentMethod.cash, UserRole.owner);
    target.recordSale({'p1': 6}, PaymentMethod.cash, UserRole.owner);
    target.applyRemoteEvent(source.journal.last);

    expect(target.products.single.quantity, 0);
    expect(target.stockLedgerBalance('p1'), -2);
    source.dispose();
    target.dispose();
  });

  test('remote count applies its variance without erasing another sale', () {
    final source = LocalShopStore.fromData(
      products: const [],
      sales: const [],
      restocks: const [],
    );
    source.saveProduct(_product);
    source.recordStockCount({'p1': 8}, {'p1': 10});
    final countEvent = source.journal.last;
    final target = LocalShopStore.fromData(
      products: [_product],
      sales: const [],
      restocks: const [],
      adjustments: [
        StockAdjustment(
          id: 'opening',
          productId: 'p1',
          productName: 'Bread',
          delta: 10,
          reason: 'Opening stock',
          date: DateTime(2026, 1, 1),
          isOpeningBalance: true,
        ),
      ],
    );
    target.recordSale({'p1': 3}, PaymentMethod.cash, UserRole.owner);

    target.applyRemoteEvent(countEvent);

    expect(target.products.single.quantity, 5);
    expect(target.stockLedgerBalance('p1'), 5);
    source.dispose();
    target.dispose();
  });

  test('purchase orders sync and receipts increase stock only once', () {
    final source = LocalShopStore.fromData(
      products: [_product],
      sales: const [],
      restocks: const [],
    );
    final target = LocalShopStore.fromData(
      products: [_product],
      sales: const [],
      restocks: const [],
    );

    source.createPurchaseOrder('p1', 'Supplier A', 4, 45);
    final orderEvent = source.journal.last;
    target.applyRemoteEvent(orderEvent);
    expect(target.products.single.quantity, 10);
    expect(target.purchaseOrders.single.outstandingQuantity, 4);

    source.receivePurchaseOrder(orderEvent.entityId, 2, 45);
    final receiptEvent = source.journal.last;
    target.applyRemoteEvent(receiptEvent);
    target.applyRemoteEvent(receiptEvent);

    expect(target.products.single.quantity, 12);
    expect(target.purchaseOrders.single.outstandingQuantity, 2);
    expect(target.restocks.single.purchaseOrderId, orderEvent.entityId);
    source.cancelPurchaseOrder(orderEvent.entityId);
    target.applyRemoteEvent(source.journal.last);
    expect(target.purchaseOrders.single.cancelled, isTrue);
    expect(target.purchaseOrders.single.isOpen, isFalse);
    source.dispose();
    target.dispose();
  });

  test('events for unknown products are deferred, then applied in order', () {
    final source = LocalShopStore.fromData(
      products: const [],
      sales: const [],
      restocks: const [],
    );
    source.saveProduct(_product);
    source.recordSale({'p1': 2}, PaymentMethod.cash, UserRole.owner);
    final events = source.journal.toList(); // product, adjustment, sale
    expect(events.map((e) => e.type), [
      ShopEventType.productUpserted,
      ShopEventType.stockAdjusted,
      ShopEventType.saleCreated,
    ]);

    final target = LocalShopStore.fromData(
      products: const [],
      sales: const [],
      restocks: const [],
    );
    target.applyRemoteEvent(events[2]); // sale arrives first
    expect(target.sales, isEmpty);
    target.applyRemoteEvent(events[0]); // product
    target.applyRemoteEvent(events[1]); // opening stock -> sale retries
    expect(target.sales.length, 1);
    expect(target.products.single.quantity, 8);

    source.dispose();
    target.dispose();
  });

  test('sync service exchanges events without snapshot round-trips', () async {
    SharedPreferences.setMockInitialValues({
      'sync_generation:shop-test': 1,
      'sync_event_generation:shop-test': 1,
      'sync_event_cursor:shop-test': 0,
    });

    final store = LocalShopStore.fromData(
      products: [_product],
      sales: const [],
      restocks: const [],
    );
    store.recordSale({'p1': 2}, PaymentMethod.cash, UserRole.owner);

    final remoteSale = Sale(
      id: 'remote-sale',
      shopId: LocalShopStore.shopId,
      createdAt: DateTime(2026, 1, 1, 8),
      paymentMethod: PaymentMethod.mpesa,
      role: UserRole.attendant,
      items: const [
        SaleItem(
          productId: 'p1',
          productName: 'Bread',
          quantity: 3,
          buyingPriceAtSale: 40,
          sellingPriceAtSale: 60,
        ),
      ],
    );
    final api = _FakeEventsApi(remoteSale);
    final session = NeonSession(
      userId: 'user-1',
      email: 'owner@dukenyi.shop',
      role: UserRole.owner,
      shopId: 'shop-test',
    );
    final service = ShopSyncService(api: api, session: session, store: store);
    addTearDown(() {
      service.dispose();
      store.dispose();
    });

    final status = await service.syncNow();
    expect(status.isSynced, isTrue);
    expect(store.sales.map((s) => s.id).toSet(),
        containsAll(<String>['remote-sale', store.sales.first.id]));
    expect(store.sales.length, 2);
    expect(store.products.single.quantity, 5); // 10 - 2 local - 3 remote
    expect(api.pushedTypes, [ShopEventType.saleCreated]);
    expect(api.snapshotPushes, 0);
    expect(store.pendingEvents(), isEmpty);
  });

  test('stale product edits do not regress newer fields', () {
    final store = LocalShopStore.fromData(
      products: [_product],
      sales: const [],
      restocks: const [],
    );
    ShopEvent edit(String id, String name, int price, DateTime at) => ShopEvent(
          eventId: id,
          type: ShopEventType.productUpserted,
          entityId: 'p1',
          payload:
              productRow(_product.copyWith(name: name, sellingPrice: price)),
          createdAt: at,
        );
    store.applyRemoteEvent(
        edit('e-new', 'New Bread', 70, DateTime(2026, 1, 2, 10)));
    store.applyRemoteEvent(
        edit('e-old', 'Old Bread', 50, DateTime(2026, 1, 1, 10)));
    expect(store.products.single.name, 'New Bread');
    expect(store.products.single.sellingPrice, 70);
    expect(store.products.single.quantity, 10);
    store.dispose();
  });

  test('replay applies journal events missing from the snapshot', () {
    final source = LocalShopStore.fromData(
      products: [_product],
      sales: const [],
      restocks: const [],
    );
    source.recordSale({'p1': 2}, PaymentMethod.cash, UserRole.owner);
    final saleEvent = source.journal.single;

    final target = LocalShopStore.fromData(
      products: [_product],
      sales: const [],
      restocks: const [],
    );
    target.loadJournal([saleEvent], {saleEvent.eventId});
    target.replayJournalEvents();
    expect(target.sales.length, 1);
    expect(target.products.single.quantity, 8);
    // Replaying again must not double-apply.
    target.loadJournal([saleEvent], {saleEvent.eventId});
    target.replayJournalEvents();
    expect(target.products.single.quantity, 8);
    source.dispose();
    target.dispose();
  });

  test('journal prune drops old synced events only', () {
    final store = LocalShopStore.fromData(
      products: [_product],
      sales: const [],
      restocks: const [],
    );
    ShopEvent at(String id, DateTime created) => ShopEvent(
          eventId: id,
          type: ShopEventType.expenseCreated,
          entityId: id,
          payload: const {},
          createdAt: created,
        );
    final oldSynced = at('old-synced', DateTime(2025, 1, 1));
    final oldPending = at('old-pending', DateTime(2025, 1, 1));
    final recentSynced = at('recent-synced', DateTime.now());
    store.loadJournal(
        [oldSynced, oldPending, recentSynced], {oldPending.eventId});
    store.pruneSyncedJournalBefore(
        DateTime.now().subtract(const Duration(days: 90)));
    expect(store.journal.map((e) => e.eventId),
        [oldPending.eventId, recentSynced.eventId]);
    store.dispose();
  });

  test('pruned event gap re-bootstraps from the snapshot', () async {
    SharedPreferences.setMockInitialValues({
      'sync_generation:shop-test': 1,
      'sync_event_generation:shop-test': 1,
      'sync_event_cursor:shop-test': 3,
    });
    final store = LocalShopStore.fromData(
      products: [_product],
      sales: const [],
      restocks: const [],
    );
    store.recordSale({'p1': 2}, PaymentMethod.cash, UserRole.owner);
    final localSaleId = store.sales.single.id;

    final remoteSale = Sale(
      id: 'remote-sale',
      shopId: LocalShopStore.shopId,
      createdAt: DateTime(2026, 1, 1, 8),
      paymentMethod: PaymentMethod.mpesa,
      role: UserRole.attendant,
      items: const [
        SaleItem(
          productId: 'p1',
          productName: 'Bread',
          quantity: 3,
          buyingPriceAtSale: 40,
          sellingPriceAtSale: 60,
        ),
      ],
    );
    final api = _FakeEventsApi(remoteSale, gap: true);
    final service = ShopSyncService(
      api: api,
      session: NeonSession(
        userId: 'user-1',
        email: 'owner@dukenyi.shop',
        role: UserRole.owner,
        shopId: 'shop-test',
      ),
      store: store,
    );
    addTearDown(() {
      service.dispose();
      store.dispose();
    });

    final status = await service.syncNow();
    expect(status.isSynced, isTrue);
    expect(store.sales.map((s) => s.id).toSet(), {localSaleId, 'remote-sale'});
    expect(store.pendingEvents(), isEmpty);
  });

  test('pending journal survives reopening the persistent store', () async {
    SharedPreferences.setMockInitialValues({});
    final directory = await Directory.systemTemp.createTemp('dukenyi_ev_');
    final mainPath = '${directory.path}/shop.db';
    final backupPath = '${directory.path}/shop.db.backups';
    try {
      final store = await PersistentShopStore.openDatabase(
        await databaseFactoryIo.openDatabase(mainPath),
        seedSource: const _TestCatalog(),
        backupDatabase: await databaseFactoryIo.openDatabase(backupPath),
      );
      final product = store.products.first;
      store.recordSale({product.id: 1}, PaymentMethod.cash, UserRole.owner);
      await store.flush();
      await store.close();
      store.dispose();

      final reopened = await PersistentShopStore.openDatabase(
        await databaseFactoryIo.openDatabase(mainPath),
        backupDatabase: await databaseFactoryIo.openDatabase(backupPath),
      );
      final pending = reopened.pendingEvents();
      expect(pending.map((e) => e.type), contains(ShopEventType.saleCreated));
      reopened.markEventsSynced(pending.map((e) => e.eventId));
      expect(reopened.pendingEvents(), isEmpty);
      await reopened.close();
      reopened.dispose();

      final again = await PersistentShopStore.openDatabase(
        await databaseFactoryIo.openDatabase(mainPath),
        backupDatabase: await databaseFactoryIo.openDatabase(backupPath),
      );
      expect(again.pendingEvents(), isEmpty);
      expect(again.sales.length, 1);
      await again.close();
      again.dispose();
    } finally {
      await directory.delete(recursive: true);
    }
  });

  test('sync chunks pending event uploads under server batch limit', () async {
    SharedPreferences.setMockInitialValues({
      'sync_generation:shop-test': 1,
      'sync_event_generation:shop-test': 1,
      'sync_event_cursor:shop-test': 0,
    });
    final store = LocalShopStore.fromData(
      products: [_product.copyWith(quantity: 1000)],
      sales: const [],
      restocks: const [],
    );
    for (var i = 0; i < 600; i++) {
      store.recordSale({'p1': 1}, PaymentMethod.cash, UserRole.owner);
    }
    final api = _ChunkCheckingEventsApi();
    final service = ShopSyncService(
      api: api,
      session: const NeonSession(
        userId: 'user-1',
        email: 'owner@dukenyi.shop',
        role: UserRole.owner,
        shopId: 'shop-test',
      ),
      store: store,
    );
    addTearDown(() {
      service.dispose();
      store.dispose();
    });

    final status = await service.syncNow();
    expect(status.isSynced, isTrue);
    expect(api.batchSizes, [250, 250, 100]);
    expect(store.pendingEvents(), isEmpty);
  });

  test('bootstrap preserves sales recorded while downloading cloud snapshot',
      () async {
    SharedPreferences.setMockInitialValues({});
    final store = LocalShopStore.fromData(
      products: [_product.copyWith(quantity: 10)],
      sales: const [],
      restocks: const [],
    );
    final api = _InFlightSaleApi(onPullSnapshot: () {
      store.recordSale({'p1': 1}, PaymentMethod.cash, UserRole.owner);
    });
    final service = ShopSyncService(
      api: api,
      session: const NeonSession(
        userId: 'user-1',
        email: 'owner@dukenyi.shop',
        role: UserRole.owner,
        shopId: 'shop-test',
      ),
      store: store,
    );
    addTearDown(() {
      service.dispose();
      store.dispose();
    });

    final status = await service.syncNow();
    expect(status.isSynced, isTrue);
    expect(store.sales.length, 1);
    expect(store.products.single.quantity, 9);
    expect(api.lastPushedSalesCount, 1);
  });
}

class _TestCatalog extends ShopSeedSource {
  const _TestCatalog();
  @override
  ShopSeedData create() => ShopSeedData(products: sampleProducts());
}

class _FakeEventsApi extends NeonApi {
  _FakeEventsApi(this._remoteSale, {this.gap = false});

  final Sale _remoteSale;
  final bool gap;
  final List<ShopEventType> pushedTypes = [];
  int snapshotPushes = 0;

  @override
  Future<String> fetchToken() async => 'token';

  @override
  Future<NeonSnapshotPull?> pullSnapshotMeta(
          String token, String shopId) async =>
      const NeonSnapshotPull(
        data: {},
        versionId: 'v1',
        hash: 'stale-hash',
        generation: 1,
        eventSeq: 0,
      );

  @override
  Future<NeonSnapshotPull?> pullSnapshotRecord(String token, String shopId,
      {String? versionId}) async {
    if (!gap) {
      throw StateError('snapshot download must not happen in event sync');
    }
    final cloud = ShopSnapshot(
      products: [_product.copyWith(quantity: 7)],
      sales: [_remoteSale],
      restocks: const [],
    );
    return NeonSnapshotPull(
      data: Map<String, dynamic>.from(
          jsonDecode(jsonEncode(cloud.toJson())) as Map),
      hash: 'cloud-hash',
      generation: 1,
      eventSeq: 0,
    );
  }

  @override
  Future<Map<String, dynamic>> pushSnapshot(
      String token, String shopId, Map<String, dynamic> data,
      {String? versionId,
      String? dataHash,
      String? deviceId,
      int? generation,
      bool replace = false}) async {
    snapshotPushes++;
    return {'ok': true, 'generation': generation ?? 1};
  }

  @override
  Future<NeonEventPage> pullEvents(String token, String shopId,
      {required int afterSeq, int limit = 200}) async {
    if (gap && afterSeq == 3) {
      // Events 4..49 were pruned while this device was offline.
      return const NeonEventPage(
          events: [], latestSeq: 99, oldestSeq: 50, generation: 1);
    }
    if (afterSeq > 0) {
      return const NeonEventPage(events: [], latestSeq: 7, generation: 1);
    }
    return NeonEventPage(
      events: [
        NeonEventRecord(
          seq: 7,
          data: {
            'eventId': 'evt-remote',
            'type': ShopEventType.saleCreated.name,
            'entityId': _remoteSale.id,
            'payload': saleRow(_remoteSale),
            'createdAt': _remoteSale.createdAt.toIso8601String(),
            'deviceId': 'attendant-device',
          },
        ),
      ],
      latestSeq: 7,
      generation: 1,
    );
  }

  @override
  Future<NeonEventPushResult> pushEvents(
      String token, String shopId, List<Map<String, dynamic>> events) async {
    pushedTypes.addAll([
      for (final e in events) ShopEventType.values.byName(e['type'] as String),
    ]);
    return NeonEventPushResult(
      accepted: events.length,
      duplicates: 0,
      latestSeq: 7,
      generation: 1,
    );
  }
}

class _ChunkCheckingEventsApi extends NeonApi {
  final List<int> batchSizes = [];

  @override
  Future<String> fetchToken() async => 'token';

  @override
  Future<NeonSnapshotPull?> pullSnapshotMeta(
          String token, String shopId) async =>
      const NeonSnapshotPull(
        data: {},
        versionId: 'v1',
        hash: 'h1',
        generation: 1,
        eventSeq: 0,
      );

  @override
  Future<NeonEventPage> pullEvents(String token, String shopId,
          {required int afterSeq, int limit = 200}) async =>
      const NeonEventPage(events: [], latestSeq: 0, generation: 1);

  @override
  Future<NeonEventPushResult> pushEvents(
      String token, String shopId, List<Map<String, dynamic>> events) async {
    batchSizes.add(events.length);
    return NeonEventPushResult(
      accepted: events.length,
      duplicates: 0,
      latestSeq: 0,
      generation: 1,
    );
  }
}

class _InFlightSaleApi extends NeonApi {
  _InFlightSaleApi({required this.onPullSnapshot});

  final void Function() onPullSnapshot;
  int lastPushedSalesCount = 0;

  @override
  Future<String> fetchToken() async => 'token';

  @override
  Future<NeonSnapshotPull?> pullSnapshotMeta(
          String token, String shopId) async =>
      const NeonSnapshotPull(
        data: {},
        versionId: 'v1',
        hash: 'different-cloud-hash',
        generation: 1,
        eventSeq: 0,
      );

  @override
  Future<NeonSnapshotPull?> pullSnapshotRecord(String token, String shopId,
      {String? versionId}) async {
    onPullSnapshot();
    final cloud = ShopSnapshot(
      products: [_product.copyWith(quantity: 10)],
      sales: const [],
      restocks: const [],
    );
    return NeonSnapshotPull(
      data: Map<String, dynamic>.from(
          jsonDecode(jsonEncode(cloud.toJson())) as Map),
      hash: 'different-cloud-hash',
      generation: 1,
      eventSeq: 0,
    );
  }

  @override
  Future<Map<String, dynamic>> pushSnapshot(
      String token, String shopId, Map<String, dynamic> data,
      {String? versionId,
      String? dataHash,
      String? deviceId,
      int? generation,
      bool replace = false}) async {
    lastPushedSalesCount = (data['sales'] as List).length;
    return {'ok': true, 'generation': 1};
  }

  @override
  Future<NeonEventPage> pullEvents(String token, String shopId,
          {required int afterSeq, int limit = 200}) async =>
      const NeonEventPage(events: [], latestSeq: 0, generation: 1);

  @override
  Future<NeonEventPushResult> pushEvents(
      String token, String shopId, List<Map<String, dynamic>> events) async =>
      NeonEventPushResult(
        accepted: events.length,
        duplicates: 0,
        latestSeq: 0,
        generation: 1,
      );
}
