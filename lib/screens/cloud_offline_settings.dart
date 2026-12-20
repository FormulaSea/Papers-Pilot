import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

/// Offline downloads and sync management page.
class OfflineVaultPage extends StatefulWidget {
  const OfflineVaultPage({super.key});

  @override
  State<OfflineVaultPage> createState() => _OfflineVaultPageState();
}

class _OfflineVaultPageState extends State<OfflineVaultPage> {
  static const MethodChannel _deviceChannel = MethodChannel('org.paperpilot/device_power');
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

  /// Checks Android's `ConnectivityManager.isActiveNetworkMetered` (catches both mobile data and
  /// mobile hotspots). On unmetered Wi-Fi proceeds immediately; on metered connections asks once.
  Future<bool> _confirmIfMetered(BuildContext context, {String label = 'this offline download'}) async {
    if (kIsWeb || !Platform.isAndroid) return true;
    var metered = false;
    var cellular = false;
    try {
      final raw = await _deviceChannel.invokeMethod<dynamic>('networkInfo');
      if (raw is Map) {
        metered = raw['metered'] == true;
        cellular = raw['cellular'] == true;
      }
    } catch (_) {
      return true;
    }
    if (!metered && !cellular) return true;
    if (!context.mounted) return false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: PPColors.of(ctx).bg,
        title: const Text('Wi-Fi recommended'),
        content: Text(
          'You\'re on mobile data or a hotspot. Download $label now?',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Download anyway')),
        ],
      ),
    );
    return ok == true;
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
        final isDownloaded = meta.hasData;
        final isFull = meta.complete;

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
                          'Offline downloads',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: PPType.display(context, size: 20, weight: FontWeight.w600),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: online ? c.okSoft : c.warnSoft,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Container(width: 6, height: 6, decoration: BoxDecoration(color: online ? c.ok : c.warn, shape: BoxShape.circle)),
                          const SizedBox(width: 5),
                          Text(
                            online ? 'Online' : 'Offline',
                            style: PPType.mono(context, size: 10.5, color: online ? c.ok : c.warn),
                          ),
                        ]),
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
                        if (s.outboxCount > 0) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            decoration: BoxDecoration(
                              color: c.warnSoft,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(children: [
                              Expanded(
                                child: Text(
                                  '${s.outboxCount} change${s.outboxCount == 1 ? '' : 's'} waiting to sync',
                                  style: PPType.body(context, size: 13, weight: FontWeight.w600, color: c.ink),
                                ),
                              ),
                              PPButton(
                                'Sync now',
                                height: 34,
                                kind: BtnKind.primary,
                                onPressed: () async {
                                  final n = await s.drainOutbox(force: true);
                                  if (context.mounted) {
                                    toast(context, n > 0 ? 'Synced $n change${n == 1 ? '' : 's'}' : 'Still offline');
                                  }
                                },
                              ),
                            ]),
                          ),
                          const SizedBox(height: 14),
                        ],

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
                                  Row(children: [
                                    Icon(
                                      isDownloaded ? Icons.check_circle_rounded : Icons.download_for_offline_outlined,
                                      size: 18,
                                      color: isDownloaded ? c.ok : c.muted,
                                    ),
                                    const SizedBox(width: 7),
                                    Expanded(
                                      child: Text(
                                        isFull
                                            ? 'All subjects downloaded'
                                            : (isDownloaded ? 'Downloaded for your subjects' : 'Not downloaded'),
                                        style: PPType.body(context, size: 15.5, weight: FontWeight.w600),
                                      ),
                                    ),
                                  ]),
                                  const SizedBox(height: 3),
                                  Text(
                                    meta.downloadedAt != null
                                        ? 'Updated ${dmy(meta.downloadedAt!.toIso8601String())} · ${_fmtBytes(vault.storageBytes)}'
                                        : 'Save questions, markschemes, and note PDFs to this device.',
                                    style: PPType.body(context, size: 12.5, color: c.muted, height: 1.35),
                                  ),
                                ]),
                              ),
                            ]),

                            if (isDownloaded) ...[
                              const SizedBox(height: 14),
                              Row(children: [
                                _statTile(context, c, '${meta.questionCount}', 'Questions'),
                                const SizedBox(width: 8),
                                _statTile(context, c, '${meta.pdfCount}', 'Note PDFs'),
                                const SizedBox(width: 8),
                                _statTile(context, c, '${meta.mediaCount}', 'Diagrams'),
                                const SizedBox(width: 8),
                                _statTile(context, c, '${meta.conceptCount}', 'Cards'),
                              ]),
                            ],

                            if (s.user != null && s.user!.subjects.isNotEmpty) ...[
                              const SizedBox(height: 14),
                              Divider(height: 1, color: c.line),
                              const SizedBox(height: 12),
                              const MonoLabel('By subject'),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final sp in s.user!.subjects)
                                    Builder(builder: (ctx) {
                                      final pinned = meta.pinnedSubjects.contains(sp.subject);
                                      final busySubj = vault.running && vault.activeSubjectPin == sp.subject;
                                      return Container(
                                        decoration: BoxDecoration(
                                          color: pinned ? c.surface2 : c.surface2,
                                          borderRadius: BorderRadius.circular(10),
                                          border: Border.all(color: pinned ? c.ok.withValues(alpha: 0.35) : c.line),
                                        ),
                                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                                          Flexible(
                                            child: InkWell(
                                              borderRadius: BorderRadius.circular(10),
                                              onTap: (vault.running || pinned)
                                                  ? null
                                                  : () async {
                                                      if (!await _confirmIfMetered(context, label: shortSubject(sp.subject))) return;
                                                      final ok = await vault.pinSubjectOffline(
                                                        user: s.user,
                                                        subjectName: sp.subject,
                                                        includeNotePdfs: _includeNotePdfs,
                                                      );
                                                      if (context.mounted && ok) {
                                                        toast(context, '${shortSubject(sp.subject)} downloaded');
                                                      }
                                                    },
                                              child: Padding(
                                                padding: EdgeInsets.fromLTRB(10, 7, pinned ? 4 : 10, 7),
                                                child: Row(mainAxisSize: MainAxisSize.min, children: [
                                                  Icon(
                                                    busySubj
                                                        ? Icons.downloading_rounded
                                                        : (pinned ? Icons.check_circle_rounded : Icons.download_for_offline_outlined),
                                                    size: 15,
                                                    color: pinned ? c.ok.withValues(alpha: 0.78) : c.ink2,
                                                  ),
                                                  const SizedBox(width: 6),
                                                  Flexible(
                                                    child: Text(
                                                      '${shortSubject(sp.subject)} ${sp.level}',
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: PPType.body(
                                                        context,
                                                        size: 12.5,
                                                        weight: FontWeight.w600,
                                                        color: pinned ? c.muted : c.ink,
                                                      ),
                                                    ),
                                                  ),
                                                ]),
                                              ),
                                            ),
                                          ),
                                          if (pinned)
                                            Opacity(
                                              opacity: vault.running ? 0.25 : 0.45,
                                              child: InkWell(
                                                borderRadius: BorderRadius.circular(8),
                                                onTap: vault.running
                                                    ? null
                                                    : () async {
                                                        if (!await _confirmIfMetered(context, label: 're-downloading ${shortSubject(sp.subject)}')) return;
                                                        final ok = await vault.pinSubjectOffline(
                                                          user: s.user,
                                                          subjectName: sp.subject,
                                                          includeNotePdfs: _includeNotePdfs,
                                                          forceRedownloadPdfs: true,
                                                        );
                                                        if (context.mounted && ok) {
                                                          toast(context, '${shortSubject(sp.subject)} re-downloaded');
                                                        }
                                                      },
                                                child: Padding(
                                                  padding: const EdgeInsets.fromLTRB(4, 6, 8, 6),
                                                  child: Tooltip(
                                                    message: 'Force re-download ${shortSubject(sp.subject)}',
                                                    child: Icon(Icons.refresh_rounded, size: 14, color: c.ink),
                                                  ),
                                                ),
                                              ),
                                            ),
                                        ]),
                                      );
                                    }),
                                ],
                              ),
                            ],

                            const SizedBox(height: 14),
                            Divider(height: 1, color: c.line),
                            const SizedBox(height: 6),
                            _toggleLine(
                              context,
                              'Question & markscheme images',
                              _includeImages,
                              vault.running ? null : (v) => setState(() => _includeImages = v),
                            ),
                            _toggleLine(
                              context,
                              'Revision note PDFs',
                              _includeNotePdfs,
                              vault.running ? null : (v) => setState(() => _includeNotePdfs = v),
                            ),
                            _toggleLine(
                              context,
                              'Include all IB subjects',
                              _includeAllSubjects,
                              vault.running ? null : (v) => setState(() => _includeAllSubjects = v),
                            ),

                            if (vault.running) ...[
                              const SizedBox(height: 12),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(999),
                                child: LinearProgressIndicator(
                                  value: vault.downloadedBytes == 0 && vault.progress <= 0.05 ? null : vault.progress.clamp(0.02, 1.0),
                                  minHeight: 6,
                                  backgroundColor: c.surface2,
                                  valueColor: AlwaysStoppedAnimation(c.accent),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(children: [
                                Expanded(
                                  child: Text(vault.stage, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 12.5, color: c.ink2)),
                                ),
                                const SizedBox(width: 8),
                                Text('${(vault.progress * 100).round()}%', style: PPType.mono(context, size: 12, color: c.ink, weight: FontWeight.w600)),
                              ]),
                              if (vault.formattedSizeProgress.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Row(children: [
                                  Expanded(
                                    child: Text(
                                      vault.formattedSizeProgress,
                                      style: PPType.mono(context, size: 11.5, color: c.muted),
                                    ),
                                  ),
                                  if (vault.formattedSpeed.isNotEmpty)
                                    Text(
                                      vault.formattedSpeed,
                                      style: PPType.mono(context, size: 11.5, color: c.muted),
                                    ),
                                ]),
                              ],
                            ],

                            if (vault.error != null) ...[
                              const SizedBox(height: 10),
                              Text(vault.error!, style: PPType.body(context, size: 12.5, color: c.bad)),
                            ],

                            const SizedBox(height: 14),
                            if (vault.running)
                              PPButton(
                                'Cancel',
                                kind: BtnKind.outline,
                                expand: true,
                                onPressed: vault.cancel,
                              )
                            else if (!isDownloaded) ...[
                              PPButton(
                                'Quick download',
                                kind: BtnKind.primary,
                                expand: true,
                                onPressed: () async {
                                  if (!await _confirmIfMetered(context, label: 'quick download')) return;
                                  final ok = await vault.downloadCoreVault(user: s.user);
                                  if (context.mounted && ok) {
                                    toast(context, 'Downloaded (${_fmtBytes(vault.storageBytes)})');
                                  }
                                },
                              ),
                              const SizedBox(height: 8),
                              PPButton(
                                'Download all',
                                kind: BtnKind.outline,
                                expand: true,
                                onPressed: () async {
                                  if (!await _confirmIfMetered(context, label: 'downloading all offline files')) return;
                                  final ok = await vault.downloadFullVault(
                                    user: s.user,
                                    includeAllSubjects: _includeAllSubjects,
                                    includeImages: _includeImages,
                                    includeNotePdfs: _includeNotePdfs,
                                  );
                                  if (context.mounted && ok) {
                                    toast(context, 'Downloaded (${_fmtBytes(vault.storageBytes)})');
                                  }
                                },
                              ),
                            ] else ...[
                              Row(children: [
                                Expanded(
                                  child: Container(
                                    constraints: const BoxConstraints(minHeight: 44),
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                                    decoration: BoxDecoration(
                                      color: c.surface2,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(color: c.line),
                                    ),
                                    child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                                      Icon(Icons.check_circle_rounded, size: 16, color: c.ok.withValues(alpha: 0.82)),
                                      const SizedBox(width: 7),
                                      Flexible(
                                        child: Text(
                                          'Downloaded',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: PPType.body(context, size: 14, weight: FontWeight.w600, color: c.muted),
                                        ),
                                      ),
                                    ]),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Opacity(
                                  opacity: 0.46,
                                  child: IconButton(
                                    tooltip: 'Force re-download fresh offline files',
                                    onPressed: () async {
                                      if (!await _confirmIfMetered(context, label: 're-downloading offline files')) return;
                                      final ok = isFull
                                          ? await vault.downloadFullVault(
                                              user: s.user,
                                              includeAllSubjects: _includeAllSubjects,
                                              includeImages: _includeImages,
                                              includeNotePdfs: _includeNotePdfs,
                                              forceRedownloadPdfs: true,
                                            )
                                          : await vault.downloadCoreVault(user: s.user, forceRedownloadPdfs: true);
                                      if (context.mounted && ok) {
                                        toast(context, 'Re-downloaded fresh files (${_fmtBytes(vault.storageBytes)})');
                                      }
                                    },
                                    icon: Icon(Icons.refresh_rounded, size: 20, color: c.ink),
                                  ),
                                ),
                                const SizedBox(width: 2),
                                PPButton(
                                  'Clear',
                                  kind: BtnKind.ghost,
                                  onPressed: () async {
                                    final ok = await showDialog<bool>(
                                      context: context,
                                      builder: (ctx) => AlertDialog(
                                        backgroundColor: PPColors.of(ctx).bg,
                                        title: const Text('Clear offline downloads?'),
                                        content: const Text('Removes saved files from this device. Your account stays intact.'),
                                        actions: [
                                          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                                          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Clear')),
                                        ],
                                      ),
                                    );
                                    if (ok == true) {
                                      await vault.clearVault();
                                      if (context.mounted) toast(context, 'Cleared');
                                    }
                                  },
                                ),
                              ]),
                              if (!isFull) ...[
                                const SizedBox(height: 8),
                                PPButton(
                                  'Download all diagrams & subjects',
                                  kind: BtnKind.soft,
                                  expand: true,
                                  onPressed: () async {
                                    if (!await _confirmIfMetered(context, label: 'downloading all diagrams & subjects')) return;
                                    final ok = await vault.downloadFullVault(
                                      user: s.user,
                                      includeAllSubjects: _includeAllSubjects,
                                      includeImages: _includeImages,
                                      includeNotePdfs: _includeNotePdfs,
                                    );
                                    if (context.mounted && ok) {
                                      toast(context, 'Downloaded (${_fmtBytes(vault.storageBytes)})');
                                    }
                                  },
                                ),
                              ],
                            ],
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

  Widget _statTile(BuildContext context, PPColors c, String value, String label) => Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          decoration: BoxDecoration(
            color: c.surface2,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(children: [
            Text(value, style: PPType.display(context, size: 17, weight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 11, color: c.muted)),
          ]),
        ),
      );

  Widget _toggleLine(BuildContext context, String title, bool val, ValueChanged<bool>? onChanged) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Expanded(
            child: Text(title, style: PPType.body(context, size: 14, weight: FontWeight.w500)),
          ),
          Switch(value: val, onChanged: onChanged),
        ]),
      );
}

/// Notifications settings page.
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && NotificationService.instance.prefs.enabled) _maybeExplainExactAlarms();
    });
  }

  /// One-time explainer (Android 12+, exact alarms off). Declining keeps the slightly looser inexact alarms.
  Future<void> _maybeExplainExactAlarms() async {
    final ns = NotificationService.instance;
    if (!await ns.claimExactAlarmPrompt() || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: PPColors.of(ctx).bg,
        title: const Text('Exact reminder times?'),
        content: const Text(
          'Android only lets reminders ring at the exact minute if you allow "Alarms & reminders" for Studylantern. '
          'Without it, reminders can arrive a few minutes late. You can change this later in Notifications.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Not now')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Allow')),
        ],
      ),
    );
    if (ok == true) await ns.requestExactAlarms();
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

  Future<void> _pickMorningTime(NotificationService ns) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: ns.prefs.morningHour, minute: ns.prefs.morningMinute),
    );
    if (picked != null) {
      await ns.updatePrefs(ns.prefs.copyWith(morningHour: picked.hour, morningMinute: picked.minute));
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
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          decoration: BoxDecoration(
                            color: c.paper,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: c.line),
                          ),
                          child: Row(children: [
                            Icon(p.enabled ? Icons.notifications_active_rounded : Icons.notifications_off_outlined, size: 20, color: p.enabled ? c.accent : c.muted),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text('Allow notifications', style: PPType.body(context, size: 15, weight: FontWeight.w600)),
                                if (p.enabled)
                                  Text(p.scheduleSummary, style: PPType.body(context, size: 12, color: c.muted)),
                              ]),
                            ),
                            Switch(
                              value: p.enabled,
                              onChanged: (v) async {
                                await ns.updatePrefs(p.copyWith(enabled: v));
                                if (v && mounted) await _maybeExplainExactAlarms();
                              },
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
                                child: Text('Notification permission is off.', style: PPType.body(context, size: 13, color: c.ink)),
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
                                    ns.isXiaomiDevice ? 'Background delivery (Xiaomi)' : 'Background delivery',
                                    style: PPType.body(context, size: 14, weight: FontWeight.w600),
                                  ),
                                ),
                              ]),
                              const SizedBox(height: 6),
                              Text(
                                ns.isXiaomiDevice
                                    ? 'Enable Exact Alarms, Unrestricted Battery, and Autostart so reminders arrive on time.'
                                    : 'Allow exact alarms and unrestricted battery so reminders arrive while closed.',
                                style: PPType.body(context, size: 12.5, color: c.muted, height: 1.4),
                              ),
                              const SizedBox(height: 10),
                              Wrap(spacing: 8, runSpacing: 8, children: [
                                if (!ns.exactAlarmsGranted)
                                  PPButton('Exact alarms', height: 34, kind: BtnKind.primary, onPressed: () => ns.requestExactAlarms()),
                                if (!ns.batteryUnrestricted)
                                  PPButton(
                                    'Unrestricted battery',
                                    height: 34,
                                    kind: ns.exactAlarmsGranted ? BtnKind.primary : BtnKind.outline,
                                    onPressed: () => ns.requestBatteryUnrestricted(),
                                  ),
                                if (ns.isXiaomiDevice)
                                  PPButton('Autostart', height: 34, kind: BtnKind.outline, onPressed: () => ns.openAutostartSettings()),
                              ]),
                            ]),
                          ),
                        ],

                        const SizedBox(height: 18),

                        Opacity(
                          opacity: p.enabled ? 1.0 : 0.45,
                          child: IgnorePointer(
                            ignoring: !p.enabled,
                            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                              const MonoLabel('Schedule'),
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
                                        Text('Streak reminders', style: PPType.body(context, size: 14, weight: FontWeight.w500)),
                                        Text('At your time, then 22:00 and 23:15 if your streak is still open. Quiet once it is locked.',
                                            style: PPType.body(context, size: 12, color: c.muted)),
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
                                          Expanded(child: Text('Time', style: PPType.body(context, size: 14))),
                                          Text(p.formattedTime, style: PPType.mono(context, size: 14, color: c.accent)),
                                          const SizedBox(width: 4),
                                          Icon(Icons.chevron_right_rounded, size: 18, color: c.muted),
                                        ]),
                                      ),
                                    ),
                                  ],
                                  Divider(height: 1, color: c.line),
                                  Row(children: [
                                    Expanded(child: Text('Due flashcards', style: PPType.body(context, size: 14, weight: FontWeight.w500))),
                                    Switch(
                                      value: p.flashcardReminders,
                                      onChanged: (v) => ns.updatePrefs(p.copyWith(flashcardReminders: v)),
                                    ),
                                  ]),
                                  Divider(height: 1, color: c.line),
                                  Row(children: [
                                    Expanded(
                                      child: Text('Morning summary', style: PPType.body(context, size: 14, weight: FontWeight.w500)),
                                    ),
                                    Switch(
                                      value: p.examBriefing,
                                      onChanged: (v) => ns.updatePrefs(p.copyWith(examBriefing: v)),
                                    ),
                                  ]),
                                  if (p.examBriefing) ...[
                                    Divider(height: 1, color: c.line),
                                    InkWell(
                                      borderRadius: BorderRadius.circular(10),
                                      onTap: () => _pickMorningTime(ns),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(vertical: 10),
                                        child: Row(children: [
                                          Icon(Icons.wb_sunny_outlined, size: 18, color: c.muted),
                                          const SizedBox(width: 8),
                                          Expanded(child: Text('Morning time', style: PPType.body(context, size: 14))),
                                          Text(p.formattedMorningTime, style: PPType.mono(context, size: 14, color: c.accent)),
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
                                        Text('Personalized copy', style: PPType.body(context, size: 14, weight: FontWeight.w500)),
                                        Text('Based on weak topics when online', style: PPType.body(context, size: 12, color: c.muted)),
                                      ]),
                                    ),
                                    Switch(
                                      value: p.aiCoachArtifacts,
                                      onChanged: (v) => ns.updatePrefs(p.copyWith(aiCoachArtifacts: v)),
                                    ),
                                  ]),
                                ]),
                              ),

                              const SizedBox(height: 18),
                              const MonoLabel('Test'),
                              const SizedBox(height: 8),
                              PPButton(
                                'Send a test notification',
                                kind: BtnKind.outline,
                                expand: true,
                                busy: _sendingTest,
                                onPressed: () async {
                                  setState(() => _sendingTest = true);
                                  try {
                                    await ns.sendLiveTestNotification(s.api);
                                    if (context.mounted) toast(context, 'Test notification sent');
                                  } finally {
                                    if (mounted) setState(() => _sendingTest = false);
                                  }
                                },
                              ),
                              if (kDebugMode) ...[
                                const SizedBox(height: 8),
                                PPButton(
                                  'Test in 15s',
                                  kind: BtnKind.soft,
                                  expand: true,
                                  busy: _schedulingBgTest,
                                  onPressed: () async {
                                    setState(() => _schedulingBgTest = true);
                                    try {
                                      await ns.scheduleBackgroundTest(s.api, delaySeconds: 15);
                                      if (context.mounted) {
                                        toast(context, 'Scheduled in 15s');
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
