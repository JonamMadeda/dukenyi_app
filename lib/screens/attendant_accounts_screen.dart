import 'package:material_ui/material_ui.dart';

import '../neon/neon_api.dart';
import '../theme/dukenyicolors.dart';
import '../widgets/common.dart';

/// Owner-only management of attendant logins for this shop.
/// Attendants cannot sign up themselves: the owner creates the account
/// here (via the Function API, which verifies the owner's role), then
/// shares the email + temporary password with the attendant, who signs
/// in through the Attendant side of the login screen.
class AttendantAccountsScreen extends StatefulWidget {
  final NeonApi api;
  const AttendantAccountsScreen({super.key, required this.api});

  @override
  State<AttendantAccountsScreen> createState() =>
      _AttendantAccountsScreenState();
}

class _AttendantAccountsScreenState extends State<AttendantAccountsScreen> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();

  List<Map<String, dynamic>> _attendants = const [];
  bool _loading = true;
  bool _busy = false;
  String? _error;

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
      if (error.message.contains('owner_only')) {
        return 'Only the shop owner can manage attendant accounts.';
      }
      if (error.message.contains('attendant_not_found')) {
        return 'That attendant no longer exists in this shop.';
      }
      if (error.message.contains('email_taken')) {
        return 'That email already belongs to another account.';
      }
      if (error.message.contains('auth_admin_not_configured')) {
        return 'Email and password changes are not available until the '
            'auth service account is configured on the server. Name and '
            'status changes still work.';
      }
      if (error.message.contains('auth_update_failed')) {
        return 'Neon Auth did not accept that change. Nothing was '
            'updated — check the details and try again.';
      }
      if (error.message.contains('could_not_create_account')) {
        return 'That email already has an account.';
      }
      if (error.message.contains('weak_password')) {
        return 'Password must be at least 8 characters.';
      }
      if (error.isTransient) {
        return 'Could not reach Neon just now (it may be waking up). '
            'Check your connection and try again.';
      }
      return 'Request failed (${error.statusCode}). Please try again.';
    }
    return 'Could not reach Neon. Check your connection.';
  }

  Future<void> _editAttendant(Map<String, dynamic> attendant) async {
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (_) => _EditAttendantDialog(attendant: attendant),
    );
    if (result == null || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final token = await widget.api.fetchToken();
      await widget.api.updateAttendant(
        token,
        attendant['userId'] as String,
        displayName: result['displayName'],
        email: result['email'],
        password: result['password'],
        status: result['status'],
      );
      if (!mounted) return;
      showSuccess(context, 'Attendant updated.');
      await _load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final token = await widget.api.fetchToken();
      final list = await widget.api.listAttendants(token);
      if (!mounted) return;
      setState(() => _attendants = list);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _create() async {
    if (_busy) return;
    final name = _name.text.trim();
    final email = _email.text.trim();
    final password = _password.text;
    if (name.isEmpty || !email.contains('@')) {
      setState(() => _error = 'Enter the attendant\'s name and a valid email.');
      return;
    }
    if (password.length < 8) {
      setState(() => _error = 'Give the attendant a temporary password of at '
          'least 8 characters. They can sign in with it right away.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final token = await widget.api.fetchToken();
      await widget.api.createAttendant(token, name, email, password);
      _name.clear();
      _email.clear();
      _password.clear();
      if (!mounted) return;
      showSuccess(context, 'Attendant account created for $email.');
      await _load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Attendant accounts')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const Text(
            'Attendants sign in with the email and temporary password you '
            'create here. They cannot create their own accounts, and they '
            'will be asked to set their own password at first sign-in.'),
        const SizedBox(height: 16),
        ShopCard(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('New attendant', style: textTheme.titleMedium),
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
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Temporary password',
                prefixIcon: Icon(Icons.lock_outline),
                helperText: 'At least 8 characters',
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _busy ? null : _create,
              icon: const Icon(Icons.person_add_outlined),
              label: Text(_busy ? 'Creating…' : 'Create attendant'),
            ),
          ]),
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: DukenyiColors.error)),
        ],
        const SizedBox(height: 20),
        Text('Attendants in this shop', style: textTheme.titleMedium),
        const SizedBox(height: 8),
        if (_loading)
          const Center(child: CircularProgressIndicator())
        else if (_attendants.isEmpty)
          const EmptyState('No attendant accounts yet.')
        else
          for (final a in _attendants)
            ShopCard(
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.person_outline),
                title: Text((a['displayName'] as String?) ?? 'Attendant'),
                subtitle: Text(a['status'] == 'suspended'
                    ? '${a['email'] ?? ''} · Suspended'
                    : a['email'] as String? ?? ''),
                trailing: IconButton(
                  tooltip: 'Edit attendant',
                  onPressed: _busy ? null : () => _editAttendant(a),
                  icon: const Icon(Icons.edit_outlined),
                ),
              ),
            ),
      ]),
    );
  }
}

/// Owner edit form for one attendant. Leave the password blank to keep
/// the current one; changing email or password updates the Neon Auth
/// login server-side (the new password is hashed by Neon Auth, never
/// stored by the Function).
class _EditAttendantDialog extends StatefulWidget {
  final Map<String, dynamic> attendant;
  const _EditAttendantDialog({required this.attendant});

  @override
  State<_EditAttendantDialog> createState() => _EditAttendantDialogState();
}

class _EditAttendantDialogState extends State<_EditAttendantDialog> {
  late final TextEditingController _name = TextEditingController(
      text: (widget.attendant['displayName'] as String?) ?? '');
  late final TextEditingController _email =
      TextEditingController(text: (widget.attendant['email'] as String?) ?? '');
  final _password = TextEditingController();
  late String _status =
      widget.attendant['status'] == 'suspended' ? 'suspended' : 'active';
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    final email = _email.text.trim();
    final password = _password.text;
    if (name.isEmpty || !email.contains('@')) {
      setState(() => _error = 'Enter a name and a valid email.');
      return;
    }
    if (password.isNotEmpty && password.length < 8) {
      setState(() => _error = 'New password must be at least 8 characters, '
          'or leave it blank to keep the current one.');
      return;
    }
    Navigator.pop(context, <String, String>{
      'displayName': name,
      'email': email,
      'password': password,
      'status': _status,
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Edit attendant'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: _name,
              keyboardType: TextInputType.name,
              decoration: const InputDecoration(
                labelText: 'Full name',
                prefixIcon: Icon(Icons.person_outline),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: 'Email (sign-in)',
                prefixIcon: Icon(Icons.email_outlined),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _password,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'New password (blank = unchanged)',
                prefixIcon: Icon(Icons.lock_outline),
                helperText:
                    'At least 8 characters; the attendant must change it at next sign-in',
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _status,
              decoration: const InputDecoration(
                labelText: 'Status',
                prefixIcon: Icon(Icons.badge_outlined),
              ),
              items: const [
                DropdownMenuItem(value: 'active', child: Text('Active')),
                DropdownMenuItem(value: 'suspended', child: Text('Suspended')),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _status = value);
              },
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(color: DukenyiColors.error)),
            ],
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(onPressed: _save, child: const Text('Save')),
        ],
      );
}
