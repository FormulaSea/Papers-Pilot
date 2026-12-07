import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config.dart';
import '../core/updater.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import 'common.dart';
import 'icons.dart';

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

/// Covers the app when this version is older than the minimum the newest release allows.
class RequiredUpdateGate extends StatelessWidget {
  final Widget child;
  const RequiredUpdateGate({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final u = context.watch<Updater>();
    if (!u.required) return child;
    final c = PPColors.of(context);
    final l = u.latest!;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                BrandMark(size: 56, tile: c.primary, plane: c.onPrimary, fold: c.brandFold),
                const SizedBox(height: 22),
                Text('Please update PaperPilot', textAlign: TextAlign.center, style: PPType.display(context, size: 24, weight: FontWeight.w600)),
                const SizedBox(height: 8),
                Text('Version ${l.version} is needed to keep using the app. You have $kAppVersion.',
                    textAlign: TextAlign.center, style: PPType.body(context, size: 15, color: c.muted)),
                if (l.notesSince(kAppBuild).isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text(l.notesSince(kAppBuild), textAlign: TextAlign.center, style: PPType.body(context, size: 14, color: c.ink2)),
                ],
                const SizedBox(height: 24),
                UpdateButton(info: l),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
