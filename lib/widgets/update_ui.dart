import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config.dart';
import '../core/updater.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import 'common.dart';
import 'icons.dart';
import 'lanterns.dart';

/// "Update available" card for the top of Today.
class UpdateCard extends StatelessWidget {
  const UpdateCard({super.key});

  @override
  Widget build(BuildContext context) {
    final u = context.watch<Updater>();
    if (!u.showCard) return const SizedBox.shrink();
    final c = PPColors.of(context);
    final l = u.latest!;
    final notesText = l.notesSince(kAppBuild);
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: PPCard(
        radius: 18,
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            PPIcon('download', size: 20, color: c.accent),
            const SizedBox(width: 10),
            Expanded(
              child: Text(u.required ? 'Update needed · ${l.version}' : 'Update available · ${l.version}',
                  style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.2)),
            ),
            if (!u.required)
              IconButton(tooltip: 'Not now', onPressed: u.dismiss, icon: PPIcon('close', size: 16, color: c.muted)),
          ]),
          if (notesText.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(30, 4, 8, 0),
              child: Text(notesText, maxLines: 6, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 13, color: c.ink2, height: 1.4)),
            ),
          const SizedBox(height: 12),
          Padding(padding: const EdgeInsets.only(right: 8), child: UpdateButton(info: l)),
        ]),
      ),
    );
  }
}

String _fmtApkBytes(int bytes) {
  if (bytes <= 0) return '';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// Update button with download progress and errors.
class UpdateButton extends StatelessWidget {
  final UpdateInfo info;
  const UpdateButton({super.key, required this.info});

  @override
  Widget build(BuildContext context) {
    final u = context.watch<Updater>();
    final c = PPColors.of(context);
    final resolvedSize = info.resolveForAbis(u.supportedAbis).size;
    final displayBytes = resolvedSize > 0 ? resolvedSize : info.size;
    final sizeText = _fmtApkBytes(displayBytes);
    final mb = sizeText.isNotEmpty ? ' · $sizeText' : '';
    if (u.phase == UpdatePhase.downloading) {
      final gotText = _fmtApkBytes(u.downloadedBytes);
      final totalText = _fmtApkBytes(u.totalBytes);
      final status = totalText.isNotEmpty
          ? 'Downloading… ${gotText.isNotEmpty ? gotText : '0 KB'} / $totalText · ${(u.progress * 100).round()}%'
          : (gotText.isNotEmpty ? 'Downloading… $gotText' : 'Downloading…');
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ThinBar(u.progress, color: c.accent),
        const SizedBox(height: 6),
        Text(status, style: PPType.body(context, size: 13, color: c.muted)),
      ]);
    }
    final ready = u.hasReadyApk;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
          child: PPButton(
            u.phase == UpdatePhase.installing
                ? 'Opening installer…'
                : (ready ? 'Install update · Ready' : 'Update now$mb'),
            kind: BtnKind.primary,
            icon: ready ? 'check' : 'download',
            expand: true,
            height: 48,
            busy: u.phase == UpdatePhase.installing,
            onPressed: () => u.install(),
          ),
        ),
        if (ready && u.phase != UpdatePhase.installing) ...[
          const SizedBox(width: 6),
          Opacity(
            opacity: 0.48,
            child: IconButton(
              tooltip: 'Re-download update file',
              onPressed: () => u.install(forceRedownload: true),
              icon: Icon(Icons.refresh_rounded, size: 20, color: c.ink),
            ),
          ),
        ],
      ]),
      if (u.error != null) ...[
        const SizedBox(height: 8),
        Text(u.error!, style: PPType.body(context, size: 13, color: c.bad, height: 1.35)),
        PPButton('Download in the browser instead', kind: BtnKind.ghost, onPressed: u.openInBrowser),
      ],
    ]);
  }
}

/// Shows the update full screen when the app opens and a newer version is out (Dec 2026).
/// A required update can't be closed. An optional one can, with "Not now", once per version.
/// Settings opens the same screen again.
class UpdateGate extends StatelessWidget {
  final Widget child;
  const UpdateGate({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final u = context.watch<Updater>();
    final show = u.showCard;
    // The app stays as it is underneath: the notice may arrive while something is being typed.
    return Stack(fit: StackFit.expand, children: [
      ExcludeFocus(excluding: show, child: TickerMode(enabled: !show, child: Offstage(offstage: show, child: child))),
      if (show) UpdateScreen(onClose: u.required ? null : u.dismiss),
    ]);
  }
}

/// The full-screen update page: a sky lantern, what's new, and the update button.
/// [onClose] is null for a required update (no way out but updating).
class UpdateScreen extends StatelessWidget {
  final VoidCallback? onClose;
  const UpdateScreen({super.key, this.onClose});

  /// Opens the update page over the current screen (from Settings).
  static Future<void> open(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (ctx) => UpdateScreen(onClose: () => Navigator.of(ctx).maybePop()),
      ));

  @override
  Widget build(BuildContext context) {
    final u = context.watch<Updater>();
    final c = PPColors.of(context);
    final l = u.latest;
    if (l == null) return Scaffold(backgroundColor: c.bg, body: const SizedBox.shrink());
    final required = onClose == null;
    final lines = l
        .notesSince(kAppBuild)
        .split('\n')
        .map((e) => e.trim().replaceFirst(RegExp(r'^[-•·]\s*'), ''))
        .where((e) => e.isNotEmpty)
        .toList();
    return PopScope(
      canPop: !required,
      child: Scaffold(
        backgroundColor: c.bg,
        body: SafeArea(
          child: LayoutBuilder(builder: (context, box) {
            // at most 460 wide, centred; at least the screen's height so the button sits at the bottom
            final side = math.max(24.0, (box.maxWidth - 460) / 2);
            return SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(side, 12, side, 20),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: math.max(0, box.maxHeight - 32)),
                child: IntrinsicHeight(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Row(children: [
                          Text(required ? 'UPDATE NEEDED' : 'NEW VERSION',
                              style: PPType.mono(context, size: 11.5, weight: FontWeight.w700, color: c.accent)),
                          const Spacer(),
                          if (!required)
                            IconButton(tooltip: 'Not now', onPressed: onClose, icon: PPIcon('close', size: 18, color: c.muted)),
                        ]),
                        const Spacer(),
                        const SizedBox(height: 12),
                        const Center(child: _LanternHalo()),
                        const SizedBox(height: 22),
                        Text(
                          required ? 'Please update Studylantern' : 'Studylantern ${l.version} is here',
                          textAlign: TextAlign.center,
                          style: PPType.display(context, size: 28, weight: FontWeight.w600).copyWith(height: 1.15),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          required
                              ? 'Version ${l.version} is needed to keep using the app. You have $kAppVersion.'
                              : 'You have $kAppVersion. Updating keeps your progress, cards and downloads.',
                          textAlign: TextAlign.center,
                          style: PPType.body(context, size: 15, color: c.muted, height: 1.4),
                        ),
                        if (lines.isNotEmpty) ...[
                          const SizedBox(height: 22),
                          PPCard(
                            radius: 18,
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                              Text("WHAT'S NEW", style: PPType.mono(context, size: 11, weight: FontWeight.w700, color: c.muted)),
                              const SizedBox(height: 10),
                              for (final line in lines)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    const Padding(padding: EdgeInsets.only(top: 4, right: 10), child: EmberDot(size: 10)),
                                    Expanded(child: Text(line, style: PPType.body(context, size: 14.5, color: c.ink2, height: 1.4))),
                                  ]),
                                ),
                            ]),
                          ),
                        ],
                        const Spacer(),
                        const SizedBox(height: 24),
                        UpdateButton(info: l),
                        if (!required) ...[
                          const SizedBox(height: 4),
                          PPButton('Not now', kind: BtnKind.ghost, onPressed: onClose),
                        ],
                      ]),
                    ),
              ),
            );
          }),
        ),
      ),
    );
  }
}

/// A sky lantern in a soft warm glow, for the top of the update page.
class _LanternHalo extends StatelessWidget {
  const _LanternHalo();
  @override
  Widget build(BuildContext context) => SizedBox(
        width: 176,
        height: 176,
        child: Stack(alignment: Alignment.center, children: [
          DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(colors: [
                LanternLight.glow.withValues(alpha: .34),
                LanternLight.glow.withValues(alpha: .10),
                LanternLight.glow.withValues(alpha: 0),
              ], stops: const [0, .55, 1]),
            ),
            child: const SizedBox.expand(),
          ),
          const SizedBox(width: 104, height: 132, child: SkyLantern()),
        ]),
      );
}
