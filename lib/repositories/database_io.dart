import 'package:path_provider/path_provider.dart';
import 'package:sembast/sembast_io.dart';

Future<Database> openShopDatabase(String name) async {
  final directory = await getApplicationSupportDirectory();
  return databaseFactoryIo.openDatabase('${directory.path}/$name');
}

Future<void> deleteShopDatabase(String name) async {
  final directory = await getApplicationSupportDirectory();
  await databaseFactoryIo.deleteDatabase('${directory.path}/$name');
}
