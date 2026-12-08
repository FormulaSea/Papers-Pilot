import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/zk_crypto.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../widgets/brand_details.dart';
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
    final wide = MediaQuery.sizeOf(context).width >= 860;

    // Boarding pass, like the website: the pass on top (or left), the check-in stub with the form.
    final pass = Padding(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: MonoLabel('Boarding pass · IB Diploma', color: c.accent)),
          Text('PP 2027', style: PPType.mono(context, size: 11, color: c.muted)),
        ]),
        const SizedBox(height: 16),
        const RouteArc(from: 'STUCK', fromSub: 'the topic you keep missing', to: 'SURE', toSub: 'a 7 on exam day'),
        const SizedBox(height: 18),
        Text('Every past paper, sorted by the topic you\'re stuck on.', style: PPType.display(context, size: wide ? 26 : 21, weight: FontWeight.w600)),
        if (wide || !reg) ...[
          const SizedBox(height: 8),
          Text('Practise real IB questions, read notes that remember your page, and see which topics are slipping before the exam does.',
              style: PPType.body(context, size: 14, color: c.ink2, height: 1.45)),
        ],
        const SizedBox(height: 16),
        _fields(context, c),
        const SizedBox(height: 16),
        const Barcode(height: 30),
      ]),
    );

    final stub = Padding(
      padding: const EdgeInsets.fromLTRB(22, 8, 22, 22),
      child: AutofillGroup(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Text('CHECK-IN', style: PPType.mono(context, size: 11, color: c.muted)),
            const Spacer(),
            Text('SEAT 7A', style: PPType.mono(context, size: 11, color: c.muted)),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            BrandMark(size: 40, tile: c.primary, plane: c.onPrimary, fold: c.brandFold),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text.rich(TextSpan(children: [
                  TextSpan(text: 'Paper', style: PPType.display(context, size: 24, weight: FontWeight.w600)),
                  TextSpan(text: 'Pilot', style: PPType.display(context, size: 24, weight: FontWeight.w600, color: c.accent)),
                ])),
                Text(reg ? 'Join your class with the invite code from your teacher.' : 'Welcome back. Sign in to pick up where you left off.',
                    style: PPType.body(context, size: 13, color: c.muted, height: 1.35)),
              ]),
            ),
          ]),
          const SizedBox(height: 16),
          WideSegmented<String>(
            options: const [('login', 'Sign in'), ('register', 'Join with invite')],
            value: mode,
            onChanged: (v) => setState(() {
              mode = v;
              error = null;
            }),
          ),
          const SizedBox(height: 16),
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
          const SizedBox(height: 18),
          PPButton(reg ? 'Join PaperPilot' : 'Sign in', kind: BtnKind.primary, expand: true, height: 48, busy: busy, onPressed: _submit),
          if (!reg) ...[
            const SizedBox(height: 4),
            PPButton('Forgot password?', kind: BtnKind.ghost, expand: true, height: 44, onPressed: _openRecoverySheet),
          ],
          if (busy && serverWaking) ...[
            const SizedBox(height: 14),
            Row(children: [
              SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: c.accent)),
              const SizedBox(width: 10),
              Expanded(
                child: Text('Waking up the server. This can take up to a minute the first time.',
                    style: PPType.body(context, size: 13, color: c.muted)),
              ),
            ]),
          ],
        ]),
      ),
    );

    final card = Container(
      decoration: BoxDecoration(
        color: c.paper,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: c.line),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: c.dark ? 0.4 : 0.08), blurRadius: 30, offset: const Offset(0, 12))],
      ),
      child: wide
          ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(flex: 6, child: pass),
              Expanded(
                flex: 5,
                child: Stack(children: [
                  Padding(padding: const EdgeInsets.only(left: 14, top: 12), child: stub),
                  Positioned(left: 0, top: 0, bottom: 0, child: Perforation(notch: c.bg, vertical: true)),
                ]),
              ),
            ])
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [pass, Perforation(notch: c.bg), stub]),
    );

    return Scaffold(
      backgroundColor: c.bg,
      body: NavChartBackground(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.symmetric(horizontal: wide ? 32 : 14, vertical: 18),
              child: ConstrainedBox(constraints: BoxConstraints(maxWidth: wide ? 980 : 460), child: card),
            ),
          ),
        ),
      ),
    );
  }

  Widget _fields(BuildContext context, PPColors c) {
    Widget f(String k, String v, String sub) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(k.toUpperCase(), style: PPType.mono(context, size: 10.5, color: c.muted)),
            const SizedBox(height: 2),
            Text(v, style: PPType.body(context, size: 14, weight: FontWeight.w600, height: 1.25)),
            Text(sub, style: PPType.body(context, size: 12, color: c.muted, height: 1.3)),
          ]),
        );
    return Container(
      padding: const EdgeInsets.only(top: 12),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        f('Gate', 'Real papers', 'past IB questions with markschemes'),
        const SizedBox(width: 12),
        f('Seat', 'Your notes', 'syllabus notes you can write on'),
        const SizedBox(width: 12),
        f('Class', 'Offline', 'works without internet'),
      ]),
    );
  }
}
