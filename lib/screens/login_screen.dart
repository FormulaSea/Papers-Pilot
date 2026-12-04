import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../widgets/atmosphere.dart';
import '../widgets/common.dart';
import '../widgets/icons.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  String mode = 'login'; // login | register
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _pass2 = TextEditingController();
  final _name = TextEditingController();
  final _invite = TextEditingController();
  bool busy = false;
  String? error;

  @override
  void dispose() {
    _user.dispose();
    _pass.dispose();
    _pass2.dispose();
    _name.dispose();
    _invite.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final s = context.read<AppState>();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final username = _user.text.trim();
      final password = _pass.text;
      if (username.isEmpty || password.isEmpty) throw ApiException(0, 'Enter your username and password.');
      if (mode == 'register') {
        if (_invite.text.trim().isEmpty) throw ApiException(0, 'Please enter your invite code.');
        if (password.length < 8) throw ApiException(0, 'Use at least 8 characters for your password.');
        if (password != _pass2.text) throw ApiException(0, 'Passwords do not match.');
        await s.signIn('register', {
          'invite_code': _invite.text.trim().toUpperCase(),
          'username': username,
          'password': password,
          'display_name': _name.text.trim(),
        });
      } else {
        await s.signIn('login', {'username': username, 'password': password});
      }
    } on ApiException catch (e) {
      setState(() => error = e.message);
    } catch (e) {
      setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final serverWaking = context.select<AppState, bool>((s) => s.serverWaking);
    final reg = mode == 'register';
    return Scaffold(
      body: AtmosphericBackdrop(
        child: SafeArea(
          child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: AutofillGroup(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    BrandMark(size: 44, tile: c.primary, plane: c.onPrimary, fold: c.brandFold),
                    const SizedBox(width: 12),
                    Text.rich(TextSpan(children: [
                      TextSpan(text: 'Paper', style: PPType.display(context, size: 26, weight: FontWeight.w600)),
                      TextSpan(text: 'Pilot', style: PPType.display(context, size: 26, weight: FontWeight.w600, color: c.accent)),
                    ])),
                  ]),
                  const SizedBox(height: 36),
                  Text(reg ? 'Create your account' : 'Welcome back', style: PPType.display(context, size: 34)),
                  const SizedBox(height: 6),
                  Text(reg ? 'You need an invite code from your school.' : 'Sign in to keep studying.',
                      style: PPType.body(context, color: c.muted)),
                  const SizedBox(height: 28),
                  if (reg) ...[
                    TextField(controller: _invite, textCapitalization: TextCapitalization.characters, decoration: ppInput(context, label: 'Invite code')),
                    const SizedBox(height: 12),
                    TextField(controller: _name, autofillHints: const [AutofillHints.name], decoration: ppInput(context, label: 'Display name')),
                    const SizedBox(height: 12),
                  ],
                  TextField(
                    controller: _user,
                    autofillHints: const [AutofillHints.username],
                    autocorrect: false,
                    decoration: ppInput(context, label: 'Username'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _pass,
                    obscureText: true,
                    autofillHints: [reg ? AutofillHints.newPassword : AutofillHints.password],
                    decoration: ppInput(context, label: 'Password', hint: reg ? 'At least 8 characters' : null),
                    onSubmitted: (_) => reg ? null : _submit(),
                  ),
                  if (reg) ...[
                    const SizedBox(height: 12),
                    TextField(controller: _pass2, obscureText: true, decoration: ppInput(context, label: 'Confirm password')),
                  ],
                  if (error != null) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: c.badSoft, borderRadius: BorderRadius.circular(10)),
                      child: Text(error!, style: PPType.body(context, size: 14, color: c.bad)),
                    ),
                  ],
                  const SizedBox(height: 20),
                  PPButton(reg ? 'Create account' : 'Sign in', kind: BtnKind.primary, expand: true, height: 42, busy: busy, onPressed: _submit),
                  const SizedBox(height: 10),
                  PPButton(reg ? 'I already have an account' : 'I have an invite code',
                      kind: BtnKind.ghost, expand: true, onPressed: () => setState(() {
                            mode = reg ? 'login' : 'register';
                            error = null;
                          })),
                  if (busy && serverWaking) ...[
                    const SizedBox(height: 16),
                    Row(children: [
                      SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: c.accent)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text('Waking up the server — this can take up to a minute the first time.',
                            style: PPType.body(context, size: 13, color: c.muted)),
                      ),
                    ]),
                  ],
                ]),
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }
}
