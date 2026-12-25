import 'package:material_ui/material_ui.dart';

import '../neon/neon_api.dart';
import '../neon/neon_session_store.dart';
import '../theme/dukenyicolors.dart';

enum _Identity { owner, attendant }

enum _OwnerTab { signIn, signUp }

/// Full login / owner sign-up gate backed by Neon Auth + the Function API.
///
/// - Owners sign in, or create an account (server-side allowlisted during
///   development; see `POST /auth/register-owner` in `src/index.ts`).
/// - Attendants only sign in -- their accounts are created by an owner
///   (Menu > Shop tools > Attendant accounts), never self sign-up.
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
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();

  _Identity identity = _Identity.owner;
  _OwnerTab ownerTab = _OwnerTab.signIn;
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  bool get _isSignUp =>
      identity == _Identity.owner && ownerTab == _OwnerTab.signUp;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  String? _validate() {
    final email = _email.text.trim();
    if (!email.contains('@')) return 'Enter a valid email address.';
    if (_password.text.isEmpty) return 'Enter your password.';
    if (_isSignUp) {
      if (_name.text.trim().isEmpty) return 'Enter your full name.';
      if (_password.text.length < 8) {
        return 'Password must be at least 8 characters.';
      }
      if (_confirm.text != _password.text) {
        return 'Passwords do not match.';
      }
    }
    return null;
  }

  String _friendlyError(NeonApiException e) {
    if (e.message.contains('owner_not_permitted')) {
      return 'This email is not permitted to create an owner account '
          'during development. Ask the developer to allowlist it.';
    }
    if (e.message.contains('account_suspended')) {
      return 'This account has been suspended. Contact your shop owner '
          'or Dukenyi support.';
    }
    if (e.message.contains('no_profile')) {
      return 'This account is not linked to a shop yet. '
          'Ask the shop owner to create your attendant account.';
    }
    if (e.message.contains('could_not_create_account')) {
      return 'Could not create that account. The email may already be '
          'registered -- try signing in.';
    }
    if (e.message.contains('weak_password')) {
      return 'Password must be at least 8 characters.';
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
      if (_isSignUp) {
        await widget.api.registerOwner(_name.text.trim(), email, password);
      }
      await widget.api.signIn(email, password);
      final token = await widget.api.fetchToken();
      final profile = await widget.api.getProfile(token);
      final session = NeonSession.fromProfile(profile);
      await NeonSessionStore.save(api: widget.api, session: session);
      if (!mounted) return;
      widget.onAuthenticated(session);
    } on NeonApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = _friendlyError(e));
    } catch (_) {
      if (!mounted) return;
      setState(() => _error =
          'Could not reach Neon Auth. Check your connection and try again.');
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
        prefixIcon: Icon(password
            ? Icons.lock_outline
            : label == 'Full name'
                ? Icons.person_outline
                : Icons.email_outlined),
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
                  if (identity == _Identity.owner) ...[
                    const SizedBox(height: 12),
                    SegmentedButton<_OwnerTab>(
                      segments: const [
                        ButtonSegment(
                            value: _OwnerTab.signIn, label: Text('Sign in')),
                        ButtonSegment(
                            value: _OwnerTab.signUp,
                            label: Text('Create account')),
                      ],
                      selected: {ownerTab},
                      onSelectionChanged: (selection) => setState(() {
                        ownerTab = selection.first;
                        _error = null;
                      }),
                    ),
                  ],
                  const SizedBox(height: 20),
                  if (_isSignUp) ...[
                    _field(_name,
                        label: 'Full name',
                        keyboardType: TextInputType.name,
                        inputAction: TextInputAction.next),
                    const SizedBox(height: 12),
                  ],
                  _field(_email,
                      label: 'Email',
                      keyboardType: TextInputType.emailAddress,
                      inputAction: TextInputAction.next),
                  const SizedBox(height: 12),
                  _field(_password,
                      label: 'Password',
                      password: true,
                      inputAction: _isSignUp
                          ? TextInputAction.next
                          : TextInputAction.done,
                      onSubmitted: _busy ? null : _submit),
                  if (_isSignUp) ...[
                    const SizedBox(height: 12),
                    _field(_confirm,
                        label: 'Confirm password',
                        password: true,
                        inputAction: TextInputAction.done,
                        onSubmitted: _busy ? null : _submit),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    Text(_error!,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: DukenyiColors.error)),
                  ],
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(52)),
                    child: _busy
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            // White: the default indicator colour is the
                            // scheme primary, i.e. brown on this brown
                            // button and therefore invisible.
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : Text(_isSignUp
                            ? 'Create owner account'
                            : identity == _Identity.owner
                                ? 'Sign in as owner'
                                : 'Sign in as attendant'),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    _isSignUp
                        ? 'Owner sign-up is limited to permitted '
                            'development accounts.'
                        : identity == _Identity.attendant
                            ? 'Attendant accounts are created by your '
                                'shop owner. Use the login they gave you.'
                            : 'Shop owners can open Menu > Shop tools '
                                'to create attendant accounts.',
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
