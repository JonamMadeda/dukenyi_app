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
import 'daily_tools_screen.dart';

String _roleLabel(UserRole role) => switch (role) {
      UserRole.owner => 'Shop owner',
      UserRole.attendant => 'Attendant',
      UserRole.admin => 'Administrator',
    };

/// User account page, opened from the account icon in the top bar.
/// Shows who is signed in and the app version, and groups the
/// account-level actions that used to sit on the dashboard/top bar:
/// Shop tools (owners), Check for updates, and Sign out.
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

  Future<void> _confirmSignOut(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Sign out?'),
        content: const Text(
            'You can sign in again with your Dukenyi account any time.'),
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

  Widget _infoTile(IconData icon, String title, String value) => ShopCard(
          child: ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis),
      ));

  Widget _actionTile(
          IconData icon, String title, String subtitle, VoidCallback onTap) =>
      ShopCard(
          child: ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ));

  @override
  Widget build(BuildContext context) {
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
    final showShopTools = store != null && role == UserRole.owner;

    return Scaffold(
      appBar: AppBar(title: const Text('Account')),
      body: ListView(
        padding: const EdgeInsets.all(16),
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
          if (shopId != null && shopId.isNotEmpty && role != UserRole.admin)
            _infoTile(Icons.storefront_outlined, 'Shop ID', shopId),
          if (role != UserRole.admin)
            _infoTile(
              Icons.storage_outlined,
              'Shop data',
              session == null
                  ? 'Local preview'
                  : demoData
                      ? 'Demo data'
                      : 'Local data',
            ),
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
          if (showShopTools) ...[
            const SizedBox(height: 8),
            Text('Shop', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            _actionTile(
              Icons.handyman_outlined,
              'Shop tools',
              'Attendant accounts, stock count, closing & backup',
              () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => DailyToolsScreen(
                        store: store!,
                        neonApi: neonApi,
                        syncService: syncService,
                        shopId: session?.shopId,
                        demoData: demoData,
                        showAttendantTools: showAttendantTools,
                      ))),
            ),
          ],
          if (onSignOut != null) ...[
            const SizedBox(height: 16),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                  foregroundColor: DukenyiColors.error),
              onPressed: () => _confirmSignOut(context),
              icon: const Icon(Icons.logout),
              label: const Text('Sign out'),
            ),
          ],
        ],
      ),
    );
  }
}
