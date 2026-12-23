import 'package:flutter/foundation.dart';

import '../sync/shop_event.dart';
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

  /// Locally generated events not yet acknowledged by the cloud.
  List<ShopEvent> pendingEvents();

  /// Number of pending events, without building the list. For UI builds.
  int get pendingEventCount;

  /// Marks events as pushed to the cloud (removes them from pending).
  void markEventsSynced(Iterable<String> eventIds);

  /// Applies one event received from another device. Idempotent:
  /// re-applying the same event has no effect.
  void applyRemoteEvent(ShopEvent event);
}
