import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import 'common.dart';
import 'web_ui.dart' show LinkText;

/// What the code in the mail is for.
enum MailCodeFor { newPassword, address }

/// Asks for an e-mail address, sends a code to it, then takes the code. With [MailCodeFor.newPassword] the second step
/// also asks for the new password; with [MailCodeFor.address] the first step asks for the current one.
/// [onDone] sends the last step; its problem is shown in the sheet. Returns the address once that went well.
class MailCodeSheet extends StatefulWidget {
  final Api api;
  final MailCodeFor purpose;
  final String email;
  final Future<void> Function(Map<String, dynamic> body) onDone;

  /// "Use my recovery key", for those without an address.
  final VoidCallback? onRecoveryKey;
  const MailCodeSheet({super.key, required this.api, required this.purpose, required this.onDone, this.email = '', this.onRecoveryKey});

  static Future<String?> show(BuildContext context,
          {required Api api, required MailCodeFor purpose, required Future<void> Function(Map<String, dynamic>) onDone, String email = '', VoidCallback? onRecoveryKey}) =>
      PPSheet.show<String>(
        context,
        showDragHandle: true,
        builder: (_) => MailCodeSheet(api: api, purpose: purpose, onDone: onDone, email: email, onRecoveryKey: onRecoveryKey),
      );

  @override
  State<MailCodeSheet> createState() => _MailCodeSheetState();
}

class _MailCodeSheetState extends State<MailCodeSheet> {
  late final _mail = TextEditingController(text: widget.email);
  final _pass = TextEditingController();
  final _code = TextEditingController();
  String _ticket = '', _sentTo = '', _error = '', _said = '';
  bool _busy = false;

  bool get _reset => widget.purpose == MailCodeFor.newPassword;

  @override
  void dispose() {
    _mail.dispose();
    _pass.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() work) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = _said = '';
    });
    try {
      await work();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = "That didn't work. Try again.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send({bool again = false}) => _run(() async {
        final mail = _mail.text.trim();
        if (mail.isEmpty) throw ApiException(0, 'Enter your e-mail address.');
        if (!_reset && _pass.text.isEmpty) throw ApiException(0, 'Enter your current password.');
        final r = asMap(await (_reset
            ? widget.api.post('/api/auth/email/code', {'purpose': 'reset', 'email': mail})
            : widget.api.post('/api/auth/email/add', {'email': mail, 'password': _pass.text})));
        if (!mounted) return;
        setState(() {
          _ticket = asStr(r['ticket']);
          _sentTo = mail;
          _code.clear();
          if (again) _said = 'Sent. Only the newest code works.';
        });
      });

  Future<void> _finish() => _run(() async {
        final code = _code.text.trim();
        if (code.isEmpty) throw ApiException(0, 'Enter the code from the mail.');
        if (_reset && _pass.text.length < 8) throw ApiException(0, 'Use at least 8 characters for your password.');
        await widget.onDone({'ticket': _ticket, 'code': code, if (_reset) 'new_password': _pass.text});
        if (mounted) Navigator.of(context).pop(_sentTo);
      });

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final code = _ticket.isNotEmpty;
    final quiet = PPType.body(context, size: 14, color: c.ink2, height: 1.45);
    final password = TextField(
      controller: _pass,
      obscureText: true,
      autofillHints: [_reset ? AutofillHints.newPassword : AutofillHints.password],
      decoration: ppInput(context, label: _reset ? 'New password' : 'Your current password', hint: _reset ? 'At least 8 characters' : null),
      onSubmitted: (_) => _reset ? _finish() : _send(),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, MediaQuery.viewInsetsOf(context).bottom + MediaQuery.paddingOf(context).bottom + 20),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(code ? 'Type the code' : _reset ? 'New password' : 'Your e-mail', style: PPType.display(context, size: 20, weight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text(
            !code
                ? (_reset ? 'We send a code to your e-mail. With it you choose a new password.' : 'With it you can sign in, and get back in if you forget your password.')
                : _reset
                    ? 'If $_sentTo has an account, a code is on its way. Look in the spam folder too.'
                    : 'We sent it to $_sentTo. Look in the spam folder too.',
            style: quiet,
          ),
          const SizedBox(height: 16),
          if (!code) ...[
            TextField(
              controller: _mail,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              autofillHints: const [AutofillHints.email],
              decoration: ppInput(context, label: 'E-mail'),
              onSubmitted: (_) => _reset ? _send() : null,
            ),
            if (!_reset) ...[const SizedBox(height: 12), password],
          ] else ...[
            TextField(
              controller: _code,
              keyboardType: TextInputType.number,
              autofocus: true,
              autofillHints: const [AutofillHints.oneTimeCode],
              inputFormatters: [LengthLimitingTextInputFormatter(7)],
              style: PPType.mono(context, size: 20, weight: FontWeight.w600).copyWith(letterSpacing: 4),
              decoration: ppInput(context, label: 'Code from the mail'),
            ),
            if (_reset) ...[const SizedBox(height: 12), password],
          ],
          if (_error.isNotEmpty || _said.isNotEmpty) ...[
            const SizedBox(height: 12),
            Semantics(liveRegion: true, child: Text(_error.isNotEmpty ? _error : _said, style: PPType.body(context, size: 14, color: _error.isNotEmpty ? c.bad : c.ok, height: 1.4))),
          ],
          const SizedBox(height: 16),
          PPButton(
            !code ? 'Send me a code' : _reset ? 'Set the new password' : 'Save this e-mail',
            kind: BtnKind.primary,
            expand: true,
            height: 48,
            busy: _busy,
            onPressed: code ? _finish : _send,
          ),
          const SizedBox(height: 12),
          Wrap(alignment: WrapAlignment.center, spacing: 22, runSpacing: 4, children: [
            if (code) ...[
              LinkText('Send it again', onTap: () => _send(again: true)),
              LinkText('Change the address', onTap: () => setState(() => _ticket = _error = _said = '')),
            ] else if (widget.onRecoveryKey != null)
              LinkText('Use my recovery key', onTap: () {
                Navigator.of(context).pop();
                widget.onRecoveryKey!();
              }),
          ]),
        ]),
      ),
    );
  }
}
