import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../config.dart';
import '../core/api.dart';
import '../core/notification_service.dart';
import '../core/offline_pack_sync.dart';
import '../core/updater.dart';
import '../core/models.dart';
import '../core/zk_crypto.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../widgets/app_tour.dart';
import '../widgets/common.dart';
import '../widgets/icons.dart';
import '../widgets/update_ui.dart';
import 'cloud_offline_settings.dart';
import 'today_screen.dart';

Future<void> openSettings(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));

Future<void> openStudyPlan(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const StudyPlanPage()));

/// Settings in three tabs, like the website: Appearance, Study and Account.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  Map<String, dynamic>? plan;
  int tab = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _loadPlan();
      OfflineVaultSync.instance.refreshStats();
      _loadZkState();
    });
  }

  Future<void> _loadZkState() async {
    await ZkVaultSession.instance.refreshEnrolled(context.read<AppState>().api);
    if (mounted) setState(() {});
  }

  /// Recovery key row value: reflects the server, neutral while unknown.
  String _zkRowValue() {
    final e = ZkVaultSession.instance.enrolled;
    if (e == null) return ZkVaultSession.instance.isUnlocked ? 'Active' : '';
    return e ? 'Active' : 'Not set up';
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
            PPButton('Save', kind: BtnKind.primary, busy: busy, onPressed: () async {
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
            PPButton('Change', kind: BtnKind.primary, busy: busy, onPressed: () async {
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
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: PPColors.of(ctx).bg,
        surfaceTintColor: Colors.transparent,
        title: const Text('Reset study stats?'),
        content: const Text('This clears your attempt history and mastery counters. Your notes, bookmarks, and saved packs remain.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Reset stats')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await s.write(() => s.api.post('/api/account/reset-stats', {'confirm': true, 'scopes': ['progress']}));
      if (mounted) toast(context, 'Study stats reset');
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  Future<void> _openZkVaultSheet(AppState s) async {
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
                    if (ctx.mounted) toast(ctx, 'Key copied — save it somewhere safe.');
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
                      if (mounted) setState(() {});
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
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: PPColors.of(ctx).bg,
        surfaceTintColor: Colors.transparent,
        title: const Text('Log out?'),
        content: const Text('Synced progress stays in the cloud. Local downloads on this device will be cleared.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Log out')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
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
      final anyway = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: PPColors.of(ctx).bg,
          surfaceTintColor: Colors.transparent,
          title: const Text('Not everything is saved'),
          content: Text('$many not reached your account yet. If you log out now, ${left == 1 ? 'it is' : 'they are'} deleted from this device.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Stay logged in')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Log out anyway')),
          ],
        ),
      );
      if (anyway != true || !mounted) return;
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
    final dates = asList(p['exam_calendar']).map((e) => asStr(asMap(e)['exam_date'])).where((d) => d.length >= 10).toList()..sort();
    if (dates.isEmpty) return 'Not set';
    return dmy(dates.first);
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final s = context.watch<AppState>();
    final u = s.user;
    final subjects = u?.subjects ?? <SubjectPref>[];
    final host = Uri.tryParse(s.api.baseUrl)?.host ?? s.api.baseUrl;

    return Scaffold(
      body: SafeArea(
        child: Column(children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 16, 4),
                child: Row(children: [
                  IconButton(tooltip: 'Back', onPressed: () => Navigator.pop(context), icon: PPIcon('arrow-left', size: 22, color: c.ink)),
                  Expanded(
                    child: Text('Settings', maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.display(context, size: 20, weight: FontWeight.w600)),
                  ),
                ]),
              ),
            ),
          ),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: WideSegmented<int>(
                  options: const [(0, 'Appearance'), (1, 'Study'), (2, 'Account')],
                  value: tab,
                  onChanged: (v) => setState(() => tab = v),
                ),
              ),
            ),
          ),
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 40), children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    if (tab == 0) ...[
                    SettingsGroup(title: 'Appearance', rows: const [], above: _appearance(context, c, s)),
                    ] else if (tab == 1) ...[
                    SettingsGroup(title: 'Study', rows: [
                      SettingsRow('Subjects',
                          value: subjects.isEmpty ? 'None' : '${subjects.length}',
                          onTap: () => showSubjectsEditor(context)),
                      SettingsRow('Study plan & exams',
                          value: [
                            if (_planLine().isNotEmpty && _planLine() != 'Off') _planLine(),
                            if (_firstExam().isNotEmpty && _firstExam() != 'Not set') _firstExam(),
                          ].isEmpty
                              ? 'Set up'
                              : [
                                  if (_planLine().isNotEmpty && _planLine() != 'Off') _planLine(),
                                  if (_firstExam().isNotEmpty && _firstExam() != 'Not set') _firstExam(),
                                ].join(' · '),
                          onTap: () => openStudyPlan(context).then((_) => _loadPlan())),
                    ]),
                    const SizedBox(height: 28),
                    ListenableBuilder(
                      listenable: Listenable.merge([OfflineVaultSync.instance, NotificationService.instance]),
                      builder: (context, _) {
                        final vault = OfflineVaultSync.instance;
                        final vm = vault.meta;
                        final np = NotificationService.instance.prefs;
                        final vaultVal = vault.running
                            ? (vault.formattedSizeProgress.isNotEmpty
                                ? '${vault.formattedSizeProgress} · ${(vault.progress * 100).round()}%'
                                : '${(vault.progress * 100).round()}%')
                            : (vm.hasData ? '${vm.questionCount} Qs · ${vm.pdfCount} PDFs' : 'Not downloaded');
                        final notifVal = !np.enabled ? 'Off' : np.formattedTime;
                        return SettingsGroup(title: 'Offline & Alerts', rows: [
                          SettingsRow(
                            'Offline downloads',
                            value: vaultVal,
                            onTap: () => openOfflineVaultSettings(context),
                          ),
                          SettingsRow(
                            'Notifications',
                            value: notifVal,
                            onTap: () => openNotificationsSettings(context),
                          ),
                        ]);
                      },
                    ),
                    const SizedBox(height: 28),
                    SettingsGroup(title: 'Your data', rows: [
                      if (s.outboxCount > 0)
                        SettingsRow(
                          'Sync offline changes',
                          value: '${s.outboxCount} queued',
                          onTap: () async {
                            final synced = await s.drainOutbox(force: true);
                            if (context.mounted) {
                              toast(context, synced > 0 ? 'Synced $synced changes' : 'Still offline. Changes stay queued.');
                            }
                          },
                        ),
                      if (s.deadLetterCount > 0)
                        SettingsRow(
                          "Couldn't sync, ${s.deadLetterCount} change${s.deadLetterCount == 1 ? '' : 's'}",
                          value: 'Retry',
                          labelColor: c.warn,
                          onTap: () async {
                            final synced = await s.retryDeadLetters();
                            if (context.mounted) {
                              toast(context, synced > 0 ? 'Synced $synced change${synced == 1 ? '' : 's'}' : 'Queued again. We will keep trying.');
                            }
                          },
                        ),
      SettingsRow('Export encrypted backup', value: '.ppenc', onTap: () => _exportBackup(s)),
                      SettingsRow('Reset study stats', labelColor: c.warn, onTap: () => _resetStats(s)),
                    ]),
                    ] else ...[
                    SettingsGroup(
                      title: 'Profile',
                      above: _avatarGrid(context, c, s),
                      rows: [
                        SettingsRow('Display name', value: u?.displayName ?? '', onTap: () => _editField(s, 'display_name', 'Display name', u?.displayName ?? '')),
                        SettingsRow('Username', value: '@${u?.username ?? ''}', onTap: () => _editField(s, 'username', 'Username', u?.username ?? '')),
                      ],
                    ),
                    const SizedBox(height: 28),
                    SettingsGroup(title: 'Account', rows: [
                      SettingsRow(
                        'Recovery key',
                        value: _zkRowValue(),
                        onTap: () => _openZkVaultSheet(s),
                      ),
                      SettingsRow('Change password', onTap: () => _changePassword(s)),
                      SettingsRow('Server', value: host, chevron: false),
                      SettingsRow('Log out', labelColor: c.bad, chevron: false, onTap: () => _logOut(s)),
                    ]),
                    const SizedBox(height: 28),
                    _appGroup(context, c),
                    ],
                  ]),
                ),
              ),
            ]),
          ),
        ]),
      ),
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
    return SettingsGroup(
      title: 'App',
      rows: [
        SettingsRow('Version $kAppVersion', value: status, onTap: u.canCheck ? () => _openUpdate(context, u) : null),
        SettingsRow(
          'Tour',
          value: 'Replay',
          onTap: () {
            Navigator.of(context).pop();
            AppTourController.instance.start();
          },
        ),
      ],
      above: u.available
          ? PPButton('See what\'s new in ${u.latest!.version}', kind: BtnKind.primary, icon: 'download', expand: true, onPressed: () => UpdateScreen.open(context))
          : (u.error != null ? Text(u.error!, style: PPType.body(context, size: 13, color: c.bad)) : null),
    );
  }

  /// Version row: checks for an update and opens the full-screen update page when there is one.
  Future<void> _openUpdate(BuildContext context, Updater u) async {
    if (!u.available) await u.check(force: true);
    if (u.available && context.mounted) await UpdateScreen.open(context);
  }

  Widget _avatarGrid(BuildContext context, PPColors c, AppState s) {
    final options = <AvatarOption?>[null, ...kAvatars];
    return LayoutBuilder(builder: (context, cons) {
      const perRow = 7;
      const gap = 8.0;
      final size = ((cons.maxWidth - gap * (perRow - 1)) / perRow).clamp(32.0, 52.0).toDouble();
      return Wrap(spacing: gap, runSpacing: gap, children: [
        for (final a in options)
          Semantics(
            button: true,
            selected: (s.avatar ?? '') == (a?.id ?? ''),
            label: a?.label ?? 'Use my initial',
            child: GestureDetector(
              onTap: () => s.setAvatar(a?.id),
              child: Container(
                width: size,
                height: size,
                padding: const EdgeInsets.all(2.5),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: (s.avatar ?? '') == (a?.id ?? '') ? c.ink : Colors.transparent, width: 2),
                ),
                child: a == null
                    ? Container(
                        decoration: BoxDecoration(color: c.ink, shape: BoxShape.circle),
                        alignment: Alignment.center,
                        child: Text('Aa', style: PPType.body(context, size: 13, weight: FontWeight.w600, color: c.bg, height: 1)),
                      )
                    : AvatarCircle(avatarId: a.id, initial: '', size: size - 9),
              ),
            ),
          ),
      ]);
    });
  }

  Widget _appearance(BuildContext context, PPColors c, AppState s) {
    Widget themeCard(PPTheme t, String name) {
      final pc = PPColors.build(t, accentFor(t, null));
      final on = s.theme == t;
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          label: '$name theme',
          child: GestureDetector(
            onTap: () => s.setTheme(t),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Container(
                height: 84,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: pc.bg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: on ? c.ink : c.line, width: on ? 2 : 1),
                ),
                child: Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(color: pc.paper, borderRadius: BorderRadius.circular(6)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    FractionallySizedBox(widthFactor: 0.7, child: Container(height: 4, decoration: BoxDecoration(color: pc.ink, borderRadius: BorderRadius.circular(2)))),
                    const SizedBox(height: 4),
                    FractionallySizedBox(
                        widthFactor: 0.45,
                        child: Container(height: 4, decoration: BoxDecoration(color: accentFor(t, s.theme == t ? s.accent.id : null).color, borderRadius: BorderRadius.circular(2)))),
                  ]),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: PPType.body(context, size: 12.5, weight: on ? FontWeight.w600 : FontWeight.w400, height: 1.2),
              ),
            ]),
          ),
        ),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        themeCard(PPTheme.light, 'Light'),
        const SizedBox(width: 8),
        themeCard(PPTheme.ivory, 'Ivory'),
        const SizedBox(width: 8),
        themeCard(PPTheme.midnight, 'Midnight'),
        const SizedBox(width: 8),
        themeCard(PPTheme.plum, 'Plum'),
      ]),
      const SizedBox(height: 18),
      Row(children: [
        Expanded(child: Text('Accent', style: PPType.body(context, size: 15))),
        Text(s.accent.label, style: PPType.body(context, size: 15, color: c.muted)),
      ]),
      const SizedBox(height: 10),
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        for (final a in kAccents[s.theme]!)
          Semantics(
            button: true,
            selected: s.accent.id == a.id,
            label: '${a.label} accent',
            child: GestureDetector(
              onTap: () => s.setAccent(a.id),
              child: Container(
                width: 46,
                height: 46,
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: s.accent.id == a.id ? a.color : Colors.transparent, width: 2)),
                child: Container(decoration: BoxDecoration(color: a.color, shape: BoxShape.circle)),
              ),
            ),
          ),
      ]),
    ]);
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
      lastDate: DateTime(now.year + 3),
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
    final respMap = asMap(plan?['responsible_topics']);
    final currentSel = asList(respMap[subject]).map((e) => '$e').where((e) => e.isNotEmpty).toSet();
    List<String> availTopics = [];
    try {
      final r = asMap(await context.read<AppState>().api.get('/api/topics', query: {'subject': subject}));
      availTopics = asList(r['topics']).map((e) => e is Map ? asStr(e['name']) : '$e').where((e) => e.isNotEmpty).toList();
    } catch (_) {}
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
                  Expanded(child: Text('Exam date: ${dmy(iso)}', style: PPType.body(ctx, size: 13, color: c.muted))),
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
                  final next = Map<String, dynamic>.from(respMap);
                  next[subject] = selected.toList();
                  await _save({'responsible_topics': next});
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
      body = ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 40), children: [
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
                  final rt = asList(asMap(p['responsible_topics'])[subj]);
                  final valParts = <String>[
                    dt.isEmpty ? 'Set date' : dmy(dt),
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

    return Scaffold(
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 16, 4),
            child: Row(children: [
              IconButton(tooltip: 'Back', onPressed: () => Navigator.pop(context), icon: PPIcon('arrow-left', size: 22, color: c.ink)),
              Expanded(child: Text('Study plan', style: PPType.display(context, size: 20, weight: FontWeight.w600))),
              if (saving) SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: c.accent)),
            ]),
          ),
          Expanded(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: body))),
        ]),
      ),
    );
  }
}
