import 'package:material_ui/material_ui.dart';

import '../models/userrole.dart';
import '../neon/neon_api.dart';
import '../neon/neon_session_store.dart';
import '../theme/dukenyicolors.dart';
import 'change_password_screen.dart';

enum _Identity { owner, attendant }

/// Full login gate backed by Neon Auth + the Function API.
///
/// Sign-in only, for every role: there is no self sign-up in the app.
/// Owner accounts are created by the platform admin (admin dashboard,
/// enforced server-side on `POST /admin/users` and
/// `POST /auth/register-owner`); attendant accounts are created by
/// their shop owner (Menu > Shop tools > Attendant accounts).
/// On success the resolved [NeonSession] (with its role) is handed to
/// [onAuthenticated], which routes to the owner or attendant UI.
class AuthScreen extends StatefulWidget {
  final NeonApi api;
  final ValueChanged<NeonSession> onAuthenticated;
  const AuthScreen(
      {super.key, required this.api, required this.onAuthenticated});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();

  _Identity identity = _Identity.owner;
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  String? _validate() {
    final email = _email.text.trim();
    if (!email.contains('@')) return 'Enter a valid email address.';
    if (_password.text.isEmpty) return 'Enter your password.';
    return null;
  }

  String _friendlyError(NeonApiException e) {
    if (e.isTransient) {
      return 'Could not reach Neon just now — it may be waking up after '
          'being idle. Check your connection and tap sign-in again; '
          'you do not need to restart the app.';
    }
    if (e.message.contains('owner_not_permitted') ||
        e.message.contains('admin_only')) {
      return 'Owner accounts are created by a Dukenyi administrator. '
          'Ask support to create your owner login.';
    }
    if (e.message.contains('account_suspended')) {
      return 'This account has been suspended. Contact your shop owner '
          'or Dukenyi support.';
    }
    if (e.message.contains('no_profile')) {
      return 'This account is not linked to a shop yet. '
          'Ask the shop owner to create your attendant account.';
    }
    if (e.statusCode == 401) return 'Invalid email or password.';
    if (e.statusCode == 403) return 'This account does not have access.';
    return 'Sign-in failed (${e.statusCode}). Please try again.';
  }

  Future<void> _submit() async {
    if (_busy) return;
    final validationError = _validate();
    if (validationError != null) {
      setState(() => _error = validationError);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final email = _email.text.trim();
    final password = _password.text;
    try {
      // signIn drops any previous identity's cookie first and again on
      // failure, and token/profile retry transient cold-start failures,
      // so switching roles after a failed attempt works in place.
      await widget.api.signIn(email, password);
      final token = await widget.api.fetchToken();
      final profile = await widget.api.getProfile(token);
      var session = NeonSession.fromProfile(profile);
      final roleMatches = identity == _Identity.owner
          ? session.role == UserRole.owner || session.role == UserRole.admin
          : session.role == UserRole.attendant;
      if (!roleMatches) {
        // Signed in with the other identity's credentials: end that
        // session immediately so no stale cookie/profile survives for
        // the next attempt.
        await widget.api.signOut();
        if (!mounted) return;
        setState(() => _error = identity == _Identity.owner
            ? 'That is an attendant account. Switch to Attendant above '
                'to sign in with it.'
            : 'That is not an attendant account. Switch to Owner above '
                'to sign in with it.');
        return;
      }
      if (session.mustChangePassword) {
        // Temporary-password account: rotate before entering the app.
        // Abandoning the change ends the just-started session.
        if (!mounted) return;
        final changed = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => ChangePasswordScreen(api: widget.api, forced: true),
          ),
        );
        if (!mounted) return;
        if (changed != true) {
          await widget.api.signOut();
          setState(() =>
              _error = 'Set your own password to finish signing in, or sign in '
                  'again when you are ready.');
          return;
        }
        final refreshedToken = await widget.api.fetchToken();
        session = NeonSession.fromProfile(
            await widget.api.getProfile(refreshedToken));
      }
      await NeonSessionStore.save(api: widget.api, session: session);
      if (!mounted) return;
      widget.onAuthenticated(session);
    } on NeonApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = _friendlyError(e));
    } catch (_) {
      if (!mounted) return;
      setState(() =>
          _error = 'Could not reach Neon just now — it may be waking up after '
              'being idle. Check your connection and tap sign-in again; '
              'you do not need to restart the app.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(
    TextEditingController controller, {
    required String label,
    bool password = false,
    TextInputType? keyboardType,
    TextInputAction? inputAction,
    void Function()? onSubmitted,
  }) {
    return TextField(
      controller: controller,
      enabled: !_busy,
      obscureText: password && _obscure,
      keyboardType: keyboardType,
      textInputAction: inputAction,
      onSubmitted: (_) => onSubmitted?.call(),
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(password ? Icons.lock_outline : Icons.email_outlined),
        suffixIcon: password
            ? IconButton(
                tooltip: _obscure ? 'Show password' : 'Hide password',
                icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                onPressed: () => setState(() => _obscure = !_obscure),
              )
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.storefront,
                      size: 48, color: DukenyiColors.primary),
                  const SizedBox(height: 12),
                  Text('Dukenyi',
                      textAlign: TextAlign.center,
                      style: textTheme.headlineSmall),
                  const SizedBox(height: 4),
                  Text(
                    identity == _Identity.owner
                        ? 'Sign in to manage your shop'
                        : 'Sign in to record sales and restocks',
                    textAlign: TextAlign.center,
                    style: textTheme.bodySmall,
                  ),
                  const SizedBox(height: 24),
                  SegmentedButton<_Identity>(
                    segments: const [
                      ButtonSegment(
                          value: _Identity.owner, label: Text('Owner')),
                      ButtonSegment(
                          value: _Identity.attendant, label: Text('Attendant')),
                    ],
                    selected: {identity},
                    onSelectionChanged: (selection) => setState(() {
                      identity = selection.first;
                      _error = null;
                    }),
                  ),
                  const SizedBox(height: 20),
                  _field(_email,
                      label: 'Email',
                      keyboardType: TextInputType.emailAddress,
                      inputAction: TextInputAction.next),
                  const SizedBox(height: 12),
                  _field(_password,
                      label: 'Password',
                      password: true,
                      inputAction: TextInputAction.done,
                      onSubmitted: _busy ? null : _submit),
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    Text(_error!,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: DukenyiColors.error)),
                  ],
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: _busy
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            // White: the default indicator colour is the
                            // scheme primary, i.e. brown on this brown
                            // button and therefore invisible.
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : Text(identity == _Identity.owner
                            ? 'Sign in as owner'
                            : 'Sign in as attendant'),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    identity == _Identity.attendant
                        ? 'Attendant accounts are created by your '
                            'shop owner. Use the login they gave you.'
                        : 'Owner accounts are created by a Dukenyi '
                            'administrator — there is no owner sign-up. '
                            'Ask support if you need an owner login.',
                    textAlign: TextAlign.center,
                    style: textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
