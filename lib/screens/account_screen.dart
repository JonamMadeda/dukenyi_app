import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../models/userrole.dart';
import '../neon/neon_api.dart';
import '../repositories/shop_store.dart';
import '../sync/shop_sync_service.dart';
import '../theme/dukenyicolors.dart';
import '../updater/update_dialog.dart';
import '../updater/updater_config.dart';
import '../widgets/common.dart';
import 'attendant_dashboard.dart';
import 'change_password_screen.dart';

String _roleLabel(UserRole role) => switch (role) {
      UserRole.owner => 'Shop owner',
      UserRole.attendant => 'Attendant',
      UserRole.admin => 'Administrator',
    };

/// User account page, opened from the top-bar menu.
/// Shows who is signed in and the app version, and groups the
/// account-level actions that used to sit on the dashboard/top bar:
/// Check for updates and Sign out. (Shop tools moved to their own page,
/// also reached from the top-bar menu.)
class AccountScreen extends StatelessWidget {
  final NeonSession? session;
  final UserRole role;
  final bool demoData;
  final ShopStore? store;
  final NeonApi? neonApi;
  final ShopSyncService? syncService;
  final bool showAttendantTools;
  final VoidCallback? onSignOut;
  const AccountScreen({
    super.key,
    this.session,
    required this.role,
    this.demoData = false,
    this.store,
    this.neonApi,
    this.syncService,
    this.showAttendantTools = false,
    this.onSignOut,
  });

  Future<void> _changePassword(BuildContext context) async {
    final api = neonApi;
    if (api == null) return;
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => ChangePasswordScreen(api: api)),
    );
    if (changed == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Password changed.')),
      );
    }
  }

  Future<void> _confirmSignOut(BuildContext context) async {
    final pending = store?.pendingEventCount ?? 0;
    final message = pending > 0
        ? 'This device has $pending unsynced ${pending == 1 ? 'change' : 'changes'} '
            'waiting for cloud backup. Your records stay on this phone, and '
            'you should sign back into this same shop to finish syncing.'
        : 'You can sign in again with your Dukenyi account any time.';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Sign out?'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (confirmed == true) onSignOut?.call();
  }

  // Material(transparency) so ListTile ink paints above ShopCard's
  // decorated background instead of being hidden under it.
  Widget _infoTile(IconData icon, String title, String value,
          {int maxLines = 1}) =>
      ShopCard(
          child: Material(
        type: MaterialType.transparency,
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(icon),
          title: Text(title),
          subtitle:
              Text(value, maxLines: maxLines, overflow: TextOverflow.ellipsis),
        ),
      ));

  Widget _faqTile(String question, String answer) => ShopCard(
        child: Material(
          type: MaterialType.transparency,
          child: ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 8),
            title: Text(question),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Text(answer),
              ),
            ],
          ),
        ),
      );

  Widget _dutyTile(IconData icon, String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 20),
          const SizedBox(width: 12),
          Expanded(child: Text(text)),
        ]),
      );

  Widget _actionTile(
          IconData icon, String title, String subtitle, VoidCallback onTap) =>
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
      ));

  @override
  Widget build(BuildContext context) {
    final currentStore = store;
    return Scaffold(
      appBar: AppBar(title: const Text('Account')),
      // Rebuild on store changes so the attendant activity and backup
      // tiles stay current while this page is open.
      body: currentStore == null
          ? _body(context)
          : ListenableBuilder(
              listenable: currentStore,
              builder: (context, _) => _body(context),
            ),
    );
  }

  Widget _body(BuildContext context) {
    final displayName = session?.displayName?.trim();
    final email = session?.email;
    final hasName = displayName != null && displayName.isNotEmpty;
    final title = hasName ? displayName : (email ?? 'Local preview');
    final subtitle = hasName && email != null
        ? email
        : session == null
            ? 'Not signed in'
            : _roleLabel(role);
    final initial = title.isEmpty ? '?' : title.characters.first.toUpperCase();
    final shopId = session?.shopId;
    final isAttendant = role == UserRole.attendant;
    final activity = (isAttendant && store != null)
        ? attendantTodayActivity(store!, session?.userId)
        : null;
    final pending = store?.pendingEventCount ?? 0;
    final syncStatus = session == null
        ? 'Local preview — saved on this phone'
        : demoData
            ? 'Demo data — saved on this phone'
            : pending > 0
                ? '$pending ${pending == 1 ? 'change' : 'changes'} waiting to back up'
                : 'All changes backed up to the shop';
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        ShopCard(
          child: Row(children: [
            CircleAvatar(
              radius: 28,
              backgroundColor: DukenyiColors.primary,
              child: Text(initial,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.bold)),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
            const SizedBox(width: 8),
            BadgeLabel(_roleLabel(role), color: DukenyiColors.primary),
          ]),
        ),
        const SizedBox(height: 8),
        Text('Account', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        if (email != null) _infoTile(Icons.mail_outline, 'Email', email),
        _infoTile(Icons.badge_outlined, 'Role', _roleLabel(role)),
        // The raw shop identifier only means something to the owner.
        if (shopId != null && shopId.isNotEmpty && role == UserRole.owner)
          _infoTile(Icons.storefront_outlined, 'Shop ID', shopId),
        if (role == UserRole.owner)
          _infoTile(
            Icons.storage_outlined,
            'Shop data',
            session == null
                ? 'Local preview'
                : demoData
                    ? 'Demo data'
                    : 'Local data',
          ),
        if (neonApi != null && session != null)
          _actionTile(
            Icons.lock_outline,
            'Change password',
            'Set a new password for this account',
            () => _changePassword(context),
          ),
        if (isAttendant) ...[
          const SizedBox(height: 8),
          Text('Your activity', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          _infoTile(
            Icons.point_of_sale_outlined,
            'Sales you recorded today',
            activity == null || activity.salesCount == 0
                ? 'No sales recorded by you yet today'
                : '${activity.salesCount} ${activity.salesCount == 1 ? 'sale' : 'sales'} · '
                    '${money(activity.cash + activity.mpesa)} collected',
            maxLines: 2,
          ),
          _infoTile(
            Icons.cloud_upload_outlined,
            'Backup & sync',
            syncStatus,
            maxLines: 2,
          ),
          const SizedBox(height: 8),
          Text('What you can do',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          ShopCard(
            child: Column(children: [
              _dutyTile(Icons.point_of_sale_outlined,
                  'Record sales and give customers their receipt.'),
              _dutyTile(Icons.inventory_2_outlined,
                  'Check selling prices and stock levels in the Stock tab.'),
              _dutyTile(Icons.notifications_none_outlined,
                  'Ask for a restock from the Stock tab when something is low or out.'),
              const SizedBox(height: 8),
              Text(
                'Shop profit, costs and other shop records are visible '
                'only to the shop owner.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ]),
          ),
          const SizedBox(height: 8),
          Text('Help', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          _faqTile(
            'How do I record a sale?',
            'Tap Sell in the bottom bar (or New sale on Home), add the items, choose '
                'Cash or M-Pesa, then confirm. The sale is saved on this '
                'phone right away and backs up when you are online. '
                'You can share the receipt with the customer afterwards.',
          ),
          _faqTile(
            'Something is out of stock. What should I do?',
            'Open the Stock tab and tap Request restock on the item. '
                'The shop owner sees the request and handles buying '
                'from suppliers.',
          ),
          _faqTile(
            'I recorded a sale with no signal. Is it safe?',
            'Yes. Sales stay on this phone and back up automatically '
                'when the connection returns. Check Backup & sync above '
                'if you are unsure — waiting changes are counted there.',
          ),
          _faqTile(
            "Why can't I see profit or costs?",
            'Those belong to the shop owner. You see selling prices, '
                'stock levels and your own sales — everything you need '
                'at the counter.',
          ),
        ],
        const SizedBox(height: 8),
        Text('App', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        FutureBuilder<PackageInfo>(
          future: PackageInfo.fromPlatform(),
          builder: (context, snapshot) {
            final info = snapshot.data;
            final version = info?.version ?? '';
            final build = info?.buildNumber ?? '';
            return _infoTile(
              Icons.info_outline,
              'App version',
              version.isEmpty
                  ? 'Unknown'
                  : build.isEmpty
                      ? version
                      : '$version+$build',
            );
          },
        ),
        if (UpdaterConfig.isConfigured)
          _actionTile(
            Icons.system_update_outlined,
            'Check for updates',
            'Get the latest version from GitHub',
            () => checkForUpdatesManually(context),
          ),
        if (onSignOut != null) ...[
          const SizedBox(height: 16),
          OutlinedButton.icon(
            style:
                OutlinedButton.styleFrom(foregroundColor: DukenyiColors.error),
            onPressed: () => _confirmSignOut(context),
            icon: const Icon(Icons.logout),
            label: const Text('Sign out'),
          ),
        ],
      ],
    );
  }
}
