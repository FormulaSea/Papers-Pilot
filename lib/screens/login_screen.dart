import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/zk_crypto.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../widgets/common.dart';
import '../widgets/icons.dart';
import '../widgets/lanterns.dart';
import '../widgets/mail_code_sheet.dart';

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
  bool _showPw = false;
  int _errTick = 0; // bumps on every new error, so the message shakes once each time
  final _fName = FocusNode();
  final _fUser = FocusNode();
  final _fPass = FocusNode();
  final _fPass2 = FocusNode();

  static bool _still(BuildContext context) => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  void _setMode(String v) {
    if (v == mode) return;
    HapticFeedback.selectionClick();
    setState(() {
      mode = v;
      error = null;
    });
  }

  @override
  void dispose() {
    _user.dispose();
    _pass.dispose();
    _pass2.dispose();
    _name.dispose();
    _invite.dispose();
    _fName.dispose();
    _fUser.dispose();
    _fPass.dispose();
    _fPass2.dispose();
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
      if (username.isEmpty || password.isEmpty) throw ApiException(0, 'Enter your username or e-mail, and your password.');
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
      _fail(e.message);
    } catch (e) {
      _fail('$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _fail(String msg) {
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    setState(() {
      error = msg;
      _errTick++;
    });
  }

  Future<void> _forgot() async {
    final s = context.read<AppState>();
    final typed = _user.text.trim();
    await MailCodeSheet.show(
      context,
      api: s.api,
      purpose: MailCodeFor.newPassword,
      email: typed.contains('@') ? typed : '',
      onDone: (body) => s.signIn('reset', body),
      onRecoveryKey: _openRecoverySheet,
    );
  }

  Future<void> _openRecoverySheet() async {
    final uCtl = TextEditingController(text: _user.text.trim());
    final rkCtl = TextEditingController();
    final pwCtl = TextEditingController();
    String? err;
    var saving = false;
    await PPSheet.show<void>(
      context,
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
              const SizedBox(height: 10),
              Text(
                'No recovery key? Look in the passwords saved on your phone or browser first. If your account has an e-mail address, go back and ask for a code instead.',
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
                  final u = uCtl.text.trim();
                  final rk = rkCtl.text.trim();
                  final pw = pwCtl.text;
                  setSt(() {
                    saving = true;
                    err = null;
                  });
                  try {
                    await ZkVaultSession.instance.resetPasswordWithRecoveryKey(
                      api: context.read<AppState>().api,
                      username: u,
                      recoveryKey: rk,
                      newPassword: pw,
                    );
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (mounted) {
                      _user.text = u;
                      _pass.text = pw;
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

  /// Laid out like the website's front page: the seal and name, the one-line promise with a sky lantern beside it,
  /// then the sign-in card.
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 700;
    final reg = mode == 'register';
    return Scaffold(
      backgroundColor: c.bg,
      body: Stack(fit: StackFit.expand, children: [
        RepaintBoundary(child: CustomPaint(painter: _GridPainter(c.line.withValues(alpha: c.dark ? .55 : .6)))),
        SafeArea(
          child: LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: box.maxHeight),
                child: Align(
                  // Centred on tablets; starts at the top on phones.
                  alignment: wide ? Alignment.center : Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
                      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Row(children: [
                          const BrandMark(size: 38),
                          const SizedBox(width: 11),
                          Flexible(child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Wordmark(size: 22, ink: c.ink, accent: c.accent))),
                        ]),
                        if (!reg) _promise(context, c, wide),
                        SizedBox(height: reg ? 22 : 26),
                        _sheet(context, c, _still(context)),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _promise(BuildContext context, PPColors c, bool wide) {
    final small = MediaQuery.textScalerOf(context).scale(1) > 1.25 || MediaQuery.sizeOf(context).width < 350;
    return Padding(
      padding: const EdgeInsets.only(top: 30),
      child: Stack(clipBehavior: Clip.none, children: [
        const Positioned(right: -6, top: -66, child: SizedBox(width: 74, height: 94, child: SkyLantern())),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('For IB Diploma students', style: PPType.body(context, size: 14, weight: FontWeight.w600, color: c.accent, height: 1.3)),
          const SizedBox(height: 10),
          Text('Every past paper, sorted by the topic you\'re stuck on.', style: PPType.display(context, size: small ? 25 : 35, weight: FontWeight.w600)),
          if (wide) ...[
            const SizedBox(height: 14),
            Text('Practise real IB questions, read notes that remember your page, and see which topics are slipping before the exam does.',
                style: PPType.body(context, size: 16, color: c.ink2, height: 1.45)),
          ],
        ]),
      ]),
    );
  }

  Widget _sheet(BuildContext context, PPColors c, bool still) {
    final reg = mode == 'register';
    final serverWaking = context.select<AppState, bool>((s) => s.serverWaking);
    final grow = still ? Duration.zero : PPMotion.long;
    Widget gap([double h = 12]) => SizedBox(height: h);
    return Container(
      padding: EdgeInsets.fromLTRB(22, 24, 22, reg ? 22 : 10),
      decoration: BoxDecoration(
        color: c.paper,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: c.line),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: c.dark ? .4 : .07), blurRadius: 40, offset: const Offset(0, 8))],
      ),
      child: AutofillGroup(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          AnimatedSwitcher(
            duration: still ? Duration.zero : PPMotion.medium,
            transitionBuilder: (child, a) => FadeTransition(
              opacity: a,
              child: SlideTransition(position: Tween(begin: const Offset(0, 0.25), end: Offset.zero).animate(a), child: child),
            ),
            layoutBuilder: (cur, prev) => Stack(alignment: Alignment.topLeft, children: [...prev, if (cur != null) cur]),
            child: Column(
              key: ValueKey(reg),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(reg ? 'Join your class' : 'Welcome back', style: PPType.display(context, size: 24, weight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text(reg ? 'Use the invite code from your teacher.' : 'Sign in to pick up where you left off.',
                    style: PPType.body(context, size: 14, color: c.muted, height: 1.35)),
              ],
            ),
          ),
          gap(18),
          _ModeSwitch(value: mode, onChanged: busy ? null : _setMode, still: still),
          gap(16),
          AnimatedSize(
            duration: grow,
            curve: PPMotion.easeOut,
            alignment: Alignment.topCenter,
            child: reg
                ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    TextField(
                      controller: _invite,
                      textCapitalization: TextCapitalization.characters,
                      textInputAction: TextInputAction.next,
                      onSubmitted: (_) => _fName.requestFocus(),
                      decoration: ppInput(context, label: 'Invite code'),
                    ),
                    gap(),
                    TextField(
                      controller: _name,
                      focusNode: _fName,
                      autofillHints: const [AutofillHints.name],
                      textInputAction: TextInputAction.next,
                      onSubmitted: (_) => _fUser.requestFocus(),
                      decoration: ppInput(context, label: 'Display name'),
                    ),
                    gap(),
                  ])
                : const SizedBox(width: double.infinity),
          ),
          TextField(
            controller: _user,
            focusNode: _fUser,
            autofillHints: const [AutofillHints.username],
            autocorrect: false,
            textInputAction: TextInputAction.next,
            onSubmitted: (_) => _fPass.requestFocus(),
            decoration: ppInput(context, label: reg ? 'Username' : 'Username or e-mail'),
          ),
          gap(),
          TextField(
            controller: _pass,
            focusNode: _fPass,
            obscureText: !_showPw,
            autofillHints: [reg ? AutofillHints.newPassword : AutofillHints.password],
            textInputAction: reg ? TextInputAction.next : TextInputAction.go,
            onSubmitted: (_) => reg ? _fPass2.requestFocus() : _submit(),
            decoration: ppInput(
              context,
              label: 'Password',
              hint: reg ? 'At least 8 characters' : null,
              suffix: IconButton(
                tooltip: _showPw ? 'Hide password' : 'Show password',
                onPressed: () => setState(() => _showPw = !_showPw),
                icon: Opacity(opacity: _showPw ? 1 : 0.55, child: PPIcon('eye', size: 18, color: c.ink2)),
              ),
            ),
          ),
          AnimatedSize(
            duration: grow,
            curve: PPMotion.easeOut,
            alignment: Alignment.topCenter,
            child: reg
                ? Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: TextField(
                      controller: _pass2,
                      focusNode: _fPass2,
                      obscureText: !_showPw,
                      textInputAction: TextInputAction.go,
                      onSubmitted: (_) => _submit(),
                      decoration: ppInput(context, label: 'Confirm password'),
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
          if (error != null) ...[
            gap(14),
            TweenAnimationBuilder<double>(
              key: ValueKey(_errTick),
              tween: Tween(begin: still ? 1 : 0, end: 1),
              duration: still ? Duration.zero : PPMotion.long,
              builder: (context, t, child) => Transform.translate(offset: Offset(math.sin(t * math.pi * 6) * (1 - t) * 8, 0), child: child),
              child: Semantics(
                liveRegion: true,
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: c.badSoft, borderRadius: BorderRadius.circular(12)),
                  child: Text(error!, style: PPType.body(context, size: 14, color: c.bad)),
                ),
              ),
            ),
          ],
          gap(18),
          PPButton(reg ? 'Join Studylantern' : 'Sign in', kind: BtnKind.primary, expand: true, height: 52, busy: busy, onPressed: _submit),
          if (!reg) ...[
            gap(4),
            PPButton('Forgot password?', kind: BtnKind.ghost, expand: true, height: 44, onPressed: _forgot),
          ],
          if (busy && serverWaking) ...[
            gap(14),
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
  }
}

/// Sign in / Join: a pill that slides under the chosen side.
class _ModeSwitch extends StatelessWidget {
  final String value;
  final ValueChanged<String>? onChanged;
  final bool still;
  const _ModeSwitch({required this.value, required this.onChanged, required this.still});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final reg = value == 'register';
    final dur = still ? Duration.zero : PPMotion.medium;
    Widget side(String v, String label) {
      final on = value == v;
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onChanged == null ? null : () => onChanged!(v),
            child: SizedBox(
              height: 46,
              child: Center(
                child: AnimatedDefaultTextStyle(
                  duration: dur,
                  style: PPType.body(context, size: 14.5, weight: FontWeight.w600, color: on ? c.onPrimary : c.muted),
                  child: Text(label),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(12)),
      child: Stack(children: [
        Positioned.fill(
          child: AnimatedAlign(
            duration: dur,
            curve: PPMotion.spring,
            alignment: reg ? Alignment.centerRight : Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: 0.5,
              heightFactor: 1,
              child: DecoratedBox(decoration: BoxDecoration(color: c.primary, borderRadius: BorderRadius.circular(9))),
            ),
          ),
        ),
        Row(children: [side('login', 'Sign in'), side('register', 'Join with invite')]),
      ]),
    );
  }
}

/// The website's squared paper behind the sign-in page, fading out towards the bottom.
class _GridPainter extends CustomPainter {
  final Color color;
  _GridPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final p = Paint()
      ..strokeWidth = 1
      ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [color, color.withValues(alpha: 0)], stops: const [.2, .85])
          .createShader(Offset.zero & size);
    for (var x = .5; x < size.width; x += 28) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), p);
    }
    for (var y = .5; y < size.height; y += 28) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) => old.color != color;
}
