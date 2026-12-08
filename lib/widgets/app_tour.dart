import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../state/app_state.dart';
import '../state/nav.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import 'common.dart';
import 'icons.dart';

/// One step in the Mobile Interactive Tour.
class MobileTourStep {
  final String id;
  final String kicker;
  final String title;
  final String body;
  final String actionHint;
  final bool interactive;
  final int? targetTabIndex; // 0 Today, 1 Practice, 2 Notes, 3 You
  final int? autoNavTab;
  final int? autoPracticeSubtab;

  const MobileTourStep({
    required this.id,
    required this.kicker,
    required this.title,
    required this.body,
    this.actionHint = '',
    this.interactive = false,
    this.targetTabIndex,
    this.autoNavTab,
    this.autoPracticeSubtab,
  });
}

/// Global controller for PaperPilot Mobile's zero-mutation Interactive App Tour.
class AppTourController extends ChangeNotifier {
  AppTourController._();
  static final AppTourController instance = AppTourController._();

  static const _kPromptPrefix = 'pp_mobile_tour_prompt_v1:';

  bool active = false;
  bool welcomeVisible = false;
  int stepIndex = 0;

  int? _savedTab;
  int? _savedPracticeTab;
  PPTheme? _savedTheme;
  NavController? _nav;
  AppState? _app;

  static const List<MobileTourStep> steps = [
    MobileTourStep(
      id: 'today',
      kicker: 'TODAY',
      title: 'Start with Next up',
      body: 'Next up is the topic to practise now, picked from your study plan and your weakest topics. Tap its button to begin.',
      targetTabIndex: 0,
      autoNavTab: 0,
    ),
    MobileTourStep(
      id: 'practice_tap',
      kicker: 'PRACTICE',
      title: 'Answer, then mark yourself',
      body: 'After each question, open the markscheme and mark it Got it, Partly or Review again. Missed questions come back in Mistake drill.',
      actionHint: 'Tap Practice to continue',
      interactive: true,
      targetTabIndex: 1,
    ),
    MobileTourStep(
      id: 'booklet',
      kicker: 'DATA BOOKLET',
      title: 'The data booklet is one tap away',
      body: 'In Physics, Chemistry and Maths AA questions, the tab on the right edge opens the official IB data and formula booklet.',
      autoNavTab: 1,
      autoPracticeSubtab: 0,
    ),
    MobileTourStep(
      id: 'flashcards',
      kicker: 'CONCEPT CARDS',
      title: 'Review a few cards a day',
      body: 'Cards come from the revision notes. "Due only" shows the ones to review today.',
      autoNavTab: 1,
      autoPracticeSubtab: 1,
    ),
    MobileTourStep(
      id: 'packs',
      kicker: 'PACKS',
      title: 'Make a practice pack',
      body: 'Pick topics and get an A4 PDF of questions and markschemes, made on your phone. It works offline too.',
      autoNavTab: 1,
      autoPracticeSubtab: 2,
    ),
    MobileTourStep(
      id: 'notes_tap',
      kicker: 'NOTES',
      title: 'Your notes shelf',
      body: 'Each topic is a notebook. Its colour shows how well you know it, and a ribbon marks where you stopped reading.',
      actionHint: 'Tap Notes to continue',
      interactive: true,
      targetTabIndex: 2,
    ),
    MobileTourStep(
      id: 'you_tap',
      kicker: 'YOU',
      title: 'Progress and settings',
      body: 'You shows your topic map, streak and settings. You can replay this tour from Settings.',
      actionHint: 'Tap You to continue',
      interactive: true,
      targetTabIndex: 3,
    ),
    MobileTourStep(
      id: 'finale',
      kicker: 'ALL SET',
      title: 'You\'re ready',
      body: 'Nothing you tapped during the tour was saved. The Getting started list on Today covers your first ten minutes.',
    ),
  ];

  MobileTourStep get currentStep => steps[stepIndex.clamp(0, steps.length - 1)];

  void attach(AppState app, NavController nav) {
    _app = app;
    _nav = nav;
  }

  void detach(NavController nav) {
    if (_nav == nav) {
      if (active) stop(completed: false, restoreNav: false);
      _nav = null;
    }
  }

  String _promptKey(AppState app) {
    final u = app.user;
    final slug = (u?.username.isNotEmpty == true ? u!.username : '${u?.id ?? ''}').trim().toLowerCase();
    return slug.isEmpty ? '' : '$_kPromptPrefix$slug';
  }

  Future<void> maybePromptFirstLogin(AppState app) async {
    if (active || welcomeVisible || app.user == null) return;
    // Do not auto-interrupt automated widget tests unless explicitly requested.
    if (WidgetsBinding.instance.runtimeType.toString().contains('Test')) return;
    final key = _promptKey(app);
    if (key.isEmpty) return;
    // Seen on any device (synced like the website) or on this one: never again.
    if (asBool(app.onboarding['welcome_seen'])) return;
    try {
      final p = await SharedPreferences.getInstance();
      if (p.getBool(key) == true) {
        app.setOnboarding({'welcome_seen': true});
        return;
      }
    } catch (_) {
      return;
    }
    // Students who used PaperPilot before never get it.
    final created = DateTime.tryParse(asStr(app.user?.raw['created_at']));
    final returning = app.lastNote.isNotEmpty || (created != null && DateTime.now().difference(created).inDays >= 2);
    if (returning) {
      app.setOnboarding({'welcome_seen': true});
      unawaited(_markPromptSeen());
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 650));
    if (active || welcomeVisible || _app == null || _app!.user == null) return;
    welcomeVisible = true;
    // Marked seen as soon as it appears, everywhere.
    app.setOnboarding({'welcome_seen': true});
    unawaited(_markPromptSeen());
    notifyListeners();
  }

  Future<void> _markPromptSeen() async {
    final app = _app;
    if (app == null) return;
    final key = _promptKey(app);
    if (key.isEmpty) return;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(key, true);
    } catch (_) {}
  }

  void dismissWelcome() {
    if (!welcomeVisible) return;
    welcomeVisible = false;
    unawaited(_markPromptSeen());
    notifyListeners();
  }

  void start() {
    welcomeVisible = false;
    unawaited(_markPromptSeen());
    if (active) return;
    final nav = _nav;
    final app = _app;
    _savedTab = nav?.index;
    _savedPracticeTab = nav?.practiceTab;
    _savedTheme = app?.theme;

    Api.tourSandboxActive = true;
    app?.setTourSandbox(true);
    active = true;
    stepIndex = 0;
    _applyStepNav(steps[0]);
    notifyListeners();
  }

  void _applyStepNav(MobileTourStep st) {
    final nav = _nav;
    if (nav == null) return;
    if (st.autoPracticeSubtab != null) {
      nav.goPractice(st.autoPracticeSubtab!);
    } else if (st.autoNavTab != null && nav.index != st.autoNavTab) {
      nav.go(st.autoNavTab!);
    }
  }

  void goStep(int idx) {
    if (!active) return;
    if (idx < 0) return;
    if (idx >= steps.length) {
      stop(completed: true);
      return;
    }
    stepIndex = idx;
    _applyStepNav(steps[stepIndex]);
    notifyListeners();
  }

  void next() => goStep(stepIndex + 1);
  void prev() => goStep(stepIndex - 1);

  /// Called by AppShell when the student taps one of the 4 nav tabs while the tour is active.
  void notifyTabTapped(int tabIdx) {
    if (!active) return;
    final st = currentStep;
    if (st.interactive && st.targetTabIndex == tabIdx) {
      HapticFeedback.selectionClick();
      Future<void>.delayed(const Duration(milliseconds: 260), () {
        if (active && currentStep.id == st.id) {
          next();
        }
      });
    }
  }

  void stop({bool completed = false, bool restoreNav = true}) {
    if (!active && !welcomeVisible) return;
    active = false;
    welcomeVisible = false;
    Api.tourSandboxActive = false;
    final app = _app;
    final nav = _nav;
    app?.setTourSandbox(false);

    if (restoreNav && nav != null) {
      if (_savedPracticeTab != null) nav.practiceTab = _savedPracticeTab!;
      if (_savedTab != null) nav.go(_savedTab!);
    }
    if (_savedTheme != null && app != null && app.theme != _savedTheme) {
      app.setTheme(_savedTheme!);
    }
    _savedTab = null;
    _savedPracticeTab = null;
    _savedTheme = null;
    notifyListeners();
  }
}

/// Wraps [AppShell] with the First-Login Welcome prompt and Spotlight Interactive Tour overlay.
class AppTourOverlay extends StatefulWidget {
  final Widget child;
  final List<GlobalKey> tabKeys;

  const AppTourOverlay({
    super.key,
    required this.child,
    required this.tabKeys,
  });

  @override
  State<AppTourOverlay> createState() => _AppTourOverlayState();
}

class _AppTourOverlayState extends State<AppTourOverlay> {
  Rect? _holeRect;

  Rect? _measureTab(int? idx) {
    if (idx == null || idx < 0 || idx >= widget.tabKeys.length) return null;
    final ctx = widget.tabKeys[idx].currentContext;
    if (ctx == null) return null;
    final box = ctx.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return null;
    final pos = box.localToGlobal(Offset.zero);
    return Rect.fromLTWH(pos.dx - 4, pos.dy - 4, box.size.width + 8, box.size.height + 8);
  }

  void _refreshHole() {
    final ctl = AppTourController.instance;
    if (!ctl.active) return;
    final next = _measureTab(ctl.currentStep.targetTabIndex);
    if (next != _holeRect && mounted) {
      setState(() => _holeRect = next);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppTourController.instance,
      builder: (context, _) {
        final ctl = AppTourController.instance;
        if (ctl.active) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _refreshHole());
        }
        final interceptBack = ctl.active || ctl.welcomeVisible;
        return PopScope(
          canPop: !interceptBack,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            if (ctl.active) {
              ctl.stop(completed: false);
            } else if (ctl.welcomeVisible) {
              ctl.dismissWelcome();
            }
          },
          child: Stack(
            children: [
              widget.child,
              if (ctl.welcomeVisible && !ctl.active) _buildWelcomePrompt(context, ctl),
              if (ctl.active) _buildActiveTour(context, ctl),
            ],
          ),
        );
      },
    );
  }

  String _firstName(AppTourController ctl) {
    final n = (ctl._app?.user?.name ?? '').trim();
    return n.isEmpty ? 'there' : n.split(RegExp(r'\s+')).first;
  }

  Widget _buildWelcomePrompt(BuildContext context, AppTourController ctl) {
    final c = PPColors.of(context);
    final sz = MediaQuery.sizeOf(context);
    final compact = sz.height < 520;
    return Positioned.fill(
      child: Material(
        color: Colors.black.withValues(alpha: 0.68),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(compact ? 12 : 20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Container(
                  padding: EdgeInsets.all(compact ? 16 : 22),
                  decoration: BoxDecoration(
                    color: c.paper,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: c.line2),
                    boxShadow: [
                      BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 36, offset: const Offset(0, 14)),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(children: [
                        BrandMark(size: 30, tile: c.primary, plane: c.onPrimary, fold: c.brandFold),
                        const SizedBox(width: 10),
                        Expanded(
                          child: MonoLabel('Welcome to PaperPilot', color: c.accent),
                        ),
                        IconButton(
                          tooltip: 'Close',
                          visualDensity: VisualDensity.compact,
                          onPressed: ctl.dismissWelcome,
                          icon: Icon(Icons.close_rounded, size: 19, color: c.muted),
                        ),
                      ]),
                      const SizedBox(height: 8),
                      Text(
                        'Hi ${(_firstName(ctl))}. Let\'s do your first ten minutes together.',
                        style: PPType.display(context, size: compact ? 19 : 22, weight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'A short walk through Today, Practice, Notes and You. Then the Getting started list on Today takes it from there.',
                        style: PPType.body(context, size: 13.5, color: c.ink2, height: 1.45),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                        decoration: BoxDecoration(
                          color: c.surface2,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: c.line),
                        ),
                        child: Row(children: [
                          Icon(Icons.verified_user_outlined, size: 16, color: c.ok),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Nothing you tap during the tour is saved.',
                              style: PPType.body(context, size: 12, color: c.ink2),
                            ),
                          ),
                        ]),
                      ),
                      const SizedBox(height: 14),
                      // Primary visually elevated option: Start Interactive Tour
                      Material(
                        color: c.primary,
                        borderRadius: BorderRadius.circular(14),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () {
                            HapticFeedback.selectionClick();
                            ctl.start();
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                            child: Row(children: [
                              Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: c.onPrimary.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(9),
                                ),
                                child: Icon(Icons.explore_rounded, size: 19, color: c.onPrimary),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(
                                    'Let\'s start',
                                    style: PPType.body(context, size: 14.5, weight: FontWeight.w700, color: c.onPrimary),
                                  ),
                                  Text(
                                    'About a minute. Skip any time.',
                                    style: PPType.body(context, size: 12, color: c.onPrimary.withValues(alpha: 0.82)),
                                  ),
                                ]),
                              ),
                              Icon(Icons.arrow_forward_rounded, size: 18, color: c.onPrimary),
                            ]),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      // Secondary clean option: Explore on my own
                      Material(
                        color: c.surface2,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(color: c.line2),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: ctl.dismissWelcome,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            child: Row(children: [
                              Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: c.paper,
                                  borderRadius: BorderRadius.circular(9),
                                  border: Border.all(color: c.line),
                                ),
                                child: Icon(Icons.bolt_rounded, size: 18, color: c.ink2),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(
                                    'Not now',
                                    style: PPType.body(context, size: 14, weight: FontWeight.w600, color: c.ink),
                                  ),
                                  Text(
                                    'Replay it any time: Settings → First steps guide',
                                    style: PPType.body(context, size: 11.5, color: c.muted),
                                  ),
                                ]),
                              ),
                            ]),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildActiveTour(BuildContext context, AppTourController ctl) {
    final c = PPColors.of(context);
    final sz = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    final shortLandscape = sz.height < 480;
    final st = ctl.currentStep;
    final isLast = ctl.stepIndex == AppTourController.steps.length - 1;
    final hole = _holeRect;

    // Position the floating Tour Coach card cleanly without covering the spotlighted target
    final Alignment cardAlign;
    EdgeInsets cardMargin;
    final holeIsLeftRail = hole != null &&
        hole.right < sz.width * 0.32 &&
        hole.center.dy < sz.height * 0.85 &&
        sz.width >= 600;
    if (hole == null) {
      cardAlign = Alignment.center;
      cardMargin = EdgeInsets.fromLTRB(16, pad.top + 16, 16, pad.bottom + 16);
    } else if (holeIsLeftRail) {
      cardAlign = Alignment.center;
      cardMargin = EdgeInsets.fromLTRB(math.max(96.0, hole.right + 16), pad.top + 16, 20, pad.bottom + 16);
    } else {
      final holeNearBottom = hole.center.dy > sz.height * 0.55;
      cardAlign = holeNearBottom ? Alignment.bottomCenter : Alignment.topCenter;
      if (holeNearBottom) {
        final clearance = math.max(pad.bottom + 72.0, sz.height - hole.top + 12.0);
        cardMargin = EdgeInsets.fromLTRB(12, pad.top + 12, 12, math.min(clearance, sz.height * 0.42));
      } else {
        cardMargin = EdgeInsets.fromLTRB(12, math.min(hole.bottom + 12.0, sz.height * 0.42), 12, pad.bottom + 16);
      }
    }

    return Positioned.fill(
      child: Stack(
        children: [
          // 1. Visual blackout with animated cutout hole + strict hit-test barrier outside the hole
          Positioned.fill(
            child: _SpotlightHitBarrier(
              allowRect: hole,
              child: CustomPaint(
                painter: _SpotlightPainter(
                  hole: hole,
                  ringColor: c.accent,
                  scrimColor: Colors.black.withValues(alpha: 0.76),
                ),
              ),
            ),
          ),
          // 2. Floating Tour Coach Card (always interactive, responsive across every device size)
          Align(
            alignment: cardAlign,
            child: Padding(
              padding: cardMargin,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: 420,
                  maxHeight: shortLandscape ? sz.height * 0.72 : sz.height * 0.52,
                ),
                child: Material(
                  color: c.paper,
                  elevation: 16,
                  shadowColor: Colors.black.withValues(alpha: 0.5),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                    side: BorderSide(color: c.line2),
                  ),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(16, shortLandscape ? 11 : 15, 16, shortLandscape ? 10 : 14),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(children: [
                          Expanded(child: MonoLabel(st.kicker, size: 10.5, color: c.accent)),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: c.okSoft,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text('Sandbox', style: PPType.mono(context, size: 9.5, weight: FontWeight.w600, color: c.ok)),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${ctl.stepIndex + 1} / ${AppTourController.steps.length}',
                            style: PPType.mono(context, size: 11, color: c.muted),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            tooltip: 'End tour',
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints.tightFor(width: 40, height: 40),
                            onPressed: () => ctl.stop(completed: false),
                            icon: Icon(Icons.close_rounded, size: 17, color: c.muted),
                          ),
                        ]),
                        const SizedBox(height: 6),
                        _TourRouteBar(index: ctl.stepIndex),
                        SizedBox(height: shortLandscape ? 8 : 11),
                        Flexible(
                          child: SingleChildScrollView(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(st.title, style: PPType.display(context, size: shortLandscape ? 15.5 : 17.5, weight: FontWeight.w700)),
                                const SizedBox(height: 6),
                                Text(st.body, style: PPType.body(context, size: shortLandscape ? 12.5 : 13.5, color: c.ink2, height: 1.45)),
                                if (st.interactive && st.actionHint.isNotEmpty) ...[
                                  const SizedBox(height: 9),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                    decoration: BoxDecoration(
                                      color: c.accent.withValues(alpha: 0.13),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(color: c.accent.withValues(alpha: 0.35)),
                                    ),
                                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                                      Container(width: 7, height: 7, decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle)),
                                      const SizedBox(width: 7),
                                      Flexible(
                                        child: Text(
                                          st.actionHint,
                                          style: PPType.body(context, size: 12, weight: FontWeight.w600, color: c.accent),
                                        ),
                                      ),
                                    ]),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        SizedBox(height: shortLandscape ? 8 : 12),
                        Divider(height: 1, color: c.line),
                        SizedBox(height: shortLandscape ? 8 : 10),
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (ctl.stepIndex > 0)
                              PPButton('Back', kind: BtnKind.ghost, height: 34, onPressed: ctl.prev)
                            else
                              const SizedBox.shrink(),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (!isLast)
                                  PPButton('Skip', kind: BtnKind.ghost, height: 34, onPressed: ctl.next),
                                PPButton(
                                  isLast ? 'Finish' : (st.interactive ? 'Continue' : 'Next'),
                                  kind: BtnKind.primary,
                                  height: 34,
                                  onPressed: isLast
                                      ? () {
                                          ctl.stop(completed: true);
                                          toast(context, 'Tour complete — ready to study!');
                                        }
                                      : ctl.next,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SpotlightPainter extends CustomPainter {
  final Rect? hole;
  final Color ringColor;
  final Color scrimColor;

  _SpotlightPainter({required this.hole, required this.ringColor, required this.scrimColor});

  @override
  void paint(Canvas canvas, Size size) {
    final full = Path()..addRect(Offset.zero & size);
    if (hole != null) {
      final rr = RRect.fromRectAndRadius(hole!, const Radius.circular(14));
      full.addRRect(rr);
      full.fillType = PathFillType.evenOdd;
      canvas.drawPath(full, Paint()..color = scrimColor);
      canvas.drawRRect(
        rr,
        Paint()
          ..color = ringColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(hole!.inflate(3.5), const Radius.circular(17)),
        Paint()
          ..color = ringColor.withValues(alpha: 0.28)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.5,
      );
    } else {
      canvas.drawPath(full, Paint()..color = scrimColor);
    }
  }

  @override
  bool shouldRepaint(covariant _SpotlightPainter oldDelegate) =>
      oldDelegate.hole != hole || oldDelegate.ringColor != ringColor || oldDelegate.scrimColor != scrimColor;
}

/// Absorbs EVERY pointer event outside [allowRect] so the user cannot accidentally tap unrelated
/// controls and break the tour, while letting taps inside [allowRect] pass straight through!
class _SpotlightHitBarrier extends SingleChildRenderObjectWidget {
  final Rect? allowRect;
  const _SpotlightHitBarrier({required this.allowRect, super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSpotlightHitBarrier(allowRect);

  @override
  void updateRenderObject(BuildContext context, covariant _RenderSpotlightHitBarrier renderObject) {
    renderObject.allowRect = allowRect;
  }
}

class _RenderSpotlightHitBarrier extends RenderProxyBox {
  Rect? allowRect;
  _RenderSpotlightHitBarrier(this.allowRect);

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final global = localToGlobal(position);
    if (allowRect != null && allowRect!.contains(global)) {
      return false; // Let taps inside the spotlight pass straight through to the live widget!
    }
    if (size.contains(position)) {
      result.add(BoxHitTestEntry(this, position));
      return true; // Absorb all taps outside the spotlight!
    }
    return false;
  }
}


/// Flight plan for the tour: one waypoint per stop with its tab code, the plane
/// sitting on the current one (same idea as the website's route bar).
class _TourRouteBar extends StatelessWidget {
  final int index;
  const _TourRouteBar({required this.index});

  static const Map<String, String> _codes = {
    'today': 'TDY',
    'practice_tap': 'QST',
    'booklet': 'BKL',
    'flashcards': 'CRD',
    'packs': 'PCK',
    'notes_tap': 'NTS',
    'you_tap': 'YOU',
    'finale': 'ARR',
  };

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final steps = AppTourController.steps;
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
    final barH = 20.0 + 14.0 * scale;
    return Semantics(
      label: 'Stop ${index + 1} of ${steps.length}',
      excludeSemantics: true,
      child: SizedBox(
        height: barH,
        child: LayoutBuilder(builder: (context, box) {
          final w = box.maxWidth;
          final n = steps.length;
          if (w < 16 || n < 2) return const SizedBox.shrink();
          double xOf(int i) => 8 + (w - 16) * i / (n - 1);
          final clampedIdx = index.clamp(0, n - 1);
          return Stack(clipBehavior: Clip.none, children: [
            Positioned(left: 8, right: 8, top: 7, child: Container(height: 2, color: c.line)),
            Positioned(left: 8, top: 7, width: math.max(0.0, xOf(clampedIdx) - 8), child: Container(height: 2, color: c.accent)),
            for (var i = 0; i < n; i++) ...[
              Positioned(
                left: xOf(i) - 4,
                top: 4,
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: i <= clampedIdx ? c.accent : c.paper, border: Border.all(color: i <= clampedIdx ? c.accent : c.line2, width: 1.5)),
                ),
              ),
              Positioned(
                left: xOf(i) - 16,
                width: 32,
                top: 17,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(_codes[steps[i].id] ?? '',
                      maxLines: 1,
                      softWrap: false,
                      textAlign: TextAlign.center,
                      style: PPType.mono(context, size: 10, weight: i == clampedIdx ? FontWeight.w700 : FontWeight.w500, color: i == clampedIdx ? c.ink : c.muted)),
                ),
              ),
            ],
          ]);
        }),
      ),
    );
  }
}
