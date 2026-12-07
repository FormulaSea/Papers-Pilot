import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/zk_crypto.dart';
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
      if (mounted) setState(() => error = e.message);
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _openRecoverySheet() async {
    final uCtl = TextEditingController(text: _user.text.trim());
    final rkCtl = TextEditingController();
    final pwCtl = TextEditingController();
    String? err;
    var saving = false;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
        final c = PPColors.of(ctx);
        return Padding(
          padding: EdgeInsets.fromLTRB(20, 4, 20, MediaQuery.viewInsetsOf(ctx).bottom + 24),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Reset password', style: PPType.display(ctx, size: 20, weight: FontWeight.w600)),
              const SizedBox(height: 6),
              Text(
                'Enter your recovery key to set a new password and keep your saved notes.',
                style: PPType.body(ctx, size: 13, color: c.muted, height: 1.4),
              ),
              const SizedBox(height: 14),
              TextField(controller: uCtl, decoration: ppInput(ctx, label: 'Username')),
              const SizedBox(height: 10),
              TextField(
                controller: rkCtl,
                maxLines: 2,
                decoration: ppInput(ctx, label: 'Recovery key', hint: 'XXXX-XXXX-XXXX-…'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: pwCtl,
                obscureText: true,
                decoration: ppInput(ctx, label: 'New password', hint: '8+ characters'),
              ),
              if (err != null) ...[
                const SizedBox(height: 10),
                Text(err!, style: PPType.body(ctx, size: 13, color: c.bad)),
              ],
              const SizedBox(height: 16),
              PPButton(
                'Reset password',
                kind: BtnKind.primary,
                expand: true,
                height: 40,
                busy: saving,
                onPressed: () async {
                  setSt(() {
                    saving = true;
                    err = null;
                  });
                  try {
                    await ZkVaultSession.instance.resetPasswordWithRecoveryKey(
                      api: context.read<AppState>().api,
                      username: uCtl.text.trim(),
                      recoveryKey: rkCtl.text.trim(),
                      newPassword: pwCtl.text,
                    );
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (mounted) {
                      _user.text = uCtl.text.trim();
                      _pass.text = pwCtl.text;
                      toast(context, 'Password updated. Tap Sign in.');
                    }
                  } on ApiException catch (e) {
                    if (ctx.mounted) setSt(() => err = e.message);
                  } catch (e) {
                    if (ctx.mounted) setSt(() => err = '$e');
                  } finally {
                    if (ctx.mounted) setSt(() => saving = false);
                  }
                },
              ),
            ]),
          ),
        );
      }),
    );
    uCtl.dispose();
    rkCtl.dispose();
    pwCtl.dispose();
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
                  const SizedBox(height: 28),
                  if (!reg) ...[
                    MonoLabel('IB Diploma · past papers, notes and progress', color: c.accent),
                    const SizedBox(height: 8),
                    Text('Every past paper, sorted by the topic you\'re stuck on.',
                        style: PPType.display(context, size: 22, weight: FontWeight.w600)),
                    const SizedBox(height: 28),
                  ],
                  Text(reg ? 'Join PaperPilot' : 'Sign in', style: PPType.display(context, size: 30)),
                  const SizedBox(height: 6),
                  Text(
                    reg ? 'Join your class with the invite code from your teacher.' : 'Welcome back. Sign in to pick up where you left off.',
                    style: PPType.body(context, size: 15, color: c.muted, height: 1.4),
                  ),
                  const SizedBox(height: 22),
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
                  PPButton(reg ? 'Join PaperPilot' : 'Sign in', kind: BtnKind.primary, expand: true, height: 48, busy: busy, onPressed: _submit),
                  const SizedBox(height: 10),
                  PPButton(reg ? 'I already have an account' : 'I have an invite code',
                      kind: BtnKind.ghost, expand: true, onPressed: () => setState(() {
                            mode = reg ? 'login' : 'register';
                            error = null;
                          })),
                  if (!reg) ...[
                    const SizedBox(height: 4),
                    PPButton(
                      'Forgot password?',
                      kind: BtnKind.ghost,
                      expand: true,
                      height: 44,
                      onPressed: _openRecoverySheet,
                    ),
                  ],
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
