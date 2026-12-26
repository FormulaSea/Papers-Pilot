import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../state/app_state.dart';
import '../state/nav.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import 'common.dart';
import 'icons.dart';
import 'lanterns.dart';

/// Shared GlobalKey anchors registered by live screens so the Mobile Tour
/// spotlights real widgets (mirroring the website's guided tour).
class AppTourTargets {
  AppTourTargets._();
  static final GlobalKey todayNextUp = GlobalKey(debugLabel: 'tour_today_next_up');
  static final GlobalKey todayQuickActions = GlobalKey(debugLabel: 'tour_today_quick');
  static final GlobalKey questionsFilter = GlobalKey(debugLabel: 'tour_questions_filter');
  static final GlobalKey flashcardsDeck = GlobalKey(debugLabel: 'tour_flashcards_deck');
  static final GlobalKey packsBuilder = GlobalKey(debugLabel: 'tour_packs_builder');
  static final GlobalKey notesShelf = GlobalKey(debugLabel: 'tour_notes_shelf');
  static final GlobalKey youTopicMap = GlobalKey(debugLabel: 'tour_you_topic_map');
}

/// One stop in the Mobile Guided Tour.
class MobileTourStep {
  final String id;
  final String code;
  final String tabLabel;
  final String title;
  final String body;
  final int navTab; // 0 Today, 1 Questions, 2 Notes, 3 Progress, 4 Cards
  final int? practiceSubtab; // 0 Questions, 2 Packs
  final GlobalKey? targetKey;
  final bool isLast;

  const MobileTourStep({
    required this.id,
    required this.code,
    required this.tabLabel,
    required this.title,
    required this.body,
    required this.navTab,
    this.practiceSubtab,
    this.targetKey,
    this.isLast = false,
  });
}

/// Global controller for PaperPilot Mobile's live guided tour (parity with Web tour.js).
class AppTourController extends ChangeNotifier {
  AppTourController._();
  static final AppTourController instance = AppTourController._();

  static const _kPromptPrefix = 'pp_mobile_tour_prompt_v2:';

  bool active = false;
  bool welcomeVisible = false;
  int stepIndex = 0;

  int? _savedTab;
  int? _savedPracticeTab;
  NavController? _nav;
  AppState? _app;

  static final List<MobileTourStep> steps = [
    MobileTourStep(
      id: 'today_next',
      code: 'TDY',
      tabLabel: 'Today',
      title: 'Start with Next up',
      body: 'Today picks the most useful topic from your study plan and weakest areas. Tap Start practice to jump straight in.',
      navTab: 0,
      targetKey: AppTourTargets.todayNextUp,
    ),
    MobileTourStep(
      id: 'today_quick',
      code: 'TDY',
      tabLabel: 'Today',
      title: 'Mistakes and flashcards',
      body: 'Anything you miss lands in Mistake drill, and due cards wait here. Three distinct questions a day keeps your streak alive.',
      navTab: 0,
      targetKey: AppTourTargets.todayQuickActions,
    ),
    MobileTourStep(
      id: 'questions',
      code: 'QBK',
      tabLabel: 'Questions',
      title: 'Filter every past paper',
      body: 'Filter by subject, topic, paper, or year. Inside any question, the tab on the right edge opens the official IB data booklet.',
      navTab: 1,
      practiceSubtab: 0,
      targetKey: AppTourTargets.questionsFilter,
    ),
    MobileTourStep(
      id: 'flashcards',
      code: 'CRD',
      tabLabel: 'Cards',
      title: 'Markscheme wording',
      body: 'Cards in the wording that earns the mark. Flip one, or write it out and check it, then rate yourself so harder cards come back sooner.',
      navTab: 4,
      targetKey: AppTourTargets.flashcardsDeck,
    ),
    MobileTourStep(
      id: 'packs',
      code: 'PCK',
      tabLabel: 'Packs',
      title: 'Build a printable PDF pack',
      body: 'Choose topics and generate an A4 PDF with markschemes at the back. Works offline too.',
      navTab: 1,
      practiceSubtab: 2,
      targetKey: AppTourTargets.packsBuilder,
    ),
    MobileTourStep(
      id: 'notes',
      code: 'NTS',
      tabLabel: 'Notes',
      title: 'Your revision shelf',
      body: 'Each topic is a notebook coloured by mastery. Open one to read, annotate, or practise its questions.',
      navTab: 2,
      targetKey: AppTourTargets.notesShelf,
    ),
    MobileTourStep(
      id: 'you',
      code: 'YOU',
      tabLabel: 'Progress',
      title: 'Topic map and settings',
      body: 'Track your topic map, mistake patterns, and streak here. Offline downloads and tour replay live in Settings.',
      navTab: 3,
      targetKey: AppTourTargets.youTopicMap,
    ),
    MobileTourStep(
      id: 'lit',
      code: 'TDY',
      tabLabel: 'Today',
      title: 'Your lamp is lit.',
      body: 'Three starter questions next. Your first steps stay on Today.',
      navTab: 0,
      targetKey: AppTourTargets.todayNextUp,
      isLast: true,
    ),
  ];

  MobileTourStep get currentStep => steps[stepIndex.clamp(0, steps.length - 1)];

  /// The tabs, for pages that lie over them.
  NavController? get nav => _nav;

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
    if (WidgetsBinding.instance.runtimeType.toString().contains('Test')) return;
    final key = _promptKey(app);
    if (key.isEmpty) return;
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
    // Suppress for returning students who already studied on web or mobile.
    final created = DateTime.tryParse(asStr(app.user?.raw['created_at']));
    var hasActivity = app.lastNote.isNotEmpty || (created != null && DateTime.now().difference(created).inDays >= 2);
    if (!hasActivity) {
      try {
        final h = asMap(await app.store.readJson('home'));
        final st = asMap(h['streak']);
        final tot = asMap(h['totals']);
        if (asInt(st['best']) > 0 || asInt(st['current']) > 0 || asInt(tot['attempted']) > 0) {
          hasActivity = true;
        }
      } catch (_) {}
    }
    if (hasActivity) {
      app.setOnboarding({'welcome_seen': true});
      unawaited(_markPromptSeen());
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 650));
    if (active || welcomeVisible || _app == null || _app!.user == null) return;
    welcomeVisible = true;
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
    _savedTab = nav?.index;
    _savedPracticeTab = nav?.practiceTab;
    // Live UI tour — never enables fake sandbox mode.
    Api.tourSandboxActive = false;
    _app?.setTourSandbox(false);
    active = true;
    stepIndex = 0;
    _applyStepNav(steps[0]);
    notifyListeners();
  }

  void _applyStepNav(MobileTourStep st) {
    final nav = _nav;
    if (nav == null) return;
    if (st.practiceSubtab != null) {
      nav.goPractice(st.practiceSubtab!);
    } else if (nav.index != st.navTab) {
      nav.go(st.navTab);
    }
  }

  void goStep(int idx) {
    if (!active) return;
    if (idx < 0) return;
    if (idx >= steps.length) {
      stop(completed: true, restoreNav: false);
      return;
    }
    stepIndex = idx;
    _applyStepNav(steps[stepIndex]);
    notifyListeners();
  }

  void next() => goStep(stepIndex + 1);
  void prev() => goStep(stepIndex - 1);

  void notifyTabTapped(int tabIdx) {
    // Kept for shell compatibility; navigation is driven cleanly by step controls.
  }

  void stop({bool completed = false, bool restoreNav = true}) {
    if (!active && !welcomeVisible) return;
    active = false;
    welcomeVisible = false;
    Api.tourSandboxActive = false;
    _app?.setTourSandbox(false);
    final nav = _nav;
    if (nav != null) {
      if (completed) {
        nav.go(0);
      } else if (restoreNav) {
        if (_savedPracticeTab != null) nav.practiceTab = _savedPracticeTab!;
        if (_savedTab != null) nav.go(_savedTab!);
      }
    }
    _savedTab = null;
    _savedPracticeTab = null;
    notifyListeners();
  }
}

/// Wraps [AppShell] with the Welcome sheet and animated live Spotlight Tour overlay.
class AppTourOverlay extends StatefulWidget {
  final List<GlobalKey> tabKeys;
  final Widget child;
  const AppTourOverlay({super.key, required this.tabKeys, required this.child});

  @override
  State<AppTourOverlay> createState() => _AppTourOverlayState();
}

class _AppTourOverlayState extends State<AppTourOverlay> with SingleTickerProviderStateMixin {
  Rect? _holeRect;
  Rect? _fromRect;
  Rect? _targetRect;
  int _lastMeasuredStep = -1;
  bool _pendingMeasure = false;
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: PPMotion.long,
  )..addListener(() {
      if (!mounted) return;
      final t = PPMotion.easeOut.transform(_anim.value);
      setState(() {
        _holeRect = Rect.lerp(_fromRect, _targetRect, t);
      });
    });

  @override
  void initState() {
    super.initState();
    AppTourController.instance.addListener(_onTourChange);
  }

  @override
  void dispose() {
    AppTourController.instance.removeListener(_onTourChange);
    _anim.dispose();
    super.dispose();
  }

  void _onTourChange() {
    if (!mounted) return;
    final ctl = AppTourController.instance;
    if (!ctl.active) {
      _lastMeasuredStep = -1;
      _holeRect = null;
      _fromRect = null;
      _targetRect = null;
    }
    setState(() {});
    if (ctl.active) {
      _scheduleMeasure(scrollIfNeeded: _lastMeasuredStep != ctl.stepIndex);
    }
  }

  void _scheduleMeasure({bool scrollIfNeeded = false}) {
    if (_pendingMeasure) return;
    _pendingMeasure = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _pendingMeasure = false;
      if (!mounted || !AppTourController.instance.active) return;
      final ctl = AppTourController.instance;
      final st = ctl.currentStep;
      _lastMeasuredStep = ctl.stepIndex;

      if (scrollIfNeeded && st.targetKey?.currentContext != null) {
        try {
          await Scrollable.ensureVisible(
            st.targetKey!.currentContext!,
            duration: PPMotion.of(context, PPMotion.medium),
            curve: PPMotion.easeOut,
            alignment: 0.22,
          );
        } catch (_) {}
      }
      if (!mounted || !AppTourController.instance.active) return;
      _measureNow();
      // Second measure after layout/scroll settles
      Future<void>.delayed(const Duration(milliseconds: 260), () {
        if (mounted && AppTourController.instance.active && AppTourController.instance.stepIndex == ctl.stepIndex) {
          _measureNow();
        }
      });
    });
  }

  Rect? _rectOf(GlobalKey? key, Size screen) {
    final ctx = key?.currentContext;
    if (ctx == null) return null;
    final ro = ctx.findRenderObject();
    if (ro is! RenderBox || !ro.hasSize || !ro.attached) return null;
    final pos = ro.localToGlobal(Offset.zero);
    final sz = ro.size;
    if (sz.width < 12 || sz.height < 12) return null;
    final raw = Rect.fromLTWH(pos.dx, pos.dy, sz.width, sz.height);
    if (raw.right < 0 || raw.left > screen.width || raw.bottom < 0 || raw.top > screen.height) {
      return null;
    }
    const pad = 6.0;
    return Rect.fromLTRB(
      (raw.left - pad).clamp(6.0, screen.width - 18.0),
      (raw.top - pad).clamp(6.0, screen.height - 18.0),
      (raw.right + pad).clamp(18.0, screen.width - 6.0),
      (raw.bottom + pad).clamp(18.0, screen.height - 6.0),
    );
  }

  void _measureNow() {
    if (!mounted) return;
    final ctl = AppTourController.instance;
    if (!ctl.active) return;
    final st = ctl.currentStep;
    final screen = MediaQuery.sizeOf(context);
    Rect? next = _rectOf(st.targetKey, screen);
    final button = st.practiceSubtab == 2 ? NavController.packsButton : st.navTab;
    if (next == null && button >= 0 && button < widget.tabKeys.length) {
      next = _rectOf(widget.tabKeys[button], screen);
    }
    if (next == _targetRect) return;
    final reduce = PPMotion.reduced(context);
    _fromRect = _holeRect ?? next;
    _targetRect = next;
    if (reduce || _fromRect == null || _targetRect == null) {
      setState(() => _holeRect = _targetRect);
    } else {
      _anim.forward(from: 0.0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctl = AppTourController.instance;
    return Stack(
      children: [
        widget.child,
        if (ctl.welcomeVisible) _buildWelcomePrompt(context, ctl),
        if (ctl.active) _buildSpotlightOverlay(context, ctl),
      ],
    );
  }

  Widget _buildWelcomePrompt(BuildContext context, AppTourController ctl) {
    final c = PPColors.of(context);
    final user = ctl._app?.user;
    final firstName = (user?.name ?? '').trim().split(RegExp(r'\s+')).first;
    final greet = firstName.isNotEmpty ? 'Welcome, $firstName.' : 'Welcome to Studylantern.';

    return Positioned.fill(
      child: Material(
        color: Colors.black.withValues(alpha: 0.56),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: c.paper,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: c.line),
                    boxShadow: [
                      BoxShadow(color: Colors.black.withValues(alpha: 0.22), blurRadius: 32, offset: const Offset(0, 14)),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.fromLTRB(22, 18, 22, 16),
                        decoration: BoxDecoration(
                          color: c.surface2,
                          border: Border(bottom: BorderSide(color: c.line)),
                        ),
                        child: Row(children: [
                          const BrandMark(size: 36),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(
                                'QUICK TOUR · ${AppTourController.steps.length} STEPS · 1 MIN',
                                style: PPType.mono(context, size: 10.5, color: c.accent, weight: FontWeight.w700),
                              ),
                              const SizedBox(height: 2),
                              Text(greet, style: PPType.display(context, size: 20, weight: FontWeight.w700)),
                            ]),
                          ),
                        ]),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(22, 18, 22, 20),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          Text(
                            'A quick look at where past papers, flashcards, revision notes, and your topic map live. Everything you do counts.',
                            style: PPType.body(context, size: 14.5, color: c.ink2, height: 1.45),
                          ),
                          const SizedBox(height: 18),
                          PPButton(
                            'Show me around',
                            kind: BtnKind.primary,
                            trailingIcon: 'arrow-right',
                            expand: true,
                            height: 46,
                            onPressed: ctl.start,
                          ),
                          const SizedBox(height: 8),
                          PPButton(
                            'Not now',
                            kind: BtnKind.ghost,
                            expand: true,
                            height: 40,
                            onPressed: ctl.dismissWelcome,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Replay any time in Settings → App tour',
                            textAlign: TextAlign.center,
                            style: PPType.body(context, size: 11.5, color: c.muted),
                          ),
                        ]),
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

  Widget _buildSpotlightOverlay(BuildContext context, AppTourController ctl) {
    final c = PPColors.of(context);
    final st = ctl.currentStep;
    final sz = MediaQuery.sizeOf(context);
    final safe = MediaQuery.paddingOf(context);
    final hole = _holeRect;
    final isWide = sz.width >= 700;
    final isShort = sz.height < 520;

    Alignment cardAlign = Alignment.bottomCenter;
    EdgeInsets cardMargin = EdgeInsets.fromLTRB(14, safe.top + 12, 14, safe.bottom + 14);

    if (hole != null) {
      if (isWide && hole.left < 110) {
        cardAlign = Alignment.center;
        cardMargin = EdgeInsets.fromLTRB(116, safe.top + 16, 20, safe.bottom + 16);
      } else if (hole.center.dy > sz.height * 0.48) {
        cardAlign = Alignment.topCenter;
        cardMargin = EdgeInsets.fromLTRB(14, safe.top + 12, 14, safe.bottom + 16);
      } else {
        cardAlign = Alignment.bottomCenter;
        cardMargin = EdgeInsets.fromLTRB(14, safe.top + 12, 14, safe.bottom + (isWide ? 20 : 76));
      }
    }

    final stepNum = ctl.stepIndex + 1;
    final total = AppTourController.steps.length;

    return Positioned.fill(
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {}, // Block accidental background taps while guiding
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _SpotlightPainter(
                    hole: hole,
                    scrimColor: Colors.black.withValues(alpha: 0.68),
                    ringColor: c.accent,
                  ),
                ),
              ),
            ),
          ),
          AnimatedAlign(
            duration: PPMotion.of(context, PPMotion.medium),
            curve: PPMotion.easeOut,
            alignment: cardAlign,
            child: Padding(
              padding: cardMargin,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: 420,
                  maxHeight: math.max(190, sz.height - safe.top - safe.bottom - 32),
                ),
                child: Material(
                  color: c.paper,
                  elevation: 18,
                  shadowColor: Colors.black.withValues(alpha: 0.40),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                    side: BorderSide(color: c.line),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(18, isShort ? 12 : 16, 18, isShort ? 12 : 16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(children: [
                          Text(
                            'STEP $stepNum / $total',
                            style: PPType.mono(context, size: 10.5, color: c.accent, weight: FontWeight.w700),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(6)),
                              child: Text(
                                '${st.code} · ${st.tabLabel}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: PPType.mono(context, size: 10, color: c.muted, weight: FontWeight.w600),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => ctl.stop(completed: false),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                              child: Text(
                                'End tour',
                                maxLines: 1,
                                style: PPType.body(context, size: 12, weight: FontWeight.w600, color: c.muted),
                              ),
                            ),
                          ),
                        ]),
                        const SizedBox(height: 10),
                        _TourRouteBar(stepIndex: ctl.stepIndex, total: total, accent: c.accent, line: c.line2, paper: c.paper),
                        SizedBox(height: isShort ? 8 : 12),
                        Text(
                          st.title,
                          style: PPType.display(context, size: isShort ? 17.5 : 19.5, weight: FontWeight.w700),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          st.body,
                          style: PPType.body(context, size: isShort ? 13 : 14, color: c.ink2, height: 1.42),
                        ),
                        SizedBox(height: isShort ? 12 : 16),
                        Row(children: [
                          if (ctl.stepIndex > 0) ...[
                            PPButton('Back', kind: BtnKind.outline, height: 40, onPressed: ctl.prev),
                            const SizedBox(width: 8),
                          ],
                          const Spacer(),
                          PPButton(
                            st.isLast ? 'Finish' : 'Next',
                            kind: BtnKind.primary,
                            trailingIcon: st.isLast ? null : 'arrow-right',
                            height: 40,
                            onPressed: () {
                              if (st.isLast) {
                                ctl.stop(completed: true);
                              } else {
                                ctl.next();
                              }
                            },
                          ),
                        ]),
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
  final Color scrimColor;
  final Color ringColor;

  _SpotlightPainter({required this.hole, required this.scrimColor, required this.ringColor});

  @override
  void paint(Canvas canvas, Size size) {
    final full = Path()..addRect(Offset.zero & size);
    if (hole == null) {
      canvas.drawPath(full, Paint()..color = scrimColor);
      return;
    }
    final rrect = RRect.fromRectAndRadius(hole!, const Radius.circular(14));
    final holePath = Path()..addRRect(rrect);
    final diff = Path.combine(PathOperation.difference, full, holePath);
    canvas.drawPath(diff, Paint()..color = scrimColor);
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = ringColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
  }

  @override
  bool shouldRepaint(covariant _SpotlightPainter oldDelegate) =>
      oldDelegate.hole != hole || oldDelegate.scrimColor != scrimColor || oldDelegate.ringColor != ringColor;
}

/// Tour progress: a string of chōchin or a path of stone tōrō (picked once per student from the username, like
/// the website), lit up to this step; a spark runs to the new stop.
class _TourRouteBar extends StatelessWidget {
  final int stepIndex;
  final int total;
  final Color accent;
  final Color line;
  final Color paper;

  const _TourRouteBar({
    required this.stepIndex,
    required this.total,
    required this.accent,
    required this.line,
    required this.paper,
  });

  @override
  Widget build(BuildContext context) {
    String username = '';
    try {
      username = Provider.of<AppState>(context, listen: false).user?.username ?? '';
    } catch (_) {}
    final stone = tourRouteIsStonePath(username);
    final n = math.max(total, 1);
    final frac = n <= 1 ? 1.0 : (stepIndex / (n - 1)).clamp(0.0, 1.0);
    final lw = stone ? 22.0 : 18.0;
    return SizedBox(
      height: stone ? 46 : 36,
      child: LayoutBuilder(
        builder: (_, constraints) {
          final w = constraints.maxWidth;
          final pad = lw / 2 + 4;
          double xAt(int i) => n <= 1 ? w / 2 : pad + (w - 2 * pad) * i / (n - 1);
          return Stack(clipBehavior: Clip.none, children: [
            if (!stone)
              Positioned.fill(child: CustomPaint(painter: _TourRopePainter([for (var i = 0; i < n; i++) xAt(i)])))
            else ...[
              Positioned(left: 0, right: 0, bottom: 3, child: Container(height: 1, color: const Color(0xFF3A3330))),
              for (var i = 0; i < n - 1; i++)
                for (var k = 1; k <= 3; k++)
                  Positioned(
                    left: xAt(i) + (xAt(i + 1) - xAt(i)) * k / 4 - 4,
                    bottom: 1,
                    child: Container(
                      width: 8,
                      height: 3,
                      decoration: BoxDecoration(
                        color: i < stepIndex ? const Color(0xFFE9B26A) : const Color(0xFF4A433E),
                        borderRadius: BorderRadius.circular(4),
                        boxShadow: i < stepIndex ? const [BoxShadow(color: Color(0x73FFB45A), blurRadius: 6)] : null,
                      ),
                    ),
                  ),
            ],
            for (var i = 0; i < n; i++)
              Positioned(
                left: xAt(i) - lw / 2,
                top: stone ? null : 2,
                bottom: stone ? 2 : null,
                child: AnimatedScale(
                  duration: PPMotion.of(context, PPMotion.medium),
                  curve: PPMotion.easeOut,
                  scale: i == stepIndex ? 1.3 : 1,
                  alignment: stone ? Alignment.bottomCenter : Alignment.topCenter,
                  child: Opacity(
                    opacity: i < stepIndex ? .85 : 1,
                    child: RouteLantern(lit: i <= stepIndex, stone: stone, width: lw),
                  ),
                ),
              ),
            // the spark: it runs along to the stop that just lit
            AnimatedPositioned(
              duration: PPMotion.of(context, PPMotion.hero),
              curve: PPMotion.easeInOut,
              left: xAt((frac * (n - 1)).round()) - 6,
              top: stone ? null : 4,
              bottom: stone ? -4 : null,
              child: const IgnorePointer(child: EmberDot()),
            ),
          ]);
        },
      ),
    );
  }
}

class _TourRopePainter extends CustomPainter {
  final List<double> xs;
  _TourRopePainter(this.xs);
  @override
  void paint(Canvas canvas, Size size) {
    if (xs.isEmpty) return;
    final p = Path()..moveTo(0, 4);
    final pts = [0.0, ...xs, size.width];
    for (var i = 1; i < pts.length; i++) {
      p.quadraticBezierTo((pts[i - 1] + pts[i]) / 2, 12, pts[i], 4);
    }
    canvas.drawPath(
      p,
      Paint()
        ..color = LanternLight.rope
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_TourRopePainter old) => old.xs.toString() != xs.toString();
}

