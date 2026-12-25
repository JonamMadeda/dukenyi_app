import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dukenyi/data/backup_retention.dart';
import 'package:dukenyi/data/canonical_json.dart';
import 'package:dukenyi/data/shop_backup.dart';
import 'package:dukenyi/data/shop_csv.dart';
import 'package:dukenyi/data/shop_export_archive.dart';
import 'package:dukenyi/data/shop_snapshot.dart';
import 'package:dukenyi/models/product.dart';
import 'package:dukenyi/models/purchase_order.dart';
import 'package:dukenyi/models/restock.dart';
import 'package:dukenyi/models/sale.dart';
import 'package:dukenyi/models/saleitem.dart';
import 'package:dukenyi/models/sale_return.dart';
import 'package:dukenyi/models/stock_movement.dart';
import 'package:dukenyi/models/userrole.dart';
import 'package:dukenyi/neon/neon_api.dart';
import 'package:dukenyi/repositories/local_shop_store.dart';
import 'package:dukenyi/repositories/persistent_shop_store.dart';
import 'package:dukenyi/repositories/seed/sample_products.dart';
import 'package:dukenyi/repositories/seed/shop_seed_source.dart';
import 'package:dukenyi/sync/shop_sync_service.dart';
import 'package:dukenyi/sync/snapshot_merge.dart';
import 'package:sembast/sembast_io.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _product = Product(
  id: 'p1',
  name: 'Bread, Large',
  buyingPrice: 40,
  sellingPrice: 60,
  quantity: 10,
  lowStockThreshold: 2,
);

Sale _sale(String id, int qty,
        {bool voided = false, DateTime? at, String pid = 'p1'}) =>
    Sale(
      id: id,
      shopId: 'shop-test',
      createdAt: at ?? DateTime(2026, 1, 1, 9),
      paymentMethod: PaymentMethod.cash,
      role: UserRole.owner,
      voided: voided,
      voidedAt: voided ? (at ?? DateTime(2026, 1, 1, 9)) : null,
      items: [
        SaleItem(
          productId: pid,
          productName: 'Bread, Large',
          quantity: qty,
          buyingPriceAtSale: 40,
          sellingPriceAtSale: 60,
        ),
      ],
    );

Map<String, dynamic> _dynamic(Map<String, Object?> map) =>
    Map<String, dynamic>.from(jsonDecode(jsonEncode(map)) as Map);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('canonical JSON sorts keys recursively', () {
    expect(
        canonicalJsonEncode({
          'b': 1,
          'a': {'d': 4, 'c': 3}
        }),
        '{"a":{"c":3,"d":4},"b":1}');
    expect(canonicalJsonHash({'b': 1, 'a': 2}),
        canonicalJsonHash({'a': 2, 'b': 1}));
  });

  test('backup v2 round-trips and detects tampering', () {
    final snapshot = ShopSnapshot(
      products: [_product],
      sales: [_sale('s1', 2)],
      restocks: const [],
    );
    final bytes = ShopBackup.encode(snapshot,
        shopId: 'shop-test', sourceDatabase: 'live');
    final decoded = ShopBackup.decodeWithInfo(bytes);
    expect(decoded.snapshot.sales.single.id, 's1');
    expect(decoded.info.shopId, 'shop-test');
    expect(decoded.info.sourceDatabase, 'live');
    expect(decoded.info.counts['sales'], 1);

    final tampered = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    (tampered['data'] as Map)['products'][0]['name'] = 'Altered';
    expect(
      () => ShopBackup.decode(utf8.encode(jsonEncode(tampered))),
      throwsA(isA<FormatException>()),
    );
  });

  test('backup v1 files still decode', () {
    final snapshot = ShopSnapshot(
      products: [_product],
      sales: const [],
      restocks: const [],
    );
    final bytes = utf8.encode(jsonEncode({
      'format': 'dukenyi-backup',
      'version': 1,
      'createdAt': DateTime.now().toIso8601String(),
      'data': snapshot.toJson(),
    }));
    expect(ShopBackup.decode(bytes).products.single.id, 'p1');
  });

  test('snapshot v3 remains compatible without sale returns', () {
    final snapshot = ShopSnapshot(
      products: [_product],
      sales: [_sale('s1', 2)],
      restocks: const [],
    );
    final legacy = snapshot.toJson()
      ..['version'] = 3
      ..remove('saleReturns');
    expect(ShopSnapshot.fromJson(legacy).saleReturns, isEmpty);
  });

  test('snapshot validation prevents returns exceeding sold quantities', () {
    final snapshot = ShopSnapshot(
      products: [_product],
      sales: [_sale('s1', 2)],
      restocks: const [],
      saleReturns: [
        SaleReturn(
          id: 'r1',
          saleId: 's1',
          createdAt: DateTime(2026, 1, 2),
          refundMethod: PaymentMethod.cash,
          reason: 'Damaged',
          actorRole: UserRole.owner,
          items: const [
            SaleReturnItem(
              productId: 'p1',
              productName: 'Bread, Large',
              quantity: 3,
              refundAmount: 180,
              costAmount: 120,
              restocked: true,
            ),
          ],
        ),
      ],
    );
    expect(snapshot.validate, throwsFormatException);
  });

  test('sales CSV escapes product names with commas', () {
    final snapshot = ShopSnapshot(
      products: [_product],
      sales: [_sale('s1', 2)],
      restocks: const [],
    );
    final csv = salesLedgerCsv(snapshot);
    expect(csv, contains('"Bread, Large"'));
    expect(csv, contains('s1,,,cash,,owner,sold,,,,p1'));
  });

  test('complete export archive contains backup and CSVs for every record type',
      () {
    final saleReturn = SaleReturn(
      id: 'r1',
      saleId: 's1',
      createdAt: DateTime(2026, 1, 2),
      refundMethod: PaymentMethod.cash,
      reason: 'Damaged',
      actorRole: UserRole.owner,
      items: const [
        SaleReturnItem(
          productId: 'p1',
          productName: 'Bread, Large',
          quantity: 1,
          refundAmount: 60,
          costAmount: 40,
          restocked: true,
        ),
      ],
    );
    final snapshot = ShopSnapshot(
      products: [_product],
      sales: [_sale('s1', 2)],
      restocks: const [],
      saleReturns: [saleReturn],
    );
    final backupBytes = ShopBackup.encode(snapshot);
    final archive = ZipDecoder().decodeBytes(
      shopDataExportArchive(snapshot, backupBytes: backupBytes),
    );

    expect(
      archive.files.map((file) => file.name).toSet(),
      {
        'dukenyi-backup.json',
        'products.csv',
        'sales.csv',
        'sale_returns.csv',
        'restocks.csv',
        'purchase_orders.csv',
        'expenses.csv',
        'stock_adjustments.csv',
        'daily_closings.csv',
        'stock_counts.csv',
      },
    );
    final backup =
        archive.files.singleWhere((file) => file.name == 'dukenyi-backup.json');
    final decoded = ShopBackup.decode(backup.content as List<int>);
    expect(decoded.sales.single.id, 's1');
    expect(decoded.saleReturns.single.id, 'r1');
    expect(decoded.products.single.name, 'Bread, Large');
    final productsCsv =
        archive.files.singleWhere((file) => file.name == 'products.csv');
    expect(utf8.decode(productsCsv.content as List<int>), contains('p1'));
    final salesCsv =
        archive.files.singleWhere((file) => file.name == 'sales.csv');
    expect(utf8.decode(salesCsv.content as List<int>), contains('s1'));
    final returnsCsv =
        archive.files.singleWhere((file) => file.name == 'sale_returns.csv');
    expect(utf8.decode(returnsCsv.content as List<int>), contains('Damaged'));
  });

  test('retention keeps daily/weekly/monthly representatives', () {
    final now = DateTime(2026, 12, 22, 12);
    BackupPoint at(String key, DateTime d) => BackupPoint(key, d);
    final points = [
      at('today-new', now),
      at('today-old', now.subtract(const Duration(hours: 2))),
      at('31d', now.subtract(const Duration(days: 31))),
      at('32d', now.subtract(const Duration(days: 32))),
      at('100d', now.subtract(const Duration(days: 100))),
      at('130d', now.subtract(const Duration(days: 130))),
      at('2020-a', DateTime(2020, 3, 1)),
      at('2020-b', DateTime(2020, 9, 1)),
    ];
    final kept = {for (final p in selectBackupsToKeep(points, now)) p.key};
    // All of the last 30 days are kept.
    expect(kept, containsAll(<String>['today-new', 'today-old']));
    // Exactly one of two backups in the same older week/month survives
    // across the full retention run.
    final oldKept = kept.intersection({'31d', '32d'});
    expect(oldKept.length, 1);
    expect(kept, contains('2020-b'));
    expect(kept, isNot(contains('2020-a')));
  });

  test('merge unions sales, void wins, quantity is recomputed', () {
    final opening = StockAdjustment(
      id: 'adj-open',
      productId: 'p1',
      productName: 'Bread, Large',
      delta: 10,
      reason: 'Opening stock',
      date: DateTime(2025, 12, 31),
    );
    final local = ShopSnapshot(
      products: [_product.copyWith(quantity: 9)],
      sales: [_sale('a', 1), _sale('shared', 1)],
      restocks: const [],
      adjustments: [opening],
    );
    final remote = ShopSnapshot(
      products: [_product.copyWith(quantity: 8)],
      sales: [
        _sale('b', 2, at: DateTime(2026, 1, 2, 9)),
        _sale('shared', 1, voided: true, at: DateTime(2026, 1, 1, 9)),
      ],
      restocks: const [],
      adjustments: [opening],
    );
    final merged = mergeShopSnapshots(local, remote);
    expect(merged.sales.map((s) => s.id).toSet(), {'a', 'b', 'shared'});
    expect(merged.sales.firstWhere((s) => s.id == 'shared').voided, isTrue);
    // 10 opening − 1 (a) − 2 (b); the voided shared sale does not count.
    expect(merged.products.single.quantity, 7);
  });

  test('snapshot merge keeps the newest product metadata including clears', () {
    final earlier = DateTime(2026, 1, 1);
    final later = DateTime(2026, 1, 2);
    final localProduct = _product.copyWith(
      sku: 'NEW-SKU',
      category: 'Audio',
      catalogUpdatedAt: later,
    );
    final remoteProduct = _product.copyWith(
      sku: 'OLD-SKU',
      category: 'Accessories',
      catalogUpdatedAt: earlier,
    );
    final local = ShopSnapshot(
      products: [localProduct.copyWith(clearCategory: true)],
      sales: const [],
      restocks: const [],
    );
    final remote = ShopSnapshot(
      products: [remoteProduct],
      sales: const [],
      restocks: const [],
    );

    final merged = mergeShopSnapshots(local, remote);

    expect(merged.products.single.sku, 'NEW-SKU');
    expect(merged.products.single.category, isNull);
    expect(merged.products.single.catalogUpdatedAt, later);
  });

  test('merge combines restocks for a zero-opening product', () {
    final product = _product.copyWith(quantity: 0);
    Restock restock(String id, int quantity, int day) => Restock(
          id: id,
          productId: product.id,
          productName: product.name,
          quantity: quantity,
          buyingPrice: 40,
          createdAt: DateTime(2026, 1, day),
        );
    final local = ShopSnapshot(
      products: [product.copyWith(quantity: 5)],
      sales: const [],
      restocks: [restock('local-restock', 5, 2)],
    );
    final remote = ShopSnapshot(
      products: [product.copyWith(quantity: 3)],
      sales: const [],
      restocks: [restock('remote-restock', 3, 2)],
    );

    final merged = mergeShopSnapshots(local, remote);

    expect(merged.products.single.quantity, 8);
    expect(
      merged.adjustments.singleWhere((a) => a.productId == product.id).delta,
      0,
    );
  });

  test('merge blends costs from concurrent receipts', () {
    final product = _product.copyWith(quantity: 10, buyingPrice: 40);
    final opening = StockAdjustment(
      id: 'opening-cost',
      productId: product.id,
      productName: product.name,
      delta: 10,
      reason: 'Opening stock',
      date: DateTime(2026, 1, 1),
      isOpeningBalance: true,
    );
    Restock receipt(String id, int quantity, int cost, int day) => Restock(
          id: id,
          productId: product.id,
          productName: product.name,
          quantity: quantity,
          buyingPrice: cost,
          createdAt: DateTime(2026, 1, day),
        );
    final localReceipt = receipt('receipt-local', 5, 100, 2);
    final remoteReceipt = receipt('receipt-remote', 3, 200, 3);
    final local = ShopSnapshot(
      products: [product.copyWith(quantity: 15, buyingPrice: 60)],
      sales: const [],
      restocks: [localReceipt],
      adjustments: [opening],
    );
    final remote = ShopSnapshot(
      products: [
        product.copyWith(
          name: 'Remote edit',
          quantity: 13,
          buyingPrice: 77,
          sellingPrice: 55,
        )
      ],
      sales: const [],
      restocks: [remoteReceipt],
      adjustments: [opening],
    );

    final merged = mergeShopSnapshots(local, remote);

    expect(merged.products.single.quantity, 18);
    expect(merged.products.single.buyingPrice, 83);
    expect(merged.products.single.name, 'Remote edit');
    expect(merged.products.single.sellingPrice, 55);
  });

  test('merge exposes over-received offline purchase orders', () {
    final product = _product.copyWith(quantity: 0);
    final opening = StockAdjustment(
      id: 'zero-opening-order',
      productId: product.id,
      productName: product.name,
      delta: 0,
      reason: 'Opening stock',
      date: DateTime(2026, 1, 1),
      isOpeningBalance: true,
    );
    final order = PurchaseOrder(
      id: 'order-1',
      productId: product.id,
      productName: product.name,
      supplier: 'Supplier A',
      quantity: 5,
      receivedQuantity: 0,
      buyingPrice: 40,
      createdAt: DateTime(2026, 1, 1),
    );
    Restock receipt(String id, int quantity) => Restock(
          id: id,
          productId: product.id,
          productName: product.name,
          quantity: quantity,
          buyingPrice: 40,
          createdAt: DateTime(2026, 1, 2),
          purchaseOrderId: order.id,
        );
    final merged = mergeShopSnapshots(
      ShopSnapshot(
        products: [product.copyWith(quantity: 3)],
        sales: const [],
        restocks: [receipt('receipt-a', 3)],
        purchaseOrders: [order.copyWith(receivedQuantity: 3)],
        adjustments: [opening],
      ),
      ShopSnapshot(
        products: [product.copyWith(quantity: 4)],
        sales: const [],
        restocks: [receipt('receipt-b', 4)],
        purchaseOrders: [order.copyWith(receivedQuantity: 4)],
        adjustments: [opening],
      ),
    );

    expect(merged.purchaseOrders.single.receivedQuantity, 7);
    expect(merged.purchaseOrders.single.isOverReceived, isTrue);
    expect(merged.products.single.quantity, 7);
  });

  test('sync merges cloud sales and pushes once', () async {
    SharedPreferences.setMockInitialValues({});
    final cloudSnapshot = ShopSnapshot(
      products: [_product.copyWith(quantity: 8)],
      sales: [_sale('cloud-sale', 2, at: DateTime(2026, 1, 1, 8))],
      restocks: const [],
    );
    final api = _FakeNeonApi(_dynamic(cloudSnapshot.toJson()));
    final store = LocalShopStore.fromData(
      products: [_product.copyWith(quantity: 9)],
      sales: [_sale('local-sale', 1, at: DateTime(2026, 1, 1, 10))],
      restocks: const [],
    );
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
    expect(store.sales.map((s) => s.id).toSet(), {'local-sale', 'cloud-sale'});
    expect(api.pushes, 1);

    await service.syncNow();
    expect(api.pushes, 1, reason: 'second sync is a no-op');
  });

  test('damaged main state recovers from the newest local backup', () async {
    SharedPreferences.setMockInitialValues({});
    final directory = await Directory.systemTemp.createTemp('dukenyi_bp_');
    final mainPath = '${directory.path}/shop.db';
    final backupPath = '${directory.path}/shop.db.backups';
    try {
      final store = await PersistentShopStore.openDatabase(
        await databaseFactoryIo.openDatabase(mainPath),
        seedSource: const _TestCatalog(),
        backupDatabase: await databaseFactoryIo.openDatabase(backupPath),
      );
      final product = store.products.first;
      store.recordSale({product.id: 2}, PaymentMethod.cash, UserRole.owner);
      await store.flush();
      await store.createLocalBackup(reason: 'test-backup');
      expect((await store.listLocalBackups()).length, greaterThanOrEqualTo(1));
      await store.close();
      store.dispose();

      final corruptDb = await databaseFactoryIo.openDatabase(mainPath);
      await stringMapStoreFactory
          .store('shop')
          .record('state')
          .put(corruptDb, {'version': 99});
      await corruptDb.close();

      final reopened = await PersistentShopStore.openDatabase(
        await databaseFactoryIo.openDatabase(mainPath),
        backupDatabase: await databaseFactoryIo.openDatabase(backupPath),
      );
      expect(reopened.sales.length, 1);
      final reasons = [
        for (final b in await reopened.listLocalBackups()) b.reason,
      ];
      expect(reasons, contains('test-backup'));
      await reopened.close();
      reopened.dispose();

      final reopenedAgain = await PersistentShopStore.openDatabase(
        await databaseFactoryIo.openDatabase(mainPath),
        backupDatabase: await databaseFactoryIo.openDatabase(backupPath),
      );
      final afterReopenReasons = [
        for (final b in await reopenedAgain.listLocalBackups()) b.reason,
      ];
      expect(
        afterReopenReasons.where((r) => r == 'pre-upgrade'),
        isEmpty,
        reason: 'v4 database should not create pre-upgrade backups on open',
      );
      await reopenedAgain.close();
      reopenedAgain.dispose();
    } finally {
      await directory.delete(recursive: true);
    }
  });
}

class _TestCatalog extends ShopSeedSource {
  const _TestCatalog();
  @override
  ShopSeedData create() => ShopSeedData(products: sampleProducts());
}

/// In-memory NeonApi stand-in implementing the versioned snapshot
/// semantics the sync service relies on.
class _FakeNeonApi extends NeonApi {
  _FakeNeonApi(Map<String, dynamic> cloud)
      : _cloud = cloud,
        _hash = canonicalJsonHash(cloud);

  Map<String, dynamic> _cloud;
  String _hash;
  int generation = 1;
  int pushes = 0;

  @override
  Future<String> fetchToken() async => 'token';

  @override
  Future<NeonSnapshotPull?> pullSnapshotMeta(
      String token, String shopId) async {
    return NeonSnapshotPull(
      data: const {},
      versionId: 'v1',
      hash: _hash,
      generation: generation,
      eventSeq: 0,
      updatedAt: DateTime(2026, 1, 2),
    );
  }

  @override
  Future<NeonSnapshotPull?> pullSnapshotRecord(String token, String shopId,
      {String? versionId}) async {
    return NeonSnapshotPull(
      data: jsonDecode(jsonEncode(_cloud)) as Map<String, dynamic>,
      versionId: 'v1',
      hash: _hash,
      generation: generation,
      updatedAt: DateTime(2026, 1, 2),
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
    if (generation != null && generation != this.generation) {
      throw const NeonApiException(409, 'stale_generation');
    }
    if (replace) this.generation++;
    _cloud = jsonDecode(jsonEncode(data)) as Map<String, dynamic>;
    _hash = dataHash ?? canonicalJsonHash(data);
    pushes++;
    return {
      'ok': true,
      'versionId': versionId,
      'dataHash': _hash,
      'generation': this.generation,
    };
  }

  @override
  Future<List<NeonSnapshotVersion>> listSnapshotVersions(
          String token, String shopId,
          {int limit = 50}) async =>
      const [];

  @override
  Future<NeonEventPage> pullEvents(String token, String shopId,
          {required int afterSeq, int limit = 200}) async =>
      NeonEventPage(events: const [], latestSeq: 0, generation: generation);

  @override
  Future<NeonEventPushResult> pushEvents(
      String token, String shopId, List<Map<String, dynamic>> events) async {
    return NeonEventPushResult(
      accepted: events.length,
      duplicates: 0,
      latestSeq: 0,
      generation: generation,
    );
  }
}
