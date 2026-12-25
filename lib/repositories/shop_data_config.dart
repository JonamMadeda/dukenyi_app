import 'seed/demo_shop_seed.dart';
import 'seed/shop_seed_source.dart';

/// Demo and live data use separate databases. Set SHOP_DEMO_DATA=false to
/// open the live database, which starts empty on a new installation.
abstract final class ShopDataConfig {
  static const demo =
      bool.fromEnvironment('SHOP_DEMO_DATA', defaultValue: false);
  static const liveDatabaseName = 'dukenyi.db';

  static String _safeShopId(String shopId) {
    final sanitized = shopId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return sanitized.substring(0, sanitized.length > 64 ? 64 : sanitized.length);
  }

  /// Shop-scoped live database filename so multiple accounts on one device
  /// never collide or lock each other out. Legacy single-shop `dukenyi.db`
  /// is migrated automatically on first open for the active shop.
  static String liveDatabaseNameFor(String? shopId) {
    if (shopId == null || shopId.isEmpty) return liveDatabaseName;
    return 'dukenyi_live_${_safeShopId(shopId)}.db';
  }

  static String demoDatabaseName(String shopId) {
    return 'dukenyi_demo_electronics_v1_${_safeShopId(shopId)}.db';
  }

  static ShopSeedSource seedSourceFor(bool demoData) => demo && demoData
      ? const DemoShopSeedSource()
      : const EmptyShopSeedSource();
}
