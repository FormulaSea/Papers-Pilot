import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../config.dart';
import '../core/api.dart';
import '../core/day_query.dart';
import '../core/notification_service.dart';
import '../core/offline_pack_sync.dart';
import '../core/own_photo.dart';
import '../core/updater.dart';
import '../core/models.dart';
import '../core/zk_crypto.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../widgets/app_tour.dart';
import '../widgets/common.dart';
import '../widgets/mail_code_sheet.dart';
import '../widgets/icons.dart';
import '../widgets/subject_art.dart';
import '../widgets/update_ui.dart';
import '../widgets/web_ui.dart';
import 'class_screen.dart';
import 'cloud_offline_settings.dart';
import 'subjects_editor.dart';

Future<void> openSettings(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));

Future<void> openStudyPlan(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const StudyPlanPage()));

/// The pages of Settings that this file draws; subjects, study plan, reminders and downloads have their own screens.
enum SettingsSection { activity, appearance, profile, security, data }

/// Settings, as on the website: who you are, then one row per page. With [section] it is that page.
class SettingsScreen extends StatefulWidget {
  final SettingsSection? section;
  const SettingsScreen({super.key, this.section});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  Map<String, dynamic>? plan;
  List<Map<String, dynamic>>? _days;
  bool _daysFailed = false;
  final TextEditingController _find = TextEditingController();

  @override
  void dispose() {
    _find.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      switch (widget.section) {
        case null:
          _loadPlan();
          OfflineVaultSync.instance.refreshStats();
        case SettingsSection.security:
          _loadZkState();
        case SettingsSection.activity:
          _loadDays();
        default:
      }
    });
  }

  Future<void> _loadZkState() async {
    await ZkVaultSession.instance.refreshEnrolled(context.read<AppState>().api);
    if (mounted) setState(() {});
  }

  Future<void> _loadDays() async {
    final api = context.read<AppState>().api;
    setState(() => _daysFailed = false);
    try {
      final h = asMap(await api.get('/api/home', query: await dayQuery()));
      if (mounted) setState(() => _days = asList(h['calendar']).map(asMap).toList());
    } catch (_) {
      if (mounted) setState(() => _daysFailed = true);
    }
  }

  Future<void> _loadPlan() async {
    try {
      final tz = DateTime.now().timeZoneOffset.inMinutes;
      final p = asMap(await context.read<AppState>().api.get('/api/study-plan', query: {'tz_offset': '$tz'}));
      if (mounted) setState(() => plan = p);
    } catch (_) {}
  }

  Future<void> _editField(AppState s, String field, String label, String initial) async {
    final ctl = TextEditingController(text: initial);
    String? err;
    var busy = false;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
        final c = PPColors.of(ctx);
        return AlertDialog(
          backgroundColor: c.bg,
          surfaceTintColor: Colors.transparent,
          title: Text(label, style: PPType.display(ctx, size: 20, weight: FontWeight.w600)),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(controller: ctl, autofocus: true, decoration: ppInput(ctx, label: label)),
            if (err != null) ...[const SizedBox(height: 8), Text(err!, style: PPType.body(ctx, size: 13, color: c.bad))],
          ]),
          actions: [
            PPButton('Cancel', kind: BtnKind.ghost, onPressed: () => Navigator.pop(ctx)),
            PPButton('Save ${label.toLowerCase()}', kind: BtnKind.primary, busy: busy, onPressed: () async {
              setSt(() {
                busy = true;
                err = null;
              });
              try {
                final r = asMap(await s.write(() => s.api.patch('/api/auth/profile', {field: ctl.text.trim()})));
                if (r['user'] != null) s.setUser(User.fromJson(r['user']));
                if (ctx.mounted) Navigator.pop(ctx);
              } on ApiException catch (e) {
                if (ctx.mounted) {
                  setSt(() {
                    err = e.message;
                    busy = false;
                  });
                }
              }
            }),
          ],
        );
      }),
    );
    ctl.dispose();
  }

  Future<void> _changePassword(AppState s) async {
    final cur = TextEditingController(), nw = TextEditingController(), conf = TextEditingController();
    String? err;
    var busy = false;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
        final c = PPColors.of(ctx);
        return AlertDialog(
          backgroundColor: c.bg,
          surfaceTintColor: Colors.transparent,
          title: Text('Change password', style: PPType.display(ctx, size: 20, weight: FontWeight.w600)),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              TextField(controller: cur, obscureText: true, decoration: ppInput(ctx, label: 'Current password')),
              const SizedBox(height: 10),
              TextField(controller: nw, obscureText: true, decoration: ppInput(ctx, label: 'New password', hint: 'At least 8 characters')),
              const SizedBox(height: 10),
              TextField(controller: conf, obscureText: true, decoration: ppInput(ctx, label: 'Confirm new password')),
              if (err != null) ...[const SizedBox(height: 8), Text(err!, style: PPType.body(ctx, size: 13, color: c.bad))],
            ]),
          ),
          actions: [
            PPButton('Cancel', kind: BtnKind.ghost, onPressed: () => Navigator.pop(ctx)),
            PPButton('Change password', kind: BtnKind.primary, busy: busy, onPressed: () async {
              if (nw.text.length < 8) {
                setSt(() => err = 'Password must be at least 8 characters.');
                return;
              }
              if (nw.text != conf.text) {
                setSt(() => err = 'New passwords do not match.');
                return;
              }
              setSt(() {
                busy = true;
                err = null;
              });
              try {
                Map<String, dynamic>? zkRewrap;
                final uname = s.user?.username ?? '';
                if (uname.isNotEmpty) {
                  // Enrolled accounts must re-wrap the vault key under the new password; a failure here
                  // must stop the change (the server refuses it with 409 otherwise), never be swallowed.
                  zkRewrap = await ZkVaultSession.instance.preparePasswordRewrap(
                    api: s.api,
                    username: uname,
                    currentPassword: cur.text,
                    newPassword: nw.text,
                  );
                }
                final body = <String, dynamic>{
                  'current_password': cur.text,
                  'new_password': nw.text,
                  if (zkRewrap != null) 'zk_rewrap': zkRewrap,
                };
                await s.api.post('/api/auth/password', body);
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) toast(context, 'Password changed');
              } on ApiException catch (e) {
                if (ctx.mounted) {
                  setSt(() {
                    err = e.status == 409
                        ? 'Your password was not changed because your private notes could not be re-secured. Please try again.'
                        : e.message;
                    busy = false;
                  });
                }
              } catch (_) {
                if (ctx.mounted) {
                  setSt(() {
                    err = 'Could not change your password. Check your current password and try again.';
                    busy = false;
                  });
                }
              }
            }),
          ],
        );
      }),
    );
    cur.dispose();
    nw.dispose();
    conf.dispose();
  }

  Future<void> _exportBackup(AppState s) async {
    try {
      final bytes = await s.api.bytes('/api/account/export-data', withAuth: true);
      final dir = await getApplicationDocumentsDirectory();
      final stamp = DateTime.now().toIso8601String().substring(0, 10);
      final file = File('${dir.path}/PaperPilot_Backup_$stamp.ppenc');
      await file.writeAsBytes(bytes, flush: true);
      if (mounted) toast(context, 'Encrypted backup saved (${(bytes.length / 1024).toStringAsFixed(1)} KB)');
      await OpenFilex.open(file.path);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (e) {
      if (mounted) toast(context, 'Backup export failed: $e');
    }
  }

  Future<void> _resetStats(AppState s) async {
    final ok = await _askReset(context);
    if (!ok) return;
    try {
      await s.write(() => s.api.post('/api/account/reset-stats', {'confirm': true, 'scopes': ['progress']}));
      await s.forgetProgress();
      if (mounted) toast(context, 'Study stats reset');
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  bool _loggingOut = false;

  Future<void> _logOut(AppState s) async {
    if (_loggingOut) return; // sending the last changes takes a few seconds
    _loggingOut = true;
    try {
      await _confirmAndLogOut(s);
    } finally {
      _loggingOut = false;
    }
  }

  Future<void> _confirmAndLogOut(AppState s) async {
    final ok = await ppAsk(context, title: 'Log out?', text: 'Synced progress stays in the cloud. Local downloads on this device will be cleared.', yes: 'Log out');
    if (!ok || !mounted) return;
    final waiting = s.outboxCount + s.deadLetterCount;
    if (waiting > 0) toast(context, 'Sending your last changes…');
    final left = await s.sendBeforeSignOut();
    if (!mounted) return;
    if (s.auth != AuthStatus.signedIn && left > 0) {
      // the session had already ended: the changes stay on this device until the same student signs in again
      Navigator.of(context).popUntil((r) => r.isFirst);
      return;
    }
    if (left > 0) {
      final many = left == 1 ? '1 change has' : '$left changes have';
      final anyway = await ppAsk(context,
          title: 'Not everything is saved',
          text: '$many not reached your account yet. If you log out now, ${left == 1 ? 'it is' : 'they are'} deleted from this device.',
          yes: 'Log out anyway', no: 'Stay logged in', danger: true);
      if (!anyway || !mounted) return;
    }
    Navigator.of(context).popUntil((r) => r.isFirst);
    await s.signOut();
  }

  String _planLine() {
    final p = plan;
    if (p == null) return '';
    if (!asBool(p['enabled'])) return 'Off';
    final mode = asStr(p['curriculum_mode']) == 'meb_ib' ? 'IB Mocks' : 'IB Exams';
    final pace = asStr(p['mode'], 'steady') == 'intensive' ? 'Intensive' : 'Steady';
    return '$mode · $pace';
  }

  String _firstExam() {
    final p = plan;
    if (p == null) return '';
    final all = asList(p['exam_calendar']).map(asMap).where((e) => asStr(e['exam_date']).length >= 10).toList()
      ..sort((a, b) => asStr(a['exam_date']).compareTo(asStr(b['exam_date'])));
    if (all.isEmpty) return 'Not set';
    final now = DateTime.now().toIso8601String().substring(0, 10);
    final ahead = all.where((e) => asStr(e['exam_date']).compareTo(now) >= 0).toList();
    if (ahead.isEmpty) return 'Dates passed';
    final known = ahead.where((e) => !asBool(e['is_estimate'])).firstOrNull;
    return known == null ? 'About ${dmy(asStr(ahead.first['exam_date']))}' : dmy(asStr(known['exam_date']));
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final s = context.watch<AppState>();
    return switch (widget.section) {
      null => _home(context, c, s),
      SettingsSection.appearance => SettingsPage(title: 'Appearance', note: 'Colours of the whole app', children: [_appearance(context, c, s)]),
      SettingsSection.profile => SettingsPage(title: 'Profile', note: 'How you appear in the header and on your packs', children: _profile(context, c, s)),
      SettingsSection.security => SettingsPage(title: 'Security', note: 'Sign-in and getting back in', children: _security(context, c, s)),
      SettingsSection.activity => SettingsPage(title: 'Study activity', note: 'Days you practised', children: [_activity(context, c)]),
      SettingsSection.data => SettingsPage(title: 'Your data', note: 'A backup of your work, and a fresh start', children: [
          _card(context, c, 'Encrypted backup', 'A copy of your study data in a .ppenc file, to keep somewhere safe.',
              PPButton('Export encrypted backup', kind: BtnKind.primary, onPressed: () => _exportBackup(s))),
          const SizedBox(height: 12),
          _card(context, c, 'Reset study stats', 'Clears your results and starts again. Your notes and account stay.',
              PPButton('Reset study stats', kind: BtnKind.outline, onPressed: () => _resetStats(s))),
        ]),
    };
  }

  void _open(SettingsSection section) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SettingsScreen(section: section)));

  Widget _home(BuildContext context, PPColors c, AppState s) {
    final subjects = s.user?.subjects ?? <SubjectPref>[];
    final q = _find.text.trim().toLowerCase();
    return ListenableBuilder(
      listenable: Listenable.merge([OfflineVaultSync.instance, NotificationService.instance]),
      builder: (context, _) {
        final vault = OfflineVaultSync.instance;
        final np = NotificationService.instance.prefs;
        final vaultVal = vault.running
            ? '${(vault.progress * 100).round()}%'
            : (vault.meta.hasData ? '${vault.meta.questionCount} questions' : 'Not downloaded');
        // (title, icon, value, words to find it by, action)
        final groups = <List<(String, String, String, String, VoidCallback)>>[
          [
            ('Subjects', 'book', subjects.isEmpty ? 'None yet' : '${subjects.length}', 'language level hl sl', () => showSubjectsEditor(context)),
            ('Exam study plan', 'calendar', _planLine() == 'Off' ? 'Off' : _firstExam(), 'exam dates minutes pace mocks', () => openStudyPlan(context).then((_) => _loadPlan())),
            ('Study activity', 'grid', '', 'days streak', () => _open(SettingsSection.activity)),
            ('Class', 'users', s.classInfo.names.isEmpty ? 'Join with a code' : 'Homework and files', 'teacher homework files join code', () => openClass(context)),
            ('Reminders', 'bell', np.enabled ? np.formattedTime : 'Off', 'notifications alerts time', () => openNotificationsSettings(context)),
          ],
          [
            ('Appearance', 'palette', s.theme.label, 'theme dark accent colour experimental', () => _open(SettingsSection.appearance)),
            ('Offline downloads', 'download', vaultVal, 'storage sync', () => openOfflineVaultSettings(context)),
          ],
          [
            ('Profile', 'user', '', 'name picture avatar username', () => _open(SettingsSection.profile)),
            ('Security', 'lock', '', 'password recovery key server', () => _open(SettingsSection.security)),
            ('Your data', 'server', '', 'export encrypted backup reset study stats', () => _open(SettingsSection.data)),
          ],
        ];
        final shown = q.isEmpty
            ? groups
            : [
                [for (final g in groups) for (final r in g) if ('${r.$1} ${r.$4}'.toLowerCase().contains(q)) r]
              ];
        return SettingsPage(title: 'Settings', back: 'Back', children: [
          _meCard(context, c, s, subjects),
          if (s.outboxCount > 0 || s.deadLetterCount > 0) ...[const SizedBox(height: 14), _waiting(context, c, s)],
          const SizedBox(height: 14),
          SearchBox(controller: _find, hint: 'Search settings', onChanged: (_) => setState(() {})),
          for (final g in shown)
            if (g.isNotEmpty) ...[
              const SizedBox(height: 16),
              RowCard([for (final r in g) NavRow(r.$1, icon: r.$2, value: r.$3, onTap: r.$5)]),
            ],
          if (q.isNotEmpty && shown.first.isEmpty) ...[
            const SizedBox(height: 28),
            Text('Nothing in Settings matches that.', textAlign: TextAlign.center, style: PPType.body(context, size: 15, color: c.muted)),
          ],
          if (q.isEmpty) ...[
            const SizedBox(height: 16),
            _appGroup(context, c),
            const SizedBox(height: 10),
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => _logOut(s),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  PPIcon('logout', size: 18, color: c.bad),
                  const SizedBox(width: 8),
                  Text('Log out', style: PPType.body(context, size: 15.5, weight: FontWeight.w600, color: c.bad, height: 1.2)),
                ]),
              ),
            ),
            const SizedBox(height: 4),
            Text('Maths is typeset with KaTeX (MIT licence)', textAlign: TextAlign.center, style: PPType.body(context, size: 12.5, color: c.muted)),
          ],
        ]);
      },
    );
  }

  Widget _meCard(BuildContext context, PPColors c, AppState s, List<SubjectPref> subjects) {
    final u = s.user;
    final offline = s.sync == SyncState.offline;
    return Semantics(
      button: true,
      hint: 'Opens your profile',
      child: PPCard(
        padding: EdgeInsets.zero,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => _open(SettingsSection.profile),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                AvatarCircle(avatarId: s.avatar, photo: s.photo, initial: u?.initial ?? 'U', size: 56),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text((u?.displayName ?? '').isNotEmpty ? u!.displayName : (u?.username ?? 'You'),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 17, weight: FontWeight.w600, height: 1.3)),
                    Text('@${u?.username ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 14, color: c.muted, height: 1.3)),
                    const SizedBox(height: 3),
                    Row(children: [
                      Container(width: 7, height: 7, decoration: BoxDecoration(shape: BoxShape.circle, color: offline ? c.line2 : c.ok)),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text(offline ? 'Offline' : (s.outboxCount > 0 ? '${s.outboxCount} waiting to sync' : 'Synced'),
                            style: PPType.body(context, size: 13.5, color: c.muted, height: 1.3)),
                      ),
                    ]),
                  ]),
                ),
              ]),
              if (subjects.isNotEmpty) ...[
                const SizedBox(height: 14),
                Wrap(spacing: 6, runSpacing: 6, children: [for (final p in subjects) SubjectThumb(p.subject, size: 28, radius: 7)]),
              ],
            ]),
          ),
        ),
      ),
    );
  }

  /// Changes made offline that have not reached the account yet.
  Widget _waiting(BuildContext context, PPColors c, AppState s) => RowCard([
        if (s.outboxCount > 0)
          NavRow('Sync offline changes', icon: 'refresh', value: '${s.outboxCount} queued', onTap: () async {
            final synced = await s.drainOutbox(force: true);
            if (context.mounted) toast(context, synced > 0 ? 'Synced $synced changes' : 'Still offline. Changes stay queued.');
          }),
        if (s.deadLetterCount > 0)
          NavRow("Couldn't sync, ${s.deadLetterCount} change${s.deadLetterCount == 1 ? '' : 's'}", icon: 'info', value: 'Retry', onTap: () async {
            final synced = await s.retryDeadLetters();
            if (context.mounted) toast(context, synced > 0 ? 'Synced $synced change${synced == 1 ? '' : 's'}' : 'Queued again. We will keep trying.');
          }),
      ]);

  Widget _card(BuildContext context, PPColors c, String title, String text, Widget action) => PPCard(
        padding: const EdgeInsets.all(18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: PPType.body(context, size: 16, weight: FontWeight.w600, height: 1.3)),
          const SizedBox(height: 6),
          Text(text, style: PPType.body(context, size: 14.5, color: c.muted, height: 1.4)),
          const SizedBox(height: 14),
          action,
        ]),
      );

  List<Widget> _security(BuildContext context, PPColors c, AppState s) {
    final host = Uri.tryParse(s.api.baseUrl)?.host ?? s.api.baseUrl;
    final has = ZkVaultSession.instance.enrolled;
    return [
      _card(context, c, 'Change password', 'At least 8 characters.', PPButton('Change password', kind: BtnKind.primary, onPressed: () => _changePassword(s))),
      const SizedBox(height: 12),
      const _MailCard(),
      _card(
        context,
        c,
        'Recovery key',
        has == true
            ? 'You have a recovery key. Creating a new one stops the old one from working.'
            : 'An offline key lets you reset your password yourself, without email or a teacher.',
        PPButton(has == true ? 'Create a new recovery key' : 'Create recovery key', kind: BtnKind.primary, onPressed: () => openRecoveryKey(context, s).then((_) => mounted ? setState(() {}) : null)),
      ),
      const SizedBox(height: 16),
      RowCard([SettingsRow('Server', value: host, chevron: false)]),
    ];
  }

  List<Widget> _profile(BuildContext context, PPColors c, AppState s) {
    final u = s.user;
    return [
      Text('Profile picture', style: PPType.body(context, size: 16, weight: FontWeight.w600, height: 1.3)),
      const SizedBox(height: 4),
      Text('Shown on your profile badge on every device.', style: PPType.body(context, size: 14, color: c.muted, height: 1.4)),
      const SizedBox(height: 14),
      _photoRow(context, c, s),
      const SizedBox(height: 18),
      Text('Or pick an icon.', style: PPType.body(context, size: 14.5, color: c.ink2, height: 1.4)),
      const SizedBox(height: 10),
      _avatarGrid(context, c, s),
      const SizedBox(height: 24),
      RowCard([
        SettingsRow('Display name', value: u?.displayName ?? '', onTap: () => _editField(s, 'display_name', 'Display name', u?.displayName ?? '')),
        SettingsRow('Username', value: '@${u?.username ?? ''}', onTap: () => _editField(s, 'username', 'Username', u?.username ?? '')),
      ]),
    ];
  }

  Widget _activity(BuildContext context, PPColors c) {
    final all = _days;
    if (all == null) {
      return _daysFailed
          ? MessageView(title: 'Couldn\'t load your activity', body: 'Check your connection and try again.', actionLabel: 'Try again', onAction: _loadDays)
          : const Padding(padding: EdgeInsets.symmetric(vertical: 60), child: LoadingView());
    }
    final days = all.length > 91 ? all.sublist(all.length - 91) : all;
    final counts = [for (final d in days) asInt(d['count'], asInt(d['attempts']))];
    final active = counts.where((n) => n > 0).length;
    return PPCard(
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('$active active day${active == 1 ? '' : 's'} in the last ${days.length}', style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.3)),
        const SizedBox(height: 14),
        ActivityGrid(counts, columns: 13),
      ]),
    );
  }

  Widget _appGroup(BuildContext context, PPColors c) {
    final u = context.watch<Updater>();
    String status;
    if (!u.canCheck) {
      status = 'Updates come from your teacher';
    } else if (u.phase == UpdatePhase.checking) {
      status = 'Checking…';
    } else if (u.available) {
      status = '${u.latest!.version} available';
    } else if (u.lastChecked != null) {
      status = 'Up to date';
    } else {
      status = 'Check for updates';
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (u.available) ...[
        PPButton('See what\'s new in ${u.latest!.version}', kind: BtnKind.primary, icon: 'download', expand: true, onPressed: () => UpdateScreen.open(context)),
        const SizedBox(height: 12),
      ] else if (u.error != null) ...[
        Text(u.error!, style: PPType.body(context, size: 13, color: c.bad)),
        const SizedBox(height: 12),
      ],
      RowCard([
        NavRow('App tour', icon: 'play', onTap: () {
          Navigator.of(context).pop();
          AppTourController.instance.start();
        }),
        NavRow('Version $kAppVersion', icon: 'info', value: status, onTap: u.canCheck ? () => _openUpdate(context, u) : null),
      ]),
    ]);
  }

  /// Version row: checks for an update and opens the full-screen update page when there is one.
  Future<void> _openUpdate(BuildContext context, Updater u) async {
    if (!u.available) await u.check(force: true);
    if (u.available && context.mounted) await UpdateScreen.open(context);
  }

  bool _photoBusy = false;
  String _photoSays = '';

  Widget _photoRow(BuildContext context, PPColors c, AppState s) {
    final has = s.user?.photo != null;
    return Row(children: [
      AvatarCircle(avatarId: s.avatar, photo: s.photo, initial: s.user?.initial ?? 'U', size: 72),
      const SizedBox(width: 16),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 8, runSpacing: 8, children: [
            PPButton(has ? 'Change photo' : 'Upload a photo', onPressed: _photoBusy ? null : () => _pickPhoto(s)),
            if (has) PPButton('Remove photo', kind: BtnKind.ghost, onPressed: _photoBusy ? null : () => _removePhoto(s, keepIcon: true)),
          ]),
          const SizedBox(height: 6),
          Semantics(
            liveRegion: true,
            child: Text(_photoSays.isEmpty ? 'JPG or PNG. It is cropped to a square and made small.' : _photoSays,
                style: PPType.body(context, size: 13.5, color: c.muted, height: 1.4)),
          ),
        ]),
      ),
    ]);
  }

  static String _photoError(Object e) => switch (e) {
        PhotoProblem(:final message) => message,
        ApiException(offline: true) => "You're offline. Try again when you're connected.",
        ApiException(:final message) when message.isNotEmpty => message,
        _ => 'Not saved. Try again.',
      };

  void _photoNow(String says, {bool busy = false}) {
    if (mounted) {
      setState(() {
        _photoSays = says;
        _photoBusy = busy;
      });
    }
  }

  Future<void> _pickPhoto(AppState s) async {
    final XFile? file;
    try {
      file = await ImagePicker().pickImage(source: ImageSource.gallery, requestFullMetadata: false);
    } catch (_) {
      return _photoNow('Your photos could not be opened. Try again.');
    }
    if (file == null || !mounted) return;
    _photoNow('Checking the photo…', busy: true);
    try {
      final image = await OwnPhoto.prepare(File(file.path));
      _photoNow('Saving…', busy: true);
      await s.savePhoto(image);
      _photoNow('Saved.');
    } catch (e) {
      _photoNow(_photoError(e));
    }
  }

  /// Takes the photo away at once; Undo sends the same one again.
  Future<void> _removePhoto(AppState s, {String? icon, bool keepIcon = false}) async {
    if (_photoBusy) return;
    final messages = ScaffoldMessenger.of(context);
    _photoNow('', busy: true);
    try {
      final had = await s.removePhoto(icon: icon, keepIcon: keepIcon);
      _photoNow('');
      messages
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: const Text('Photo removed.'),
          duration: const Duration(seconds: 6),
          action: had == null
              ? null
              : SnackBarAction(
                  label: 'Undo',
                  onPressed: () => s.savePhoto(had).catchError((Object e) => _photoNow(_photoError(e))),
                ),
        ));
    } catch (e) {
      _photoNow(_photoError(e));
    }
  }

  Widget _avatarGrid(BuildContext context, PPColors c, AppState s) {
    final own = s.user?.photo != null; // then no icon is the one shown
    final options = <AvatarOption?>[null, ...kAvatars];
    return LayoutBuilder(builder: (context, cons) {
      final perRow = cons.maxWidth >= 480 ? 8 : 5;
      const gap = 10.0;
      final size = ((cons.maxWidth - gap * (perRow - 1)) / perRow).clamp(40.0, 60.0).toDouble();
      return Wrap(spacing: (cons.maxWidth - size * perRow) / (perRow - 1) - .01, runSpacing: gap, children: [
        for (final a in options)
          Semantics(
            button: true,
            selected: !own && (s.avatar ?? '') == (a?.id ?? ''),
            label: a?.label ?? 'Use my initial',
            child: GestureDetector(
              onTap: () => own ? _removePhoto(s, icon: a?.id) : s.setAvatar(a?.id),
              child: Container(
                width: size,
                height: size,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: !own && (s.avatar ?? '') == (a?.id ?? '') ? c.primary : Colors.transparent, width: 2),
                ),
                child: a == null
                    ? Container(
                        decoration: BoxDecoration(color: c.primary, shape: BoxShape.circle),
                        alignment: Alignment.center,
                        child: Text('Aa', textScaler: TextScaler.noScaling, style: PPType.body(context, size: 16, weight: FontWeight.w600, color: c.onPrimary, height: 1)),
                      )
                    : AvatarCircle(avatarId: a.id, initial: '', size: size - 10),
              ),
            ),
          ),
      ]);
    });
  }

  Widget _tiles(BuildContext context, List<PPTheme> themes, int perRow, double height, AppState s) => LayoutBuilder(builder: (context, box) {
        const gap = 10.0;
        final w = (box.maxWidth - gap * (perRow - 1)) / perRow - .01;
        return Wrap(spacing: gap, runSpacing: 14, children: [for (final t in themes) SizedBox(width: w, child: _ThemeTile(t, height: height, app: s))]);
      });

  Widget _appearance(BuildContext context, PPColors c, AppState s) {
    final wide = MediaQuery.sizeOf(context).width >= 600;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _tiles(context, PPTheme.standard, wide ? 4 : 2, wide ? 92 : 104, s),
      if (!s.theme.isExperimental) ...[
        const SizedBox(height: 20),
        Text.rich(TextSpan(children: [
          TextSpan(text: 'Accent  ', style: PPType.body(context, size: 14, color: c.muted)),
          TextSpan(text: s.accent.label, style: PPType.body(context, size: 14, weight: FontWeight.w600)),
        ])),
        const SizedBox(height: 6),
        Wrap(spacing: 2, runSpacing: 2, children: [
          for (final a in kAccents[s.theme]!)
            Semantics(
              button: true,
              selected: s.accent.id == a.id,
              label: '${a.label} accent',
              child: InkResponse(
                onTap: () => s.setAccent(a.id),
                radius: 24,
                child: SizedBox(
                  width: 46,
                  height: 46,
                  child: Center(
                    child: Container(
                      width: 36,
                      height: 36,
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: s.accent.id == a.id ? a.color : Colors.transparent, width: 2)),
                      child: DecoratedBox(decoration: BoxDecoration(color: a.color, shape: BoxShape.circle)),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      ],
      const SizedBox(height: 26),
      Text('Experimental', style: PPType.body(context, size: 16, weight: FontWeight.w600, height: 1.3)),
      const SizedBox(height: 4),
      Text('May look rough in places. Switch back any time. These stay on this device; your main theme follows you to the website.',
          style: PPType.body(context, size: 14, color: c.muted, height: 1.4)),
      const SizedBox(height: 14),
      _tiles(context, PPTheme.experimental, wide ? 4 : 3, 70, s),
    ]);
  }
}

/// A page of Settings: a back arrow, its title and a line about it.
class SettingsPage extends StatelessWidget {
  final String title;
  final String note;
  final String back;
  final List<Widget> children;
  const SettingsPage({super.key, required this.title, this.note = '', this.back = 'Settings', required this.children});
  @override
  Widget build(BuildContext context) => SettingsFrame(
        back: back,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 40),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [SettingsTitle(title, note: note), const SizedBox(height: 18), ...children]),
        ),
      );
}

/// A theme as a small picture of the app: a title and two cards on the theme's own page.
class _ThemeTile extends StatelessWidget {
  final PPTheme theme;
  final double height;
  final AppState app;
  const _ThemeTile(this.theme, {required this.height, required this.app});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final on = app.theme == theme;
    final p = PPColors.build(theme, accentFor(theme, on ? app.accent.id : null));
    final k = height / 104;
    Widget bar(double w, double h, Color color) =>
        Container(width: w * k, height: h * k, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(h * k / 2)));
    BoxDecoration card() => BoxDecoration(color: p.paper, borderRadius: BorderRadius.circular(6 * k), border: Border.all(color: p.line2));
    return Semantics(
      button: true,
      selected: on,
      label: '${theme.label} theme',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: () => app.setTheme(theme),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(17), border: Border.all(color: on ? c.primary : Colors.transparent, width: 2)),
            child: Container(
              height: height,
              clipBehavior: Clip.antiAlias,
              foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: p.line2)),
              decoration: BoxDecoration(
                color: p.bg,
                borderRadius: BorderRadius.circular(12),
                image: p.backdrop.isEmpty ? null : DecorationImage(image: ResizeImage(AssetImage(p.backdrop), width: 360), fit: BoxFit.cover, alignment: Alignment.topCenter),
              ),
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Container(width: 20 * k, color: p.surface2.withValues(alpha: theme.isExperimental ? .6 : 1)),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(11 * k, 14 * k, 10 * k, 11 * k),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      bar(58, 6, p.ink),
                      SizedBox(height: 14 * k),
                      Expanded(
                        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          Expanded(
                            child: Container(
                              clipBehavior: Clip.antiAlias,
                              padding: EdgeInsets.symmetric(horizontal: 9 * k),
                              decoration: card(),
                              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                                bar(44, 5, p.ink.withValues(alpha: .75)),
                                SizedBox(height: 7 * k),
                                bar(30, 11, theme.isExperimental ? p.primary : p.accent),
                              ]),
                            ),
                          ),
                          SizedBox(width: 7 * k),
                          Container(padding: EdgeInsets.symmetric(horizontal: 6 * k), alignment: Alignment.center, width: 28 * k, decoration: card(), child: bar(14, 9, p.accent)),
                        ]),
                      ),
                    ]),
                  ),
                ),
              ]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(5, 4, 0, 0),
            child: Text(theme.label,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: theme.isExperimental ? 13 : 14.5, weight: on ? FontWeight.w700 : FontWeight.w500, height: 1.3)),
          ),
        ]),
      ),
    );
  }
}

/// Study plan settings: on/off, IB Exams or IB Mocks, pace, minutes and exam dates.
class StudyPlanPage extends StatefulWidget {
  const StudyPlanPage({super.key});
  @override
  State<StudyPlanPage> createState() => _StudyPlanPageState();
}

class _StudyPlanPageState extends State<StudyPlanPage> {
  Map<String, dynamic>? plan;
  String? error;
  bool saving = false;
  bool _openingSubjectSheet = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  Future<void> _load() async {
    try {
      final tz = DateTime.now().timeZoneOffset.inMinutes;
      final p = asMap(await context.read<AppState>().api.get('/api/study-plan', query: {'tz_offset': '$tz'}));
      if (mounted) {
        setState(() {
          plan = p;
          error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => error = e.message);
    }
  }

  Future<void> _save(Map<String, dynamic> body) async {
    final s = context.read<AppState>();
    setState(() => saving = true);
    try {
      final p = asMap(await s.write(() => s.api.put('/api/study-plan/config', {...body, 'refresh_ai': true, 'tz_offset': DateTime.now().timeZoneOffset.inMinutes})));
      if (mounted) setState(() => plan = p.isEmpty ? plan : p);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> _pickDate(String subject, String iso) async {
    final now = DateTime.now();
    final init = DateTime.tryParse(iso) ?? DateTime(now.year + 1, 5, 10);
    final d = await showDatePicker(
      context: context,
      initialDate: init.isBefore(now) ? now : init,
      firstDate: now,
      lastDate: lastPickable(init),
      helpText: 'Exam date for ${shortSubject(subject)}',
    );
    if (d == null) return;
    final v = '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    await _save({'exam_dates': {subject: v}});
  }

  Future<void> _openSubjectPlanSheet(Map<String, dynamic> entry) async {
    if (_openingSubjectSheet) return;
    _openingSubjectSheet = true;
    try {
      await _openSubjectPlanSheetBody(entry);
    } finally {
      _openingSubjectSheet = false;
    }
  }

  Future<void> _openSubjectPlanSheetBody(Map<String, dynamic> entry) async {
    final subject = asStr(entry['subject']);
    final iso = asStr(entry['exam_date']);
    final currentSel = asList(entry['responsible_topics']).map((e) => '$e').where((e) => e.isNotEmpty).toSet();
    // The plan's own list, as the website shows it: the plan only follows these names. Without it, the general list.
    List<String> availTopics = [for (final t in asList(entry['available_topics'])) if ('$t'.isNotEmpty) '$t'];
    if (availTopics.isEmpty) {
      try {
        final r = asMap(await context.read<AppState>().api.get('/api/topics', query: {'subject': subject}));
        availTopics = asList(r['topics']).map((e) => e is Map ? asStr(e['name']) : '$e').where((e) => e.isNotEmpty).toList();
      } catch (_) {}
    }
    // a choice saved earlier that is not listed stays, so that it can be removed
    availTopics = [...availTopics, ...currentSel.where((t) => !availTopics.contains(t))];
    if (!mounted) return;
    final selected = Set<String>.from(currentSel);
    await PPSheet.show<void>(
      context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
        final c = PPColors.of(ctx);
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.72,
          minChildSize: 0.45,
          maxChildSize: 0.92,
          builder: (_, sc) => Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Row(children: [
                Expanded(child: Text(shortSubject(subject), style: PPType.display(ctx, size: 20, weight: FontWeight.w600))),
                PPButton('Change date', height: 34, kind: BtnKind.outline, onPressed: () async {
                  Navigator.pop(ctx);
                  await _pickDate(subject, iso);
                }),
              ]),
            ),
            if (iso.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Row(children: [
                  Expanded(child: Text('${asBool(entry['is_estimate']) ? 'Estimated date' : 'Exam date'}: ${dmy(iso)}', style: PPType.body(ctx, size: 13, color: c.muted))),
                  TextButton(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await _save({'exam_dates': {subject: ''}});
                    },
                    child: Text('Clear date', style: PPType.body(ctx, size: 12.5, color: c.bad)),
                  ),
                ]),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
              child: Row(children: [
                Expanded(
                  child: Text(
                    selected.isEmpty ? 'Responsible topics: Full syllabus' : '${selected.length} topic${selected.length == 1 ? '' : 's'} selected',
                    style: PPType.mono(ctx, size: 11, color: c.muted),
                  ),
                ),
                if (selected.isNotEmpty)
                  TextButton(onPressed: () => setSt(() => selected.clear()), child: const Text('Full syllabus')),
              ]),
            ),
            Expanded(
              child: availTopics.isEmpty
                  ? Center(child: Text('No topics listed for this subject yet.', style: PPType.body(ctx, size: 13.5, color: c.muted)))
                  : ListView.builder(
                      controller: sc,
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                      itemCount: availTopics.length,
                      itemBuilder: (_, i) {
                        final t = availTopics[i];
                        final on = selected.contains(t);
                        return CheckboxListTile(
                          dense: true,
                          value: on,
                          activeColor: c.accent,
                          title: Text(t, style: PPType.body(ctx, size: 13.5)),
                          onChanged: (v) => setSt(() {
                            if (v == true) {
                              selected.add(t);
                            } else {
                              selected.remove(t);
                            }
                          }),
                        );
                      },
                    ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(20, 8, 20, 16 + MediaQuery.of(ctx).padding.bottom),
              child: PPButton(
                'Save topics',
                kind: BtnKind.primary,
                expand: true,
                onPressed: () async {
                  Navigator.pop(ctx);
                  await _save({'responsible_topics': {subject: selected.toList()}}); // the server keeps the other subjects
                },
              ),
            ),
          ]),
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final p = plan ?? <String, dynamic>{};
    final enabled = asBool(p['enabled']);
    final mode = asStr(p['curriculum_mode'], 'ib');
    final seasons = asList(p['available_ib_seasons']).map(asMap).toList();
    final cal = asList(p['exam_calendar']).map(asMap).toList();
    final validation = asMap(p['config_validation']);
    final valid = validation.isEmpty || asBool(validation['is_valid']);
    const minuteOptions = [30, 45, 60, 75, 90, 120, 150, 180];

    Widget body;
    if (plan == null) {
      body = error != null ? MessageView(title: 'Couldn\'t load your plan', body: error, actionLabel: 'Try again', onAction: _load) : const LoadingView();
    } else {
      body = ListView(padding: const EdgeInsets.fromLTRB(18, 10, 18, 40), children: [
        const SettingsTitle('Exam study plan', note: 'Exam dates, minutes a day and pace'),
        const SizedBox(height: 18),
        PPCard(
          padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
          child: SwitchRow('Daily study plan', value: enabled, onChanged: (v) => _save({'enabled': v})),
        ),
        if (enabled) ...[
          const SizedBox(height: 22),
          const MonoLabel('Plan for'),
          const SizedBox(height: 8),
          WideSegmented<String>(
            options: const [('ib', 'IB Exams'), ('meb_ib', 'IB Mocks')],
            value: mode == 'meb_ib' ? 'meb_ib' : 'ib',
            onChanged: (v) => _save({'enabled': true, 'curriculum_mode': v, 'reset_dates_to_season': v == 'ib'}),
          ),
          if (mode == 'meb_ib') ...[
            const SizedBox(height: 22),
            const MonoLabel('Grade level'),
            const SizedBox(height: 8),
            WideSegmented<int>(
              options: const [(9, '9th'), (10, '10th'), (11, '11th'), (12, '12th')],
              value: asInt(p['meb_grade'], 11).clamp(9, 12),
              onChanged: (g) => _save({'enabled': true, 'curriculum_mode': 'meb_ib', 'meb_grade': g}),
            ),
          ],
          if (mode != 'meb_ib' && seasons.isNotEmpty) ...[
            const SizedBox(height: 22),
            const MonoLabel('Exam session'),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final se in seasons)
                PPChip(asStr(se['label']),
                    selected: asStr(se['id']) == asStr(p['ib_season']),
                    onTap: () => _save({'enabled': true, 'curriculum_mode': 'ib', 'ib_season': asStr(se['id']), 'reset_dates_to_season': true})),
            ]),
          ],
          const SizedBox(height: 22),
          const MonoLabel('Pace'),
          const SizedBox(height: 8),
          WideSegmented<String>(
            options: const [('steady', 'Steady'), ('intensive', 'Intensive')],
            value: asStr(p['mode'], 'steady') == 'intensive' ? 'intensive' : 'steady',
            onChanged: (v) => _save({'mode': v}),
          ),
          const SizedBox(height: 22),
          const MonoLabel('Minutes a day'),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final m in minuteOptions)
              PPChip('$m', selected: asInt(p['daily_minutes_target']) == m, onTap: () => _save({'daily_minutes': m})),
          ]),
          if (!valid) ...[
            const SizedBox(height: 22),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: c.warnSoft, borderRadius: BorderRadius.circular(12)),
              child: Text(asStr(validation['summary'], 'Set your exam dates to build today\'s plan.'), style: PPType.body(context, size: 14)),
            ),
          ],
          if (cal.isNotEmpty) ...[
            const SizedBox(height: 22),
            SettingsGroup(title: 'Exam dates & topics', rows: [
              for (final e in cal)
                Builder(builder: (_) {
                  final subj = asStr(e['subject']);
                  final dt = asStr(e['exam_date']);
                  final rt = asList(e['responsible_topics']);
                  final valParts = <String>[
                    dt.isEmpty ? 'Set date' : '${dmy(dt)}${asBool(e['is_estimate']) ? ' (estimate)' : ''}',
                    if (rt.isNotEmpty) '${rt.length} topics',
                  ];
                  return SettingsRow(
                    shortSubject(subj),
                    value: valParts.join(' · '),
                    onTap: () => _openSubjectPlanSheet(e),
                  );
                }),
            ]),
          ],
        ],
      ]);
    }

    return SettingsFrame(
      trailing: [if (saving) SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: c.accent))],
      child: body,
    );
  }
}

/// The account's e-mail address: signs in and brings back a forgotten password. Not shown while the site sends no mail.
class _MailCard extends StatefulWidget {
  const _MailCard();
  @override
  State<_MailCard> createState() => _MailCardState();
}

class _MailCardState extends State<_MailCard> {
  String? _mail; // null: not known, or no mail on this site

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = asMap(await context.read<AppState>().api.get('/api/auth/email'));
      if (mounted && asBool(r['on'])) setState(() => _mail = asStr(r['email']));
    } catch (_) {} // without a connection the card stays away
  }

  Future<void> _change() async {
    final api = context.read<AppState>().api;
    final saved = await MailCodeSheet.show(context, api: api, purpose: MailCodeFor.address, onDone: (body) => api.post('/api/auth/email/confirm', body));
    if (!mounted || saved == null) return;
    setState(() => _mail = saved);
    toast(context, 'E-mail saved');
  }

  @override
  Widget build(BuildContext context) {
    final mail = _mail;
    if (mail == null) return const SizedBox.shrink();
    final c = PPColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: PPCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('E-mail', style: PPType.body(context, size: 16, weight: FontWeight.w600, height: 1.3)),
          const SizedBox(height: 4),
          Text(mail.isEmpty ? 'None yet. Add one to sign in with it and to get back in if you forget your password.' : mail,
              style: PPType.body(context, size: 14, color: c.muted, height: 1.4)),
          const SizedBox(height: 12),
          PPButton(mail.isEmpty ? 'Add e-mail' : 'Change', kind: mail.isEmpty ? BtnKind.primary : BtnKind.outline, onPressed: _change),
        ]),
      ),
    );
  }
}

/// Makes a recovery key: a way back in after a forgotten password, without e-mail.
Future<void> openRecoveryKey(BuildContext context, AppState s) async {
  final pwCtl = TextEditingController();
  String? generatedKey;
  String? err;
  var busy = false;
  await PPSheet.show<void>(
    context,
    showDragHandle: true,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
      final c = PPColors.of(ctx);
      return Padding(
        padding: EdgeInsets.fromLTRB(20, 4, 20, MediaQuery.viewInsetsOf(ctx).bottom + 24),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Recovery key', style: PPType.display(ctx, size: 20, weight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text(
              ZkVaultSession.instance.enrolled == true
                  ? 'You already have a recovery key. Creating a new one stops your old key from working, so save the new one.'
                  : 'Encrypts your notes so only you can read them or reset your password with your recovery key.',
              style: PPType.body(ctx, size: 13, color: c.muted, height: 1.4),
            ),
            const SizedBox(height: 14),
            if (generatedKey != null) ...[
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: c.okSoft,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: c.ok.withValues(alpha: 0.4)),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('SAVE THIS KEY OFFLINE (SHOWN ONCE)', style: PPType.mono(ctx, size: 10.5, color: c.ok)),
                  const SizedBox(height: 8),
                  SelectableText(generatedKey!, style: PPType.mono(ctx, size: 13, color: c.ink)),
                ]),
              ),
              const SizedBox(height: 12),
              PPButton(
                'Copy key',
                kind: BtnKind.primary,
                expand: true,
                height: 40,
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: generatedKey!));
                  if (ctx.mounted) toast(ctx, 'Key copied. Save it somewhere safe.');
                },
              ),
            ] else ...[
              TextField(
                controller: pwCtl,
                obscureText: true,
                decoration: ppInput(ctx, label: 'Current password'),
              ),
              if (err != null) ...[
                const SizedBox(height: 8),
                Text(err!, style: PPType.body(ctx, size: 13, color: c.bad)),
              ],
              const SizedBox(height: 14),
              PPButton(
                ZkVaultSession.instance.enrolled == true ? 'Create a new recovery key' : 'Create recovery key',
                kind: BtnKind.primary,
                expand: true,
                height: 40,
                busy: busy,
                onPressed: () async {
                  if (pwCtl.text.length < 8) {
                    setSt(() => err = 'Enter your current password (at least 8 characters).');
                    return;
                  }
                  setSt(() {
                    busy = true;
                    err = null;
                  });
                  try {
                    final out = await ZkVaultSession.instance.enrollNewVault(
                      api: s.api,
                      username: s.user?.username ?? '',
                      currentPassword: pwCtl.text,
                    );
                    if (ctx.mounted) setSt(() => generatedKey = out.recoveryKey);
                  } on ApiException catch (e) {
                    if (ctx.mounted) setSt(() => err = e.message);
                  } catch (e) {
                    if (ctx.mounted) setSt(() => err = '$e');
                  } finally {
                    if (ctx.mounted) setSt(() => busy = false);
                  }
                },
              ),
            ],
          ]),
        ),
      );
    }),
  );
  pwCtl.dispose();
}

/// Erasing the study history cannot be undone, so it needs the word RESET, as on the website.
Future<bool> _askReset(BuildContext context) async {
  var typed = '';
  return await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setSt) => AlertDialog(
            backgroundColor: PPColors.of(ctx).bg,
            surfaceTintColor: Colors.transparent,
            scrollable: true,
            title: Text('Reset study stats?', style: PPType.display(ctx, size: 20, weight: FontWeight.w600)),
            content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('This clears your attempt history and mastery counters for good. Your notes, bookmarks and saved packs stay.',
                  style: PPType.body(ctx, size: 16, height: 1.45)),
              const SizedBox(height: 14),
              TextField(
                autocorrect: false,
                textCapitalization: TextCapitalization.characters,
                decoration: ppInput(ctx, label: 'Type RESET'),
                onChanged: (v) => setSt(() => typed = v.trim().toUpperCase()),
              ),
            ]),
            actions: [
              PPButton('Cancel', kind: BtnKind.ghost, onPressed: () => Navigator.pop(ctx, false)),
              PPButton('Reset stats', kind: BtnKind.danger, onPressed: typed == 'RESET' ? () => Navigator.pop(ctx, true) : null),
            ],
          ),
        ),
      ) ??
      false;
}
