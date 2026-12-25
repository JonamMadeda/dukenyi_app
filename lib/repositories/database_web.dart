import 'package:sembast_web/sembast_web.dart';

Future<Database> openShopDatabase(String name) =>
    databaseFactoryWeb.openDatabase(name);

Future<void> deleteShopDatabase(String name) =>
    databaseFactoryWeb.deleteDatabase(name);

Future<void> migrateLegacyShopDatabaseIfNeeded(
  String targetName, {
  String? expectedShopId,
}) async {}
