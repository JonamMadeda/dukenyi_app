import 'dart:async';

import 'package:sembast/sembast.dart';

import '../data/shop_snapshot.dart';

import 'database_factory.dart';
import 'local_shop_store.dart';
import 'seed/shop_seed_source.dart';

typedef ShopData = Map<String, Object?>;

class PersistentShopStore extends LocalShopStore {
  final Database _database;
  static final _records = stringMapStoreFactory.store('shop');
  static const _key = 'state';
  Future<void> _pending = Future<void>.value();
  Future<void>? _closing;

  PersistentShopStore._(
    this._database, {
    required super.products,
    required super.sales,
    required super.restocks,
    super.expenses,
    super.adjustments,
    super.closings,
    super.counts,
  }) : super.fromData();

  static Future<PersistentShopStore> open({
    required String databaseName,
    required ShopSeedSource seedSource,
  }) async {
    final database = await openShopDatabase(databaseName);
    try {
      return await openDatabase(database, seedSource: seedSource);
    } catch (_) {
      await database.close();
      rethrow;
    }
  }

  static Future<PersistentShopStore> openDatabase(
    Database database, {
    ShopSeedSource seedSource = const EmptyShopSeedSource(),
  }) async {
    final data = await _records.record(_key).get(database);
    if (data == null) {
      final seed = seedSource.create();
      final store = PersistentShopStore._(
        database,
        products: seed.products,
        sales: seed.sales,
        restocks: seed.restocks,
        expenses: seed.expenses,
      );
      await store.flush();
      return store;
    }
    final snapshot = ShopSnapshot.fromJson(data,
        legacyExpenses:
            data['version'] == 1 ? seedSource.upgradeExpenses() : const []);
    final store = PersistentShopStore._(
      database,
      products: snapshot.products,
      sales: snapshot.sales,
      restocks: snapshot.restocks,
      expenses: snapshot.expenses,
      adjustments: snapshot.adjustments,
      closings: snapshot.closings,
      counts: snapshot.counts,
    );
    if (data['version'] != 3) await store.flush();
    return store;
  }

  ShopData _snapshot() => exportSnapshot().toJson();
  @override
  Future<void> flush() {
    final snapshot = _snapshot();
    final write = _pending.then((_) async {
      await _records.record(_key).put(_database, snapshot);
    });
    _pending = write.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return write;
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

  Future<void> close() => _closing ??= _pending.then((_) => _database.close());
}
