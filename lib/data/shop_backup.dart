import 'dart:convert';
import 'dart:typed_data';

import 'shop_snapshot.dart';

class ShopBackup {
  static Uint8List encode(ShopSnapshot snapshot) => Uint8List.fromList(
        utf8.encode(jsonEncode({
          'format': 'nerea-shop-backup',
          'version': 1,
          'createdAt': DateTime.now().toIso8601String(),
          'data': snapshot.toJson(),
        })),
      );

  static ShopSnapshot decode(List<int> bytes) {
    final value = jsonDecode(utf8.decode(bytes));
    if (value is! Map ||
        value['format'] != 'nerea-shop-backup' ||
        value['version'] != 1 ||
        value['data'] is! Map) {
      throw const FormatException('Unsupported shop backup.');
    }
    return ShopSnapshot.fromJson(
        Map<String, Object?>.from(value['data'] as Map));
  }
}
