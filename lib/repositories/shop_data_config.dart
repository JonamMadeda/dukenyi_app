import 'seed/demo_shop_seed.dart';
import 'seed/shop_seed_source.dart';

/// Demo and live data use separate databases. Set SHOP_DEMO_DATA=false to
/// open the live database, which starts empty on a new installation.
abstract final class ShopDataConfig {
  static const demo =
      bool.fromEnvironment('SHOP_DEMO_DATA', defaultValue: false);
  static const liveDatabaseName = 'dukenyi.db';

  static String demoDatabaseName(String shopId) {
    final safeShopId = shopId
        .replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')
        .substring(0, shopId.length > 64 ? 64 : shopId.length);
    return 'dukenyi_demo_electronics_v1_$safeShopId.db';
  }

  static ShopSeedSource seedSourceFor(bool demoData) => demo && demoData
      ? const DemoShopSeedSource()
      : const EmptyShopSeedSource();
}
