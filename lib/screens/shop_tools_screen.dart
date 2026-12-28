import 'package:material_ui/material_ui.dart';

import '../neon/neon_api.dart';
import '../repositories/shop_store.dart';
import '../sync/shop_sync_service.dart';
import '../widgets/common.dart';
import 'attendant_accounts_screen.dart';
import 'daily_tools_screen.dart';
import 'messages_screen.dart';
import 'return_requests_screen.dart';

/// Owner shop-management hub, opened from the top-bar menu (not buried in
/// the account page). Lists the shop tools; each opens its own page in
/// [daily_tools_screen.dart]. "Check for updates" deliberately lives on
/// the account page instead — it is an app action, not a shop tool.
class ShopToolsScreen extends StatelessWidget {
  final ShopStore store;
  final NeonApi? neonApi;
  final ShopSyncService? syncService;
  final String? shopId;
  final bool demoData;
  final bool showAttendantTools;
  final String? ownerOperatorId;
  final String? ownerOperatorName;

  const ShopToolsScreen({
    super.key,
    required this.store,
    this.neonApi,
    this.syncService,
    this.shopId,
    this.demoData = false,
    this.showAttendantTools = false,
    this.ownerOperatorId,
    this.ownerOperatorName,
  });

  /// Pushes a tool page; when it pops with `true` (it saved something),
  /// confirm with a success toast from this still-mounted context — the
  /// tool page itself is gone by then, so it cannot show one reliably.
  Future<void> _push(
    BuildContext context,
    Widget page, {
    String? successMessage,
  }) async {
    final saved = await Navigator.of(context)
        .push(MaterialPageRoute<bool>(builder: (_) => page));
    if (saved == true && successMessage != null && context.mounted) {
      showSuccess(context, successMessage);
    }
  }

  // Material(transparency) so ListTile ink paints above ShopCard's
  // decorated background instead of being hidden under it.
  Widget _toolTile(
    IconData icon,
    String title,
    String subtitle,
    VoidCallback onTap,
  ) =>
      ShopCard(
        child: Material(
          type: MaterialType.transparency,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(icon),
            title: Text(title),
            subtitle: Text(subtitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: onTap,
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Shop tools')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (showAttendantTools && neonApi != null)
              _toolTile(
                Icons.person_add_outlined,
                'Attendant accounts',
                'Create and manage attendant logins',
                () => _push(context, AttendantAccountsScreen(api: neonApi!)),
              ),
            _toolTile(
              Icons.assignment_return_outlined,
              'Return requests',
              store.returnRequests.any((r) => r.isPending)
                  ? 'Attendant requests waiting for your decision'
                  : 'Approve or decline attendant return requests',
              () => _push(
                context,
                ReturnRequestsScreen(
                  store: store,
                  decidedById: ownerOperatorId,
                  decidedByName: ownerOperatorName,
                ),
              ),
            ),
            _toolTile(
              Icons.message_outlined,
              'Message attendants',
              'Send announcements to attendant phones',
              () => _push(
                context,
                OwnerMessagesScreen(
                    store: store, authorName: ownerOperatorName),
              ),
            ),
            _toolTile(
              Icons.inventory_2_outlined,
              'Restock checklist',
              'Plan and record delivered stock',
              () => _push(
                context,
                RestockChecklistScreen(store: store),
                successMessage: 'Purchase order created.',
              ),
            ),
            _toolTile(
              Icons.fact_check_outlined,
              'Stock count',
              'Count items and review differences',
              () => _push(
                context,
                StockCountScreen(store: store, syncService: syncService),
                successMessage: 'Stock count saved.',
              ),
            ),
            _toolTile(
              Icons.calculate_outlined,
              'Daily closing',
              'Compare cash and M-Pesa collections',
              () => _push(
                context,
                DailyClosingScreen(store: store),
                successMessage: 'Daily closing saved.',
              ),
            ),
            _toolTile(
              Icons.bar_chart,
              'Product performance',
              'See the most and least sold items',
              () => _push(context, ProductPerformanceScreen(store: store)),
            ),
            _toolTile(
              Icons.save_alt,
              'Backup and restore',
              'Save or recover shop records',
              () => _push(
                context,
                BackupScreen(
                  store: store,
                  syncService: syncService,
                  shopId: shopId,
                  demoData: demoData,
                ),
              ),
            ),
          ],
        ),
      );
}
