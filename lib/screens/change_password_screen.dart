import 'package:material_ui/material_ui.dart';

import '../neon/neon_api.dart';
import '../theme/dukenyicolors.dart';

/// Set/change the signed-in user's own password (server-verified via
/// `POST /profile/change-password`).
///
/// When [forced] is set -- the account was created with a temporary
/// password shared out-of-band -- this gates entry to the app: pushed
/// from AuthScreen it pops `true` on success, and as a restored-session
/// gate (ShopBootstrap) [onChanged] fires instead of popping. A forced
/// user can abandon via [onSignOut] where provided.
class ChangePasswordScreen extends StatefulWidget {
  final NeonApi api;
  final bool forced;
  final VoidCallback? onChanged;
  final VoidCallback? onSignOut;
  const ChangePasswordScreen({
    super.key,
    required this.api,
    this.forced = false,
    this.onChanged,
    this.onSignOut,
  });

  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen> {
  final _current = TextEditingController();
  final _new = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _new.dispose();
    _confirm.dispose();
    super.dispose();
  }

  String _friendlyError(NeonApiException e) {
    if (e.message.contains('invalid_current_password')) {
      return 'Your current password is incorrect.';
    }
    if (e.message.contains('weak_password')) {
      return 'The new password must be at least 8 characters.';
    }
    if (e.statusCode == 429 || e.message.contains('rate_limited')) {
      return 'Too many attempts. Wait a few minutes and try again.';
    }
    if (e.message.contains('password_change_unavailable')) {
      return 'Password changes are not available on the server right '
          'now. Ask your shop owner or Dukenyi support to reset it.';
    }
    if (e.isTransient) {
      return 'Could not reach Neon just now. Check your connection and '
          'try again.';
    }
    return 'Password change failed (${e.statusCode}). Please try again.';
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (_current.text.isEmpty) {
      setState(() => _error = 'Enter your current password.');
      return;
    }
    if (_new.text.length < 8) {
      setState(() => _error = 'New password must be at least 8 characters.');
      return;
    }
    if (_new.text != _confirm.text) {
      setState(() => _error = 'The two new passwords do not match.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final token = await widget.api.fetchToken();
      await widget.api.changePassword(token, _current.text, _new.text);
      if (!mounted) return;
      if (widget.onChanged != null) {
        widget.onChanged!();
      } else {
        Navigator.of(context).pop(true);
      }
    } on NeonApiException catch (e) {
      if (mounted) setState(() => _error = _friendlyError(e));
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            'Could not reach Neon just now. Check your connection and try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title:
            Text(widget.forced ? 'Set your own password' : 'Change password'),
        automaticallyImplyLeading: widget.onChanged == null,
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.forced) ...[
                  const Icon(Icons.lock_outline,
                      size: 48, color: DukenyiColors.primary),
                  const SizedBox(height: 12),
                  Text(
                    'You signed in with a temporary password created for '
                    'you. Choose your own password to continue -- the '
                    'temporary one will stop working.',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 24),
                ],
                _field(_current, 'Current (temporary) password'),
                const SizedBox(height: 12),
                _field(_new, 'New password', helper: 'At least 8 characters'),
                const SizedBox(height: 12),
                _field(_confirm, 'Confirm new password', onSubmitted: _submit),
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: DukenyiColors.error),
                  ),
                ],
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _busy ? null : _submit,
                  child: _busy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : const Text('Save new password'),
                ),
                if (widget.forced && widget.onSignOut != null) ...[
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: _busy ? null : widget.onSignOut,
                    child: const Text('Sign out instead'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _field(TextEditingController controller, String label,
      {String? helper, VoidCallback? onSubmitted}) {
    return TextField(
      controller: controller,
      enabled: !_busy,
      obscureText: _obscure,
      keyboardType: TextInputType.visiblePassword,
      decoration: InputDecoration(
        labelText: label,
        helperText: helper,
        prefixIcon: const Icon(Icons.lock_outline),
        suffixIcon: IconButton(
          tooltip: _obscure ? 'Show password' : 'Hide password',
          icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
          onPressed: () => setState(() => _obscure = !_obscure),
        ),
      ),
      onSubmitted: (_) => onSubmitted?.call(),
    );
  }
}
