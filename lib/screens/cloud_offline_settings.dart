import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/notification_service.dart';
import '../core/offline_pack_sync.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../widgets/common.dart';
import '../widgets/icons.dart';

Future<void> openOfflineVaultSettings(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const OfflineVaultPage()));

Future<void> openNotificationsSettings(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NotificationsSettingsPage()));

String _fmtBytes(int bytes) {
  if (bytes <= 0) return '0 MB';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// Cloud Sync & Full Offline Study Vault management page.
/// Positions PaperPilot Cloud as the safest, smartest primary mode (24/7 sync,
/// AI coach artifacts, deep analysis, live alerts) while giving students a true
/// 100% offline downloaded bundle with deterministic local reports.
class OfflineVaultPage extends StatefulWidget {
  const OfflineVaultPage({super.key});

  @override
  State<OfflineVaultPage> createState() => _OfflineVaultPageState();
}

class _OfflineVaultPageState extends State<OfflineVaultPage> {
  bool _includeAllSubjects = false;
  bool _includeImages = true;
  bool _includeNotePdfs = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      OfflineVaultSync.instance.refreshStats();
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final s = context.watch<AppState>();
    return ListenableBuilder(
      listenable: OfflineVaultSync.instance,
      builder: (context, _) {
        final vault = OfflineVaultSync.instance;
        final meta = vault.meta;
        final online = s.sync != SyncState.offline;

        return Scaffold(
          body: SafeArea(
            child: Column(children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 16, 4),
                    child: Row(children: [
                      IconButton(tooltip: 'Back', onPressed: () => Navigator.pop(context), icon: PPIcon('arrow-left', size: 22, color: c.ink)),
                      Expanded(
                        child: Text(
                          'Cloud & Offline',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: PPType.display(context, size: 20, weight: FontWeight.w600),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
              Expanded(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
                      children: [
                    // 1. PaperPilot Cloud Advantage Card (Recommended Primary Experience)
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: c.accentSoft,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: c.accent.withValues(alpha: 0.35)),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Icon(online ? Icons.cloud_done_rounded : Icons.cloud_off_rounded, size: 20, color: c.accent),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              online ? 'Online · Synced' : 'Offline',
                              style: PPType.body(context, size: 15, weight: FontWeight.w700, color: c.ink),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(999)),
                            child: Text('RECOMMENDED', style: PPType.mono(context, size: 9.5, color: Colors.white)),
                          ),
                        ]),
                        const SizedBox(height: 8),
                        Text(
                          'Stay online to back up your notes and progress across devices, and get personalized study plans and reminders.',
                          style: PPType.body(context, size: 13, color: c.ink2, height: 1.4),
                        ),
                        const SizedBox(height: 12),
                        Wrap(spacing: 8, runSpacing: 6, children: [
                          _badge(context, c, Icons.sync_rounded, 'Cross-device sync'),
                          _badge(context, c, Icons.auto_awesome_rounded, 'Study plans'),
                          _badge(context, c, Icons.notifications_active_rounded, 'Reminders'),
                          _badge(context, c, Icons.shield_outlined, 'Auto backup'),
                        ]),
                        if (s.outboxCount > 0) ...[
                          const SizedBox(height: 12),
                          Row(children: [
                            Expanded(
                              child: Text(
                                '${s.outboxCount} offline edit${s.outboxCount == 1 ? '' : 's'} queued for cloud sync',
                                style: PPType.body(context, size: 13, weight: FontWeight.w600, color: c.warn),
                              ),
                            ),
                            PPButton(
                              'Sync now',
                              height: 36,
                              kind: BtnKind.primary,
                              onPressed: () async {
                                final n = await s.drainOutbox();
                                if (context.mounted) {
                                  toast(context, n > 0 ? 'Synced $n offline change${n == 1 ? '' : 's'} to Cloud!' : 'Still offline — changes stay safely queued');
                                }
                              },
                            ),
                          ]),
                        ],
                      ]),
                    ),

                    const SizedBox(height: 22),

                    // 2. Full Offline Study Vault Section
                    const MonoLabel('Offline Downloads'),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: c.paper,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: c.line),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Row(children: [
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(
                                meta.hasData ? 'Downloaded' : 'Not downloaded yet',
                                style: PPType.body(context, size: 16, weight: FontWeight.w600),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                meta.downloadedAt != null
                                    ? 'Last updated ${dmy(meta.downloadedAt!.toIso8601String())} · ${_fmtBytes(vault.storageBytes)} on device'
                                    : 'Download papers and notes to study offline.',
                                style: PPType.body(context, size: 12.5, color: c.muted, height: 1.35),
                              ),
                            ]),
                          ),
                        ]),

                        if (meta.hasData) ...[
                          const SizedBox(height: 14),
                          Row(children: [
                            _statTile(context, c, '${meta.questionCount}', 'Questions'),
                            const SizedBox(width: 8),
                            _statTile(context, c, '${meta.mediaCount}', 'Diagrams'),
                            const SizedBox(width: 8),
                            _statTile(context, c, '${meta.noteCount}', 'Notes'),
                            const SizedBox(width: 8),
                            _statTile(context, c, '${meta.conceptCount}', 'Cards'),
                          ]),
                        ],

                        const SizedBox(height: 14),
                        Row(children: [
                          Icon(Icons.verified_user_outlined, size: 15, color: c.ok),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Full-quality originals saved safely on device',
                              style: PPType.body(context, size: 11.5, color: c.muted),
                            ),
                          ),
                        ]),

                        if (s.user != null && s.user!.subjects.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          Divider(height: 1, color: c.line),
                          const SizedBox(height: 12),
                          const MonoLabel('Download by Subject'),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final sp in s.user!.subjects)
                                Builder(builder: (ctx) {
                                  final pinned = meta.pinnedSubjects.contains(sp.subject);
                                  final busySubj = vault.running && vault.activeSubjectPin == sp.subject;
                                  return InkWell(
                                    borderRadius: BorderRadius.circular(10),
                                    onTap: vault.running
                                        ? null
                                        : () async {
                                            final ok = await vault.pinSubjectOffline(
                                              user: s.user,
                                              subjectName: sp.subject,
                                              includeNotePdfs: _includeNotePdfs,
                                            );
                                            if (context.mounted && ok) {
                                              toast(context, '${sp.subject} pinned offline (100% lossless)');
                                            }
                                          },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                      decoration: BoxDecoration(
                                        color: pinned ? c.okSoft : c.surface2,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(color: pinned ? c.ok.withValues(alpha: 0.4) : c.line),
                                      ),
                                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                                        Icon(
                                          busySubj
                                              ? Icons.downloading_rounded
                                              : (pinned ? Icons.check_circle_rounded : Icons.download_for_offline_outlined),
                                          size: 15,
                                          color: pinned ? c.ok : c.ink2,
                                        ),
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: Text(
                                            '${shortSubject(sp.subject)} ${sp.level}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: PPType.body(context, size: 12.5, weight: FontWeight.w600, color: pinned ? c.ok : c.ink),
                                          ),
                                        ),
                                      ]),
                                    ),
                                  );
                                }),
                            ],
                          ),
                        ],

                        const SizedBox(height: 14),
                        Divider(height: 1, color: c.line),
                        const SizedBox(height: 10),
                        _toggleLine(
                          context,
                          c,
                          'Download exam diagrams & markschemes',
                          'High-res question and markscheme images',
                          _includeImages,
                          vault.running ? null : (v) => setState(() => _includeImages = v),
                        ),
                        _toggleLine(
                          context,
                          c,
                          'Download full revision note PDFs',
                          'Full note PDFs for annotation (text notes always included)',
                          _includeNotePdfs,
                          vault.running ? null : (v) => setState(() => _includeNotePdfs = v),
                        ),
                        _toggleLine(
                          context,
                          c,
                          'Include all IB subjects (Wi-Fi recommended)',
                          'Off = only your configured IB subjects (${s.user?.subjects.length ?? 0})',
                          _includeAllSubjects,
                          vault.running ? null : (v) => setState(() => _includeAllSubjects = v),
                        ),

                        if (vault.running) ...[
                          const SizedBox(height: 14),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: LinearProgressIndicator(
                              value: vault.progress.clamp(0.02, 1.0),
                              minHeight: 7,
                              backgroundColor: c.surface2,
                              valueColor: AlwaysStoppedAnimation(c.accent),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(children: [
                            Expanded(
                              child: Text(vault.stage, style: PPType.body(context, size: 12.5, color: c.ink2)),
                            ),
                            Text('${(vault.progress * 100).round()}%', style: PPType.mono(context, size: 12, color: c.muted)),
                          ]),
                        ],

                        if (vault.error != null) ...[
                          const SizedBox(height: 10),
                          Text(vault.error!, style: PPType.body(context, size: 12.5, color: c.bad)),
                        ],

                        const SizedBox(height: 14),
                        if (!vault.running) ...[
                          PPButton(
                            'Quick download (~15–25 MB)',
                            kind: BtnKind.primary,
                            expand: true,
                            onPressed: () async {
                              final ok = await vault.downloadCoreVault(user: s.user);
                              if (context.mounted && ok) {
                                toast(context, 'Fast Core Vault ready (${_fmtBytes(vault.storageBytes)})!');
                              }
                            },
                          ),
                          const SizedBox(height: 8),
                        ],
                        Row(children: [
                          Expanded(
                            child: PPButton(
                              vault.running
                                  ? 'Cancel download'
                                  : (meta.complete ? 'Update full download' : 'Download everything (Wi-Fi)'),
                              kind: vault.running ? BtnKind.ghost : BtnKind.outline,
                              onPressed: () async {
                                if (vault.running) {
                                  vault.cancel();
                                  return;
                                }
                                final ok = await vault.downloadFullVault(
                                  user: s.user,
                                  includeAllSubjects: _includeAllSubjects,
                                  includeImages: _includeImages,
                                  includeNotePdfs: _includeNotePdfs,
                                );
                                if (context.mounted && ok) {
                                  toast(context, 'Full lossless vault ready (${_fmtBytes(vault.storageBytes)})!');
                                }
                              },
                            ),
                          ),
                          if (meta.hasData && !vault.running) ...[
                            const SizedBox(width: 8),
                            PPButton(
                              'Clear',
                              kind: BtnKind.ghost,
                              onPressed: () async {
                                final ok = await showDialog<bool>(
                                  context: context,
                                  builder: (ctx) => AlertDialog(
                                    backgroundColor: PPColors.of(ctx).bg,
                                    title: const Text('Clear offline vault?'),
                                    content: const Text('Frees local storage on this phone. Your Cloud account data stays untouched.'),
                                    actions: [
                                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                                      TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Clear')),
                                    ],
                                  ),
                                );
                                if (ok == true) {
                                  await vault.clearVault();
                                  if (context.mounted) toast(context, 'Offline vault cleared');
                                }
                              },
                            ),
                          ],
                        ]),
                      ]),
                    ),

                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: c.surface2,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Icon(Icons.analytics_outlined, size: 18, color: c.ink2),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Offline stats: Mastery, streaks, and today\'s topics still update on your device without internet. Connect anytime to sync.',
                            style: PPType.body(context, size: 12.5, color: c.ink2, height: 1.4),
                          ),
                        ),
                      ]),
                    ),
                  ],
                ),
                  ),
                ),
              ),
            ]),
          ),
        );
      },
    );
  }

  Widget _badge(BuildContext context, PPColors c, IconData icon, String label) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: c.paper,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: c.line),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 13, color: c.accent),
          const SizedBox(width: 4),
          Text(label, style: PPType.body(context, size: 11.5, weight: FontWeight.w500, color: c.ink)),
        ]),
      );

  Widget _statTile(BuildContext context, PPColors c, String value, String label) => Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
          decoration: BoxDecoration(
            color: c.surface2,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(children: [
            Text(value, style: PPType.display(context, size: 17, weight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(label, style: PPType.body(context, size: 11, color: c.muted)),
          ]),
        ),
      );

  Widget _toggleLine(BuildContext context, PPColors c, String title, String sub, bool val, ValueChanged<bool>? onChanged) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: PPType.body(context, size: 13.5, weight: FontWeight.w500)),
              Text(sub, style: PPType.body(context, size: 11.5, color: c.muted)),
            ]),
          ),
          Switch(value: val, onChanged: onChanged),
        ]),
      );
}

/// Configurable Notifications & Cloud AI Coach settings page.
/// Tone stays calm & gentle automatically (never exposed as intensity tiers);
/// online alerts are written dynamically by PaperPilot Cloud AI, while offline
/// falls back cleanly to a simple study reminder.
class NotificationsSettingsPage extends StatefulWidget {
  const NotificationsSettingsPage({super.key});

  @override
  State<NotificationsSettingsPage> createState() => _NotificationsSettingsPageState();
}

class _NotificationsSettingsPageState extends State<NotificationsSettingsPage> with WidgetsBindingObserver {
  bool _sendingTest = false;
  bool _schedulingBgTest = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NotificationService.instance.refreshDevicePowerState();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      NotificationService.instance.refreshDevicePowerState();
    }
  }

  Future<void> _pickTime(NotificationService ns) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: ns.prefs.reminderHour, minute: ns.prefs.reminderMinute),
    );
    if (picked != null) {
      await ns.updatePrefs(ns.prefs.copyWith(reminderHour: picked.hour, reminderMinute: picked.minute));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final s = context.read<AppState>();
    return ListenableBuilder(
      listenable: NotificationService.instance,
      builder: (context, _) {
        final ns = NotificationService.instance;
        final p = ns.prefs;

        return Scaffold(
          body: SafeArea(
            child: Column(children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 16, 4),
                    child: Row(children: [
                      IconButton(tooltip: 'Back', onPressed: () => Navigator.pop(context), icon: PPIcon('arrow-left', size: 22, color: c.ink)),
                      Expanded(
                        child: Text(
                          'Notifications',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: PPType.display(context, size: 20, weight: FontWeight.w600),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
              Expanded(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
                      children: [
                    // Master toggle
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      decoration: BoxDecoration(
                        color: c.paper,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: c.line),
                      ),
                      child: Row(children: [
                        Icon(p.enabled ? Icons.notifications_active_rounded : Icons.notifications_off_outlined, size: 22, color: p.enabled ? c.accent : c.muted),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('Enable notifications', style: PPType.body(context, size: 15, weight: FontWeight.w600)),
                            Text(
                              p.enabled
                                  ? (ns.scheduledCount > 0
                                      ? '${ns.scheduledCount} reminders scheduled'
                                      : 'Smart reminders online · basic offline')
                                  : 'All notifications muted',
                              style: PPType.body(context, size: 12.5, color: c.muted),
                            ),
                          ]),
                        ),
                        Switch(
                          value: p.enabled,
                          onChanged: (v) => ns.updatePrefs(p.copyWith(enabled: v)),
                        ),
                      ]),
                    ),

                    if (!ns.permissionGranted && p.enabled) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: c.warnSoft, borderRadius: BorderRadius.circular(12)),
                        child: Row(children: [
                          Expanded(
                            child: Text('Android notification permission is currently off.', style: PPType.body(context, size: 13, color: c.ink)),
                          ),
                          PPButton('Allow', height: 34, kind: BtnKind.primary, onPressed: () => ns.requestPermission()),
                        ]),
                      ),
                    ],

                    if (p.enabled && (!ns.exactAlarmsGranted || !ns.batteryUnrestricted || ns.isXiaomiDevice)) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: c.paper,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: (!ns.exactAlarmsGranted || !ns.batteryUnrestricted) ? c.warn.withValues(alpha: 0.55) : c.line),
                        ),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Row(children: [
                            Icon(
                              (!ns.exactAlarmsGranted || !ns.batteryUnrestricted) ? Icons.bolt_rounded : Icons.verified_outlined,
                              size: 18,
                              color: (!ns.exactAlarmsGranted || !ns.batteryUnrestricted) ? c.warn : c.ok,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                ns.isXiaomiDevice
                                    ? 'Xiaomi / HyperOS background delivery'
                                    : 'Background alarm reliability',
                                style: PPType.body(context, size: 14, weight: FontWeight.w600),
                              ),
                            ),
                          ]),
                          const SizedBox(height: 6),
                          Text(
                            ns.isXiaomiDevice
                                ? 'Xiaomi HyperOS & MIUI pause background alarms unless Exact Alarms, No Battery Restrictions, and Autostart are enabled.'
                                : 'Allow exact alarms and unrestricted battery so scheduled reminders wake up on time while the app is closed.',
                            style: PPType.body(context, size: 12.5, color: c.muted, height: 1.4),
                          ),
                          const SizedBox(height: 10),
                          Wrap(spacing: 8, runSpacing: 8, children: [
                            if (!ns.exactAlarmsGranted)
                              PPButton(
                                'Allow exact alarms',
                                height: 34,
                                kind: BtnKind.primary,
                                onPressed: () => ns.requestExactAlarms(),
                              ),
                            if (!ns.batteryUnrestricted)
                              PPButton(
                                'No battery restrictions',
                                height: 34,
                                kind: ns.exactAlarmsGranted ? BtnKind.primary : BtnKind.outline,
                                onPressed: () => ns.requestBatteryUnrestricted(),
                              ),
                            if (ns.isXiaomiDevice)
                              PPButton(
                                'Enable Autostart',
                                height: 34,
                                kind: BtnKind.outline,
                                onPressed: () => ns.openAutostartSettings(),
                              ),
                          ]),
                        ]),
                      ),
                    ],

                    const SizedBox(height: 20),

                    Opacity(
                      opacity: p.enabled ? 1.0 : 0.45,
                      child: IgnorePointer(
                        ignoring: !p.enabled,
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          const MonoLabel('Smart Reminders (Online)'),
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: c.paper,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: c.line),
                            ),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Row(children: [
                                Expanded(
                                  child: Row(children: [
                                    Flexible(
                                      child: Text('Personalized reminders', style: PPType.body(context, size: 14.5, weight: FontWeight.w600)),
                                    ),
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(999)),
                                      child: Text('CLOUD ONLY', style: PPType.mono(context, size: 9, color: c.accent)),
                                    ),
                                  ]),
                                ),
                                Switch(
                                  value: p.aiCoachArtifacts,
                                  onChanged: (v) => ns.updatePrefs(p.copyWith(aiCoachArtifacts: v)),
                                ),
                              ]),
                              const SizedBox(height: 4),
                              Text(
                                'Uses your recent mistakes and due cards to write tailored reminders when online.',
                                style: PPType.body(context, size: 12.5, color: c.muted, height: 1.4),
                              ),
                            ]),
                          ),

                          const SizedBox(height: 20),
                          const MonoLabel('Reminders'),
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                            decoration: BoxDecoration(
                              color: c.paper,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: c.line),
                            ),
                            child: Column(children: [
                              Row(children: [
                                Expanded(
                                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    Text('Daily study reminder', style: PPType.body(context, size: 14, weight: FontWeight.w500)),
                                    Text('One calm check-in to keep your study rhythm steady', style: PPType.body(context, size: 12, color: c.muted)),
                                  ]),
                                ),
                                Switch(
                                  value: p.streakReminder,
                                  onChanged: (v) => ns.updatePrefs(p.copyWith(streakReminder: v)),
                                ),
                              ]),
                              if (p.streakReminder) ...[
                                Divider(height: 1, color: c.line),
                                InkWell(
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: () => _pickTime(ns),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 10),
                                    child: Row(children: [
                                      Icon(Icons.schedule_rounded, size: 18, color: c.muted),
                                      const SizedBox(width: 8),
                                      Expanded(child: Text('Reminder time', style: PPType.body(context, size: 14))),
                                      Text(p.formattedTime, style: PPType.mono(context, size: 14, color: c.accent)),
                                      const SizedBox(width: 4),
                                      Icon(Icons.chevron_right_rounded, size: 18, color: c.muted),
                                    ]),
                                  ),
                                ),
                              ],
                              Divider(height: 1, color: c.line),
                              Row(children: [
                                Expanded(
                                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    Text('Flashcards due for review', style: PPType.body(context, size: 14, weight: FontWeight.w500)),
                                    Text('Remind when flashcards are due', style: PPType.body(context, size: 12, color: c.muted)),
                                  ]),
                                ),
                                Switch(
                                  value: p.flashcardReminders,
                                  onChanged: (v) => ns.updatePrefs(p.copyWith(flashcardReminders: v)),
                                ),
                              ]),
                              Divider(height: 1, color: c.line),
                              Row(children: [
                                Expanded(
                                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    Text('Morning study briefing', style: PPType.body(context, size: 14, weight: FontWeight.w500)),
                                    Text('08:15 check-in with today\'s focus topics', style: PPType.body(context, size: 12, color: c.muted)),
                                  ]),
                                ),
                                Switch(
                                  value: p.examBriefing,
                                  onChanged: (v) => ns.updatePrefs(p.copyWith(examBriefing: v)),
                                ),
                              ]),
                            ]),
                          ),

                          const SizedBox(height: 20),
                          const MonoLabel('Check it works'),
                          const SizedBox(height: 8),
                          PPButton(
                            'Send a test notification',
                            kind: BtnKind.outline,
                            expand: true,
                            busy: _sendingTest,
                            onPressed: () async {
                              setState(() => _sendingTest = true);
                              try {
                                final aiWritten = await ns.sendLiveTestNotification(s.api);
                                if (context.mounted) {
                                  toast(
                                    context,
                                    aiWritten
                                        ? 'Test sent. Check your notifications.'
                                        : 'Test sent. Personal reminders start once you\'re online.',
                                  );
                                }
                              } finally {
                                if (mounted) setState(() => _sendingTest = false);
                              }
                            },
                          ),
                          if (kDebugMode) ...[
                          const SizedBox(height: 8),
                          PPButton(
                            'Test background alert (15s)',
                            kind: BtnKind.soft,
                            expand: true,
                            busy: _schedulingBgTest,
                            onPressed: () async {
                              setState(() => _schedulingBgTest = true);
                              try {
                                await ns.scheduleBackgroundTest(s.api, delaySeconds: 15);
                                if (context.mounted) {
                                  toast(context, 'Scheduled for 15s — lock screen or switch apps to verify!');
                                }
                              } finally {
                                if (mounted) setState(() => _schedulingBgTest = false);
                              }
                            },
                          ),
                          ],
                        ]),
                      ),
                    ),
                  ],
                ),
                  ),
                ),
              ),
            ]),
          ),
        );
      },
    );
  }
}
