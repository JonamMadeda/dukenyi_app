import 'seed/demo_shop_seed.dart';
import 'seed/shop_seed_source.dart';

/// Demo and live data use separate databases. Set SHOP_DEMO_DATA=false to
/// open the live database, which starts empty on a new installation.
abstract final class ShopDataConfig {
  static const demo =
      bool.fromEnvironment('SHOP_DEMO_DATA', defaultValue: true);
  static const databaseName = demo ? 'dukenyi_demo.db' : 'dukenyi.db';
  static ShopSeedSource get seedSource =>
      demo ? const DemoShopSeedSource() : const EmptyShopSeedSource();
}
