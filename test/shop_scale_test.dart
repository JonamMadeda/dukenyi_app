import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dukenyi/data/canonical_json.dart';
import 'package:dukenyi/data/shop_snapshot.dart';
import 'package:dukenyi/models/product.dart';
import 'package:dukenyi/models/userrole.dart';
import 'package:dukenyi/repositories/local_shop_store.dart';
import 'package:dukenyi/repositories/persistent_shop_store.dart';
import 'package:sembast/sembast_io.dart';

/// Scale smoke test (report finding F3): records ~3 years of trading
/// (30 sales/day) through the real store, then times the whole-snapshot
/// encode/restore that every local save performs. Timings are printed
/// for information; only correctness is asserted.
void main() {
  test('three years of sales: record, encode, restore', () async {
    final product = Product(
      id: 'p1',
      name: 'Bread',
      buyingPrice: 40,
      sellingPrice: 60,
      quantity: 1000000,
      lowStockThreshold: 10,
    );
    final store = LocalShopStore.fromData(
      products: [product],
      sales: const [],
      restocks: const [],
    );

    const days = 365 * 3;
    const perDay = 30;
    final recordWatch = Stopwatch()..start();
    for (var i = 0; i < days * perDay; i++) {
      store.recordSale({'p1': 1}, PaymentMethod.cash, UserRole.owner);
    }
    recordWatch.stop();

    final encodeWatch = Stopwatch()..start();
    final snapshot = store.exportSnapshot();
    final jsonText = jsonEncode(snapshot.toJson());
    encodeWatch.stop();

    final gzipBytes = GZipCodec().encode(utf8.encode(jsonText)).length;
    final hashWatch = Stopwatch()..start();
    canonicalJsonHash(snapshot.toJson());
    hashWatch.stop();

    final restoreWatch = Stopwatch()..start();
    final restored = ShopSnapshot.fromJson(
        Map<String, Object?>.from(jsonDecode(jsonText) as Map));
    restoreWatch.stop();

    debugPrint('SCALE sales=${days * perDay} '
        'recordMs=${recordWatch.elapsedMilliseconds} '
        'encodeMs=${encodeWatch.elapsedMilliseconds} '
        'jsonBytes=${jsonText.length} gzipBytes=$gzipBytes '
        'hashMs=${hashWatch.elapsedMilliseconds} '
        'restoreMs=${restoreWatch.elapsedMilliseconds}');

    expect(restored.sales.length, days * perDay);
    expect(restored.products.single.quantity,
        1000000 - days * perDay);
    store.dispose();

    // Cost of one on-device save (the per-sale Sembast rewrite) at full
    // 3-year scale, averaged over 5 flushes of the identical snapshot.
    final directory = await Directory.systemTemp.createTemp('dukenyi_scale_');
    try {
      final persistent = await PersistentShopStore.openDatabase(
        await databaseFactoryIo
            .openDatabase('${directory.path}/shop.db'),
      );
      persistent.restoreSnapshot(snapshot);
      await persistent.flush();
      // flush() is journal-only now (fast); the full snapshot rewrite
      // happens on the coalesced timer or at close. Time the forced
      // write at close to see its isolated cost at this scale.
      final flushWatch = Stopwatch()..start();
      await persistent.close();
      flushWatch.stop();
      debugPrint('SCALE snapshotWriteOnCloseMs='
          '${flushWatch.elapsedMilliseconds}');
      persistent.dispose();
    } finally {
      await directory.delete(recursive: true);
    }
  });
}
