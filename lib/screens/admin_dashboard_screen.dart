import 'package:material_ui/material_ui.dart';

import '../models/userrole.dart';
import '../neon/neon_api.dart';
import '../theme/dukenyicolors.dart';
import '../widgets/common.dart';
import 'account_screen.dart';

/// Platform administrator shell with separate pages:
/// Overview (platform/user counts + recorded security activity), Users
/// (search/filter/manage) and Onboard (create new accounts).
///
/// Privacy by design: admins manage *accounts* only. Shop sales and
/// revenue are never shown here, and no endpoint returns shop record
/// contents to an admin; account lifecycle actions are recorded in
/// the server-side audit log shown on the Overview page.
class AdminDashboardScreen extends StatefulWidget {
  final NeonApi api;
  final NeonSession session;
  final VoidCallback onSignOut;
  const AdminDashboardScreen({
    super.key,
    required this.api,
    required this.session,
    required this.onSignOut,
  });

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();

  Map<String, dynamic>? _overview;
  List<Map<String, dynamic>> _users = const [];
  List<Map<String, dynamic>> _syncHealth = const [];
  List<Map<String, dynamic>> _auditEntries = const [];
  bool _loading = true;
  bool _busy = false;
  bool _obscure = true;
  String? _error;
  String _roleFilter = 'all';
  String _query = '';
  int _page = 0;
  UserRole _newRole = UserRole.owner;
  String? _selectedShopId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  String _message(Object error) {
    if (error is NeonApiException) {
      if (error.message.contains('admin_only')) {
        return 'Only the platform admin can do that.';
      }
      if (error.message.contains('could_not_create_account')) {
        return 'That email already has an account.';
      }
      if (error.message.contains('shop_not_found')) {
        return 'Choose a valid owner shop for this attendant.';
      }
      if (error.message.contains('cannot_modify')) {
        return 'Admin accounts cannot be changed or removed here.';
      }
      if (error.message.contains('reason_required')) {
        return 'Give a reason of at least 10 characters for this access.';
      }
      return 'Request failed (${error.statusCode}). Please try again.';
    }
    return 'Could not reach Neon. Check your connection.';
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final token = await widget.api.fetchToken();
      final overview = await widget.api.adminOverview(token);
      final users = await widget.api.adminListUsers(token);
      var syncHealth = const <Map<String, dynamic>>[];
      try {
        syncHealth = await widget.api.adminSyncHealth(token);
      } catch (_) {
        // Backup health is supplementary; keep the overview working.
      }
      var auditEntries = const <Map<String, dynamic>>[];
      try {
        auditEntries = await widget.api.adminAuditLog(token);
      } catch (_) {
        // The security-activity list is supplementary too.
      }
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _users = users;
        _syncHealth = syncHealth;
        _auditEntries = auditEntries;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<Map<String, dynamic>> get _owners =>
      _users.where((u) => u['role'] == 'owner').toList();

  List<Map<String, dynamic>> get _filtered {
    var list = _users;
    if (_roleFilter != 'all') {
      list = list.where((u) => u['role'] == _roleFilter).toList();
    }
    final q = _query.trim().toLowerCase();
    if (q.isNotEmpty) {
      list = list.where((u) {
        final name = ((u['displayName'] as String?) ?? '').toLowerCase();
        final email = ((u['email'] as String?) ?? '').toLowerCase();
        return name.contains(q) || email.contains(q);
      }).toList();
    }
    return list;
  }

  Future<void> _createUser() async {
    if (_busy) return;
    final name = _name.text.trim();
    final email = _email.text.trim();
    final password = _password.text;
    if (name.isEmpty || !email.contains('@')) {
      setState(() => _error = 'Enter the user\'s name and a valid email.');
      return;
    }
    if (password.length < 8) {
      setState(() => _error = 'Password must be at least 8 characters.');
      return;
    }
    if (_newRole == UserRole.attendant && _selectedShopId == null) {
      setState(() => _error = 'Choose the owner shop for this attendant.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final token = await widget.api.fetchToken();
      await widget.api.adminCreateUser(
        token,
        name: name,
        email: email,
        password: password,
        role: _newRole.name,
        shopId: _newRole == UserRole.attendant ? _selectedShopId : null,
      );
      _name.clear();
      _email.clear();
      _password.clear();
      if (!mounted) return;
      showSuccess(context, 'User created: $email');
      await _load();
      if (!mounted) return;
      setState(() => _page = 1);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editUser(Map<String, dynamic> user) async {
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (_) => _EditUserDialog(user: user),
    );
    if (result == null || !mounted) return;
    try {
      final token = await widget.api.fetchToken();
      await widget.api.adminUpdateUser(
        token,
        user['userId'] as String,
        displayName: result['displayName'],
        role: result['role'],
      );
      if (!mounted) return;
      showSuccess(context, 'User updated.');
      await _load();
    } catch (e) {
      if (!mounted) return;
      showMessage(context, _message(e));
    }
  }

  Future<void> _toggleSuspend(Map<String, dynamic> user) async {
    final suspended = user['status'] == 'suspended';
    final name = (user['displayName'] as String?)?.trim().isNotEmpty == true
        ? user['displayName'] as String
        : user['email'] as String;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(suspended ? 'Reactivate access?' : 'Suspend access?'),
        content: Text(suspended
            ? '$name will be able to sign in and use Dukenyi again.'
            : '$name will be signed out everywhere and blocked from '
                'signing in until reactivated. Their shop data stays '
                'in the database.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel')),
          FilledButton(
            style: suspended
                ? null
                : FilledButton.styleFrom(
                    backgroundColor: DukenyiColors.error,
                    foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(suspended ? 'Reactivate' : 'Suspend'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final token = await widget.api.fetchToken();
      await widget.api.adminUpdateUser(
        token,
        user['userId'] as String,
        status: suspended ? 'active' : 'suspended',
      );
      if (!mounted) return;
      if (suspended) {
        showSuccess(context, 'Access reactivated for ${user['email']}.');
      } else {
        // Suspending is reversible through the same update API, so
        // the toast offers a real Undo (reactivate). Removing access
        // further below has no such reverse operation and gets none.
        showSuccess(
          context,
          'Access suspended for ${user['email']}.',
          actionLabel: 'Undo',
          onPressed: () async {
            try {
              final undoToken = await widget.api.fetchToken();
              await widget.api.adminUpdateUser(
                undoToken,
                user['userId'] as String,
                status: 'active',
              );
              if (!mounted) return;
              showSuccess(context, 'Access reactivated for ${user['email']}.');
            } catch (e) {
              if (mounted) showMessage(context, _message(e));
            } finally {
              if (mounted) await _load();
            }
          },
        );
      }
      await _load();
    } catch (e) {
      if (!mounted) return;
      showMessage(context, _message(e));
    }
  }

  Future<void> _confirmDelete(Map<String, dynamic> user) async {
    final name = (user['displayName'] as String?)?.trim().isNotEmpty == true
        ? user['displayName'] as String
        : user['email'] as String;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remove app access?'),
        content: Text(
            '$name (${user['email']}) will no longer be able to sign in to '
            'Dukenyi. Their shop data stays in the database.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: DukenyiColors.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Remove access'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final token = await widget.api.fetchToken();
      await widget.api.adminDeleteUser(token, user['userId'] as String);
      if (!mounted) return;
      showSuccess(context, 'Access removed for ${user['email']}.');
      await _load();
    } catch (e) {
      if (!mounted) return;
      showMessage(context, _message(e));
    }
  }

  String _capitalized(String value) =>
      value.isEmpty ? value : '${value[0].toUpperCase()}${value.substring(1)}';

  String _shopShort(String shopId) =>
      shopId.length > 18 ? '${shopId.substring(0, 15)}…' : shopId;

  String _auditLabel(String? action) => switch (action) {
        'user_created' => 'Account created',
        'attendant_created' => 'Attendant created',
        'admin_created' => 'Admin account created',
        'password_changed' => 'Password changed',
        'user_updated' => 'Account updated',
        'attendant_updated' => 'Attendant updated',
        'user_deleted' => 'Account removed',
        _ => action ?? 'Security event',
      };

  String _auditDetail(Map<String, dynamic> entry) {
    final metadata = entry['metadata'] as Map<String, dynamic>? ?? const {};
    final parts = <String>[
      if (metadata['role'] is String) '${metadata['role']}',
      if (metadata['fields'] is List)
        'changed ${(metadata['fields'] as List).join(', ')}',
      if (metadata['forced'] == true) 'forced first sign-in rotation',
      if (entry['action'] == 'user_deleted')
        metadata['authRemoved'] == true
            ? 'login removed'
            : 'login kept (blocked)',
    ];
    final when = _syncDate(entry['createdAt']);
    return [when, ...parts].join(' · ');
  }

  String _syncDate(Object? value) {
    final parsed = DateTime.tryParse(value?.toString() ?? '');
    return parsed == null ? 'never' : dateLabel(parsed);
  }

  bool _syncStale(Map<String, dynamic> shop) {
    final parsed =
        DateTime.tryParse(shop['snapshotUpdatedAt']?.toString() ?? '');
    if (parsed == null) return true;
    return DateTime.now().difference(parsed) > const Duration(days: 14);
  }

  String _createdLabel(Map<String, dynamic> user) {
    final parsed = DateTime.tryParse(user['createdAt']?.toString() ?? '');
    return parsed == null ? '' : ' · since ${dateLabel(parsed)}';
  }

  Widget _statCard(String label, String value) => ShopCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label.toUpperCase(),
              style: const TextStyle(
                  color: DukenyiColors.textSecondary,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.8)),
          const SizedBox(height: 4),
          Text(value,
              style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                  fontFeatures: [FontFeature.tabularFigures()])),
        ]),
      );

  Widget _errorBanner() {
    if (_error == null) return const SizedBox.shrink();
    return Column(children: [
      const SizedBox(height: 12),
      Text(_error!,
          textAlign: TextAlign.center,
          style: const TextStyle(color: DukenyiColors.error)),
      Center(
          child: TextButton(
              onPressed: _loading ? null : _load, child: const Text('Retry'))),
    ]);
  }

  Widget _userTile(Map<String, dynamic> u, {bool showMenu = true}) {
    final isSelf = u['userId'] == widget.session.userId;
    final isAdmin = u['role'] == 'admin';
    final suspended = u['status'] == 'suspended';
    return ShopCard(
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.person_outline),
        title: Text(((u['displayName'] as String?)?.trim().isNotEmpty == true
            ? u['displayName'] as String
            : u['email'] as String)),
        subtitle: Text(
            '${u['email']}\n${_capitalized(u['role'] as String)}${suspended ? ' · Suspended' : ''} · ${_shopShort(u['shopId'] as String)}${_createdLabel(u)}'),
        isThreeLine: true,
        trailing: isSelf
            ? const BadgeLabel('You', color: DukenyiColors.primary)
            : isAdmin
                ? const BadgeLabel('Admin', color: DukenyiColors.accent)
                : showMenu
                    ? PopupMenuButton<String>(
                        onSelected: (value) {
                          if (value == 'edit') _editUser(u);
                          if (value == 'suspend') _toggleSuspend(u);
                          if (value == 'delete') _confirmDelete(u);
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                              value: 'edit', child: Text('Edit name / role')),
                          PopupMenuItem(
                              value: 'suspend',
                              child: Text(suspended
                                  ? 'Reactivate access'
                                  : 'Suspend access')),
                          const PopupMenuItem(
                              value: 'delete', child: Text('Remove access')),
                        ],
                      )
                    : null,
      ),
    );
  }

  Widget _buildOverviewPage() {
    final textTheme = Theme.of(context).textTheme;
    final users = (_overview?['users'] as Map<String, dynamic>?) ?? const {};
    final recentUsers = (_overview?['recentUsers'] as List<dynamic>?)
            ?.cast<Map<String, dynamic>>() ??
        const <Map<String, dynamic>>[];
    return ListView(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
        children: [
          Text('Platform overview', style: textTheme.headlineSmall),
          const SizedBox(height: 4),
          Text(
              'Top-level view across all shops on Dukenyi. '
              'Shop sales data stays private to each shop.',
              style: textTheme.bodySmall),
          _errorBanner(),
          if (_overview != null) ...[
            const SizedBox(height: 16),
            Row(children: [
              Expanded(child: _statCard('Users', '${users['total'] ?? 0}')),
              const SizedBox(width: 12),
              Expanded(
                  child: _statCard('Shops', '${_overview!['shops'] ?? 0}')),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: _statCard('Owners', '${users['owner'] ?? 0}')),
              const SizedBox(width: 12),
              Expanded(
                  child: _statCard('Attendants', '${users['attendant'] ?? 0}')),
            ]),
            const SizedBox(height: 20),
            Text('Recent users', style: textTheme.titleMedium),
            const SizedBox(height: 8),
            if (recentUsers.isEmpty)
              const EmptyState('No users yet.')
            else
              for (final u in recentUsers) _userTile(u, showMenu: false),
            if (_syncHealth.isNotEmpty) ...[
              const SizedBox(height: 20),
              Text('Backup health', style: textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                  'Last cloud backup per shop — metadata only, never records. '
                  'Stale means no cloud snapshot in over 14 days.',
                  style: textTheme.bodySmall),
              const SizedBox(height: 8),
              for (final shop in _syncHealth)
                ShopCard(
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.cloud_outlined),
                    title: Text('${shop['ownerEmail'] ?? shop['shopId']}'),
                    subtitle: Text(
                        'Snapshot ${_syncDate(shop['snapshotUpdatedAt'])} · '
                        '${shop['versions'] ?? 0} versions · '
                        '${shop['eventsCurrentGeneration'] ?? 0} events'),
                    trailing: _syncStale(shop)
                        ? const BadgeLabel('Stale', color: DukenyiColors.error)
                        : const BadgeLabel('OK', color: DukenyiColors.primary),
                  ),
                ),
            ],
            if (_auditEntries.isNotEmpty) ...[
              const SizedBox(height: 20),
              Text('Security activity', style: textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                  'Account changes recorded by the server — creations, '
                  'password changes, suspensions and removals. Newest first.',
                  style: textTheme.bodySmall),
              const SizedBox(height: 8),
              for (final entry in _auditEntries)
                ShopCard(
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.shield_outlined),
                    title: Text(_auditLabel(entry['action'] as String?)),
                    subtitle: Text(_auditDetail(entry)),
                  ),
                ),
            ],
            // No shop-record sections: admins see platform details only.
          ],
        ]);
  }

  Widget _buildUsersPage() {
    final textTheme = Theme.of(context).textTheme;
    return ListView(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
        children: [
          Text('Users', style: textTheme.headlineSmall),
          const SizedBox(height: 4),
          Text('Everyone with a Dukenyi login, across all shops.',
              style: textTheme.bodySmall),
          _errorBanner(),
          const SizedBox(height: 16),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final f in [
              ('all', 'All'),
              ('owner', 'Owners'),
              ('attendant', 'Attendants'),
              ('admin', 'Admins'),
            ])
              ChoiceChip(
                label: Text(f.$2),
                selected: _roleFilter == f.$1,
                onSelected: (_) => setState(() => _roleFilter = f.$1),
              ),
          ]),
          const SizedBox(height: 12),
          SearchField(
              hint: 'Search name or email',
              onChanged: (value) => setState(() => _query = value)),
          const SizedBox(height: 8),
          if (_loading && _users.isEmpty)
            const Center(child: CircularProgressIndicator())
          else if (_filtered.isEmpty)
            const EmptyState('No users match.')
          else
            for (final u in _filtered) _userTile(u),
        ]);
  }

  Widget _buildOnboardPage() {
    final textTheme = Theme.of(context).textTheme;
    return ListView(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
        children: [
          Text('Onboard a new user', style: textTheme.headlineSmall),
          const SizedBox(height: 4),
          Text(
              'Owners get a fresh shop automatically. Attendants join an '
              'existing owner\'s shop.',
              style: textTheme.bodySmall),
          _errorBanner(),
          const SizedBox(height: 16),
          ShopCard(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SegmentedButton<UserRole>(
                    segments: const [
                      ButtonSegment(
                          value: UserRole.owner, label: Text('Owner')),
                      ButtonSegment(
                          value: UserRole.attendant, label: Text('Attendant')),
                    ],
                    selected: {_newRole},
                    onSelectionChanged: (selection) =>
                        setState(() => _newRole = selection.first),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _name,
                    enabled: !_busy,
                    keyboardType: TextInputType.name,
                    decoration: const InputDecoration(
                      labelText: 'Full name',
                      prefixIcon: Icon(Icons.person_outline),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _email,
                    enabled: !_busy,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Email',
                      prefixIcon: Icon(Icons.email_outlined),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _password,
                    enabled: !_busy,
                    obscureText: _obscure,
                    decoration: InputDecoration(
                      labelText: 'Temporary password',
                      helperText: 'At least 8 characters',
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixIcon: IconButton(
                        tooltip: _obscure ? 'Show password' : 'Hide password',
                        icon: Icon(
                            _obscure ? Icons.visibility : Icons.visibility_off),
                        onPressed: () => setState(() => _obscure = !_obscure),
                      ),
                    ),
                  ),
                  if (_newRole == UserRole.attendant) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: _selectedShopId,
                      decoration: const InputDecoration(
                        labelText: 'Owner shop',
                        prefixIcon: Icon(Icons.storefront_outlined),
                      ),
                      items: [
                        for (final o in _owners)
                          DropdownMenuItem(
                            value: o['shopId'] as String,
                            child: Text(
                              ((o['displayName'] as String?)
                                          ?.trim()
                                          .isNotEmpty ==
                                      true
                                  ? '${o['displayName']} · ${o['email']}'
                                  : '${o['email']}'),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (value) =>
                          setState(() => _selectedShopId = value),
                    ),
                  ],
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _busy ? null : _createUser,
                    icon: const Icon(Icons.person_add_outlined),
                    label: Text(_busy
                        ? 'Creating…'
                        : _newRole == UserRole.owner
                            ? 'Create owner account'
                            : 'Create attendant account'),
                  ),
                ]),
          ),
        ]);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Dukenyi Admin',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
            Text(widget.session.email, style: const TextStyle(fontSize: 12)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : _load,
          ),
          IconButton(
            tooltip: 'Account',
            icon: const Icon(Icons.account_circle_outlined),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => AccountScreen(
                      session: widget.session,
                      role: UserRole.admin,
                      onSignOut: widget.onSignOut,
                    ))),
          ),
        ],
      ),
      body: _loading && _overview == null
          ? const Center(child: CircularProgressIndicator())
          : IndexedStack(
              index: _page,
              children: [
                _buildOverviewPage(),
                _buildUsersPage(),
                _buildOnboardPage(),
              ],
            ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _page,
        onDestinationSelected: (index) => setState(() => _page = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            selectedIcon: Icon(Icons.dashboard),
            label: 'Overview',
          ),
          NavigationDestination(
            icon: Icon(Icons.people_outline),
            selectedIcon: Icon(Icons.people),
            label: 'Users',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_add_outlined),
            selectedIcon: Icon(Icons.person_add),
            label: 'Onboard',
          ),
        ],
      ),
    );
  }
}

class _EditUserDialog extends StatefulWidget {
  final Map<String, dynamic> user;
  const _EditUserDialog({required this.user});

  @override
  State<_EditUserDialog> createState() => _EditUserDialogState();
}

class _EditUserDialogState extends State<_EditUserDialog> {
  late final TextEditingController _name = TextEditingController(
      text: (widget.user['displayName'] as String?) ?? '');
  late UserRole _role =
      widget.user['role'] == 'attendant' ? UserRole.attendant : UserRole.owner;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Edit user'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(widget.user['email'] as String,
            style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 12),
        TextField(
          controller: _name,
          decoration: const InputDecoration(labelText: 'Full name'),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<UserRole>(
          initialValue: _role,
          decoration: const InputDecoration(labelText: 'Role'),
          items: const [
            DropdownMenuItem(value: UserRole.owner, child: Text('Owner')),
            DropdownMenuItem(
                value: UserRole.attendant, child: Text('Attendant')),
          ],
          onChanged: (value) {
            if (value != null) setState(() => _role = value);
          },
        ),
      ]),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        FilledButton(
          onPressed: _name.text.trim().isEmpty
              ? null
              : () => Navigator.pop(context, <String, String>{
                    'displayName': _name.text.trim(),
                    'role': _role.name,
                  }),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
