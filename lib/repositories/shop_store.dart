import 'package:flutter/foundation.dart';

import 'repositories.dart';

abstract class ShopStore
    implements
        Listenable,
        ProductRepository,
        SalesRepository,
        RestockRepository,
        SummaryRepository,
        ExpenseRepository,
        DailyToolsRepository {
  String newId();
  Future<void> flush();
  void dispose();
}
