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
import '../widgets/brand_details.dart';
import '../widgets/common.dart';
import '../widgets/icons.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> with SingleTickerProviderStateMixin {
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
  // The plane crosses the window once when the screen opens and again on each switch; at rest nothing animates.
  late final AnimationController _fly = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_still(context)) {
      _fly.value = 1;
    } else if (_fly.value == 0 && !_fly.isAnimating) {
      _fly.forward();
    }
  }

  static bool _still(BuildContext context) => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  void _setMode(String v) {
    if (v == mode) return;
    HapticFeedback.selectionClick();
    setState(() {
      mode = v;
      error = null;
    });
    if (!_still(context)) _fly.forward(from: 0);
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
    _fly.dispose();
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

  Future<void> _openRecoverySheet() async {
    final uCtl = TextEditingController(text: _user.text.trim());
    final rkCtl = TextEditingController();
    final pwCtl = TextEditingController();
    String? err;
    var saving = false;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      sheetAnimationStyle: PPMotion.sheetStyle(context),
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

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 860;
    final still = _still(context);
    final window = _Window(fly: _fly, register: mode == 'register', wide: wide);
    final sheet = _sheet(context, c, still, wide);

    if (wide) {
      // Tablet / desktop: the window on the left, the form beside it.
      return Scaffold(
        backgroundColor: c.bg,
        body: SafeArea(
          child: Row(children: [
            Expanded(
                child:
                    Padding(padding: const EdgeInsets.all(16), child: ClipRRect(borderRadius: BorderRadius.circular(28), child: window))),
            SizedBox(
              width: 480,
              child: Center(
                child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(8, 24, 32, 24), child: sheet),
              ),
            ),
          ]),
        ),
      );
    }
    // Phone: the window across the top, the form as a sheet pulled up over its lower edge, in thumb reach.
    // larger text needs a taller window for the board and tagline (checked up to 2x on a 320x568 phone)
    final textScale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
    final windowH = ((size.height * 0.34).clamp(210.0, 320.0) + (textScale - 1) * 90).clamp(210.0, size.height * 0.55);
    return Scaffold(
      backgroundColor: c.paper, // the sheet runs to the bottom of the screen
      body: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(height: windowH + MediaQuery.paddingOf(context).top, child: window),
          Transform.translate(offset: const Offset(0, -26), child: sheet),
        ]),
      ),
    );
  }

  Widget _sheet(BuildContext context, PPColors c, bool still, bool wide) {
    final reg = mode == 'register';
    final serverWaking = context.select<AppState, bool>((s) => s.serverWaking);
    final grow = still ? Duration.zero : PPMotion.long;
    Widget gap([double h = 12]) => SizedBox(height: h);
    return Container(
      padding: EdgeInsets.fromLTRB(22, 24, 22, 22 + MediaQuery.paddingOf(context).bottom),
      decoration: BoxDecoration(
        color: c.paper,
        borderRadius: wide ? BorderRadius.circular(24) : const BorderRadius.vertical(top: Radius.circular(28)),
        border: wide ? Border.all(color: c.line) : null,
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: c.dark ? 0.45 : 0.10), blurRadius: 28, offset: Offset(0, wide ? 12 : -6))
        ],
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
                Text(reg ? 'Join your class' : 'Welcome back', style: PPType.display(context, size: 26, weight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text(reg ? 'Your teacher gave you an invite code.' : 'Pick up where you left off.',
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
            decoration: ppInput(context, label: 'Username'),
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
          PPButton(reg ? 'Join PaperPilot' : 'Sign in', kind: BtnKind.primary, expand: true, height: 52, busy: busy, onPressed: _submit),
          if (!reg) ...[
            gap(4),
            PPButton('Forgot password?', kind: BtnKind.ghost, expand: true, height: 44, onPressed: _openRecoverySheet),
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
      decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(16)),
      child: Stack(children: [
        Positioned.fill(
          child: AnimatedAlign(
            duration: dur,
            curve: PPMotion.spring,
            alignment: reg ? Alignment.centerRight : Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: 0.5,
              heightFactor: 1,
              child: DecoratedBox(decoration: BoxDecoration(color: c.primary, borderRadius: BorderRadius.circular(12))),
            ),
          ),
        ),
        Row(children: [side('login', 'Sign in'), side('register', 'Join with invite')]),
      ]),
    );
  }
}

/// The cabin window: a dark sky with the route drawn across it, the plane flying it, and a departure board that
/// flips to say what you are doing. Different from the website's boarding pass on purpose: this is the phone's.
class _Window extends StatelessWidget {
  final Animation<double> fly;
  final bool register;
  final bool wide;
  const _Window({required this.fly, required this.register, required this.wide});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final sky = c.dark ? c.surface2 : const Color(0xFF16150F);
    final bigText = MediaQuery.textScalerOf(context).scale(1) >= 1.5;
    const ink = Color(0xFFF3EDE1);
    return Container(
      color: sky,
      child: Stack(fit: StackFit.expand, children: [
        RepaintBoundary(child: CustomPaint(painter: _RoutePainter(fly, c.accent))),
        SafeArea(
          bottom: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(22, 16, 22, wide ? 28 : 44),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                BrandMark(size: 34, tile: ink, plane: sky, fold: c.accent),
                const SizedBox(width: 10),
                Flexible(
                    child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text.rich(TextSpan(children: [
                          TextSpan(text: 'Paper', style: PPType.display(context, size: 21, weight: FontWeight.w600, color: ink)),
                          TextSpan(text: 'Pilot', style: PPType.display(context, size: 21, weight: FontWeight.w600, color: c.accent)),
                        ])))),
              ]),
              const Spacer(),
              Text('NOW BOARDING', style: PPType.mono(context, size: 10.5, color: ink.withValues(alpha: 0.6))),
              const SizedBox(height: 6),
              SplitFlap(register ? 'JOIN UP' : 'SIGN IN', size: wide ? 22 : 17, line: sky),
              if (!bigText) const SizedBox(height: 12),
              if (!bigText)
                Text('Past papers, one topic at a time.',
                    style: PPType.body(context, size: wide ? 17 : 14.5, color: ink.withValues(alpha: 0.82), height: 1.3)),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _RoutePainter extends CustomPainter {
  final Animation<double> t;
  final Color accent;
  _RoutePainter(this.t, this.accent) : super(repaint: t);

  // Up the right-hand side, clear of the wordmark (top left) and the board and tagline (bottom left).
  Path _route(Size s) => Path()
    ..moveTo(s.width * 0.50, s.height + 16)
    ..cubicTo(s.width * 0.66, s.height * 0.78, s.width * 1.02, s.height * 0.74, s.width * 0.86, s.height * 0.46)
    ..cubicTo(s.width * 0.72, s.height * 0.22, s.width * 0.80, s.height * 0.10, s.width + 30, s.height * 0.02);

  @override
  void paint(Canvas canvas, Size size) {
    final path = _route(size);
    // the plane parks a little before the end of the route, so it stays in the window at rest
    final p = 0.82 * PPMotion.easeInOut.transform(t.value.clamp(0.0, 1.0));
    final metric = path.computeMetrics().first;
    // the whole route, faint and dotted; the flown part, solid
    final dots = Paint()..color = accent.withValues(alpha: 0.35);
    for (double d = 0; d < metric.length; d += 11) {
      final pos = metric.getTangentForOffset(d)!.position;
      canvas.drawCircle(pos, 1.3, dots);
    }
    final flown = metric.extractPath(0, metric.length * p);
    canvas.drawPath(
        flown,
        Paint()
          ..color = accent.withValues(alpha: 0.8)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..strokeCap = StrokeCap.round);
    final tan = metric.getTangentForOffset(metric.length * math.max(p, 0.001));
    if (tan == null) return;
    canvas.save();
    canvas.translate(tan.position.dx, tan.position.dy);
    canvas.rotate(-tan.angle);
    final plane = Path()
      ..moveTo(11, 0)
      ..lineTo(-9, -8)
      ..lineTo(-4, 0)
      ..close();
    final fold = Path()
      ..moveTo(11, 0)
      ..lineTo(-4, 0)
      ..lineTo(-9, 8)
      ..close();
    canvas.drawPath(plane, Paint()..color = const Color(0xFFF3EDE1));
    canvas.drawPath(fold, Paint()..color = const Color(0xFFF3EDE1).withValues(alpha: 0.7));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RoutePainter old) => old.accent != accent || old.t != t;
}
