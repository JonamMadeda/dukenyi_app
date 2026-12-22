import 'package:flutter_test/flutter_test.dart';
import 'package:dukenyi/repositories/seed/shop_seed_source.dart';
import 'package:dukenyi/repositories/shop_data_config.dart';

void main() {
  test('live and developer demo stores are separate and shop-scoped', () {
    final firstDemo = ShopDataConfig.demoDatabaseName('shop-one');
    final secondDemo = ShopDataConfig.demoDatabaseName('shop-two');

    expect(ShopDataConfig.liveDatabaseName, isNot(firstDemo));
    expect(firstDemo, isNot(secondDemo));
    expect(ShopDataConfig.demoDatabaseName('shop/one'), isNot(contains('/')));
    expect(
      ShopDataConfig.seedSourceFor(false),
      isA<EmptyShopSeedSource>(),
    );
  });
}
