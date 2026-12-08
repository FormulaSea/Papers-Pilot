import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../state/nav.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import 'common.dart';
import 'icons.dart';

/// Mastery bands shared by the Notes shelf, the topic map and the website.
String masteryBand(double? pct) {
  if (pct == null) return 'none';
  if (pct < 50) return 'weak';
  if (pct < 75) return 'building';
  return 'strong';
}

String masteryBandLabel(double? pct) {
  if (pct == null) return 'Not started';
  final p = pct.round();
  if (p < 50) return 'Weak $p%';
  if (p < 75) return 'Building $p%';
  return 'Strong $p%';
}

/// Fill and text colour for a band, readable in every theme.
(Color, Color) bandColors(PPColors c, String band) {
  switch (band) {
    case 'weak':
      return (Color.alphaBlend(c.accent.withValues(alpha: 0.2), c.paper), c.ink);
    case 'building':
      return (Color.alphaBlend(c.accent.withValues(alpha: 0.45), c.paper), c.ink);
    case 'strong':
      return (c.accent, c.onAccent);
    default:
      return (c.paper, c.ink2);
  }
}

final RegExp _themePrefix = RegExp(r'^\s*theme\s+[a-e]\s*[:\-–·]\s*', caseSensitive: false);
final RegExp _codeRe =
    RegExp(r'^((?:SL|AHL|HL)\s*\d+\.\d+|[A-E]\d?\.\d+|[SR]\d\.\d+|\d+\.\d+)(?=\s|$|[:\-–·])', caseSensitive: false);

/// "A.2 Forces and momentum" → "A.2".
String syllabusCode(String raw) {
  // "Structure 1.4 …" / "Reactivity 2.2 …" are written S1.4 / R2.2 on the syllabus.
  final t = raw
      .replaceFirst(_themePrefix, '')
      .trim()
      .replaceFirstMapped(RegExp(r'^(Structure|Reactivity)\s+(\d\.\d+)', caseSensitive: false), (m) => '${m[1]![0].toUpperCase()}${m[2]}');
  final m = _codeRe.firstMatch(t);
  return m == null ? '' : m.group(1)!.replaceAll(RegExp(r'\s+'), '').toUpperCase();
}

/// Normalized curriculum unit + code for any topic across every IB subject.
class ResolvedTopicUnit {
  final String key;
  final String label;
  final int order;
  final String code;
  const ResolvedTopicUnit(this.key, this.label, this.order, this.code);
}

final RegExp _singleNumRe = RegExp(r'^\s*(\d+)\.\s+(.+)$');

const Map<String, (int, String)> _physicsThemes = {
  'A': (1, 'A · Space, Time & Motion'),
  'B': (2, 'B · Particulate Nature of Matter'),
  'C': (3, 'C · Wave Behaviour'),
  'D': (4, 'D · Fields'),
  'E': (5, 'E · Nuclear & Quantum Physics'),
  'T': (6, 'Tools · Experimental Skills'),
};

const Map<String, (int, String)> _chemThemes = {
  'S1': (1, 'Structure 1 · Particulate Nature'),
  'S2': (2, 'Structure 2 · Bonding & Structure'),
  'S3': (3, 'Structure 3 · Classification of Matter'),
  'R1': (4, 'Reactivity 1 · Energetics & Entropy'),
  'R2': (5, 'Reactivity 2 · Kinetics & Equilibrium'),
  'R3': (6, 'Reactivity 3 · Mechanisms of Change'),
  'T': (7, 'Tools · Experimental Skills'),
};

const Map<String, (int, String)> _bioThemes = {
  'A': (1, 'A · Unity & Diversity'),
  'B': (2, 'B · Form & Function'),
  'C': (3, 'C · Interaction & Interdependence'),
  'D': (4, 'D · Continuity & Change'),
  'T': (5, 'Tools · Practical Skills'),
};

const Map<String, (int, String)> _mathThemes = {
  'T1': (1, '1 · Number & Algebra'),
  'T2': (2, '2 · Functions'),
  'T3': (3, '3 · Geometry & Trigonometry'),
  'T4': (4, '4 · Statistics & Probability'),
  'T5': (5, '5 · Calculus'),
  'T6': (6, 'Options & Discrete'),
};

/// Exact IB 2025 unnumbered subtopic lookup (mirrors packcore/ib_curriculum.py).
const List<(String, String, String)> _chemSubtopics = [
  ('introduction to the particulate', 'S1', 'S1.1'),
  ('nuclear atom', 'S1', 'S1.2'),
  ('electronic configurations', 'S1', 'S1.3'),
  ('counting particles by mass', 'S1', 'S1.4'),
  ('ideal gases', 'S1', 'S1.5'),
  ('ionic model', 'S2', 'S2.1'),
  ('covalent model', 'S2', 'S2.2'),
  ('metallic model', 'S2', 'S2.3'),
  ('from models to materials', 'S2', 'S2.4'),
  ('periodic table', 'S3', 'S3.1'),
  ('functional groups', 'S3', 'S3.2'),
  ('measuring enthalpy', 'R1', 'R1.1'),
  ('energy cycles', 'R1', 'R1.2'),
  ('energy from fuels', 'R1', 'R1.3'),
  ('entropy spontaneity', 'R1', 'R1.4'),
  ('how much', 'R2', 'R2.1'),
  ('how fast', 'R2', 'R2.2'),
  ('how far', 'R2', 'R2.3'),
  ('proton transfer', 'R3', 'R3.1'),
  ('electron transfer', 'R3', 'R3.2'),
  ('electron sharing', 'R3', 'R3.3'),
  ('electron pair sharing', 'R3', 'R3.4'),
];

const List<(String, String, String)> _physSubtopics = [
  ('kinematics', 'A', 'A.1'),
  ('forces momentum', 'A', 'A.2'),
  ('work energy power', 'A', 'A.3'),
  ('rigid body mechanics', 'A', 'A.4'),
  ('galilean special relativity', 'A', 'A.5'),
  ('thermal energy transfers', 'B', 'B.1'),
  ('greenhouse effect', 'B', 'B.2'),
  ('gas laws', 'B', 'B.3'),
  ('thermodynamics', 'B', 'B.4'),
  ('current circuits', 'B', 'B.5'),
  ('simple harmonic motion', 'C', 'C.1'),
  ('wave model', 'C', 'C.2'),
  ('wave phenomena', 'C', 'C.3'),
  ('standing waves resonance', 'C', 'C.4'),
  ('doppler effect', 'C', 'C.5'),
  ('gravitational fields', 'D', 'D.1'),
  ('electric magnetic fields', 'D', 'D.2'),
  ('motion in electromagnetic fields', 'D', 'D.3'),
  ('induction', 'D', 'D.4'),
  ('structure of the atom', 'E', 'E.1'),
  ('quantum physics', 'E', 'E.2'),
  ('radioactive decay', 'E', 'E.3'),
  ('fission', 'E', 'E.4'),
  ('fusion stars', 'E', 'E.5'),
  ('measurements in physics', 'T', 'T.1'),
  ('processing uncertainties', 'T', 'T.2'),
  ('scalars vectors', 'T', 'T.3'),
];

String _normAlphaNum(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

/// Resolve a topic (from backend analytics row or offline local analytics) to its
/// canonical IB syllabus unit, display label, sort order, and syllabus code.
ResolvedTopicUnit resolveTopicUnit(Map<String, dynamic> item) {
  final topic = asStr(item['topic']);
  final subj = asStr(item['subject_name'], asStr(item['subject']));
  final backendKey = asStr(item['unit_key']);
  final backendLabel = asStr(item['unit_label']);
  final backendCode = asStr(item['syllabus_code']);
  if (backendKey.isNotEmpty && backendLabel.isNotEmpty && backendKey != 'zz') {
    final ord = asInt(item['unit_order'], 50);
    final code = backendCode.isNotEmpty ? backendCode : syllabusCode(topic);
    return ResolvedTopicUnit(backendKey, backendLabel, ord, code);
  }
  return resolveTopicUnitByName(subj, topic);
}

ResolvedTopicUnit resolveTopicUnitByName(String subject, String topic) {
  final sl = subject.toLowerCase();
  final raw = topic.trim();
  final tnorm = _normAlphaNum(raw);

  final family = sl.contains('chem')
      ? 'chemistry'
      : sl.contains('phys')
          ? 'physics'
          : sl.contains('biolog')
              ? 'biology'
              : sl.contains('math')
                  ? 'math'
                  : sl.contains('econ')
                      ? 'economics'
                      : sl.contains('politic')
                          ? 'politics'
                          : sl.contains('psych')
                              ? 'psychology'
                              : '';

  // 1. Exact IB 2025 unnumbered subtopic match (e.g. "Electron-pair Sharing Reactions" -> R3.4).
  if (family == 'chemistry' && tnorm.isNotEmpty) {
    (String, String)? best;
    var bestLen = 0;
    for (final (pat, uk, code) in _chemSubtopics) {
      if (tnorm.contains(pat) && pat.length > bestLen) {
        bestLen = pat.length;
        best = (uk, code);
      }
    }
    if (best != null) {
      final meta = _chemThemes[best.$1]!;
      return ResolvedTopicUnit(best.$1, meta.$2, meta.$1, best.$2);
    }
  }
  if (family == 'physics' && tnorm.isNotEmpty) {
    (String, String)? best;
    var bestLen = 0;
    for (final (pat, uk, code) in _physSubtopics) {
      if (tnorm.contains(pat) && pat.length > bestLen) {
        bestLen = pat.length;
        best = (uk, code);
      }
    }
    if (best != null) {
      final meta = _physicsThemes[best.$1]!;
      return ResolvedTopicUnit(best.$1, meta.$2, meta.$1, best.$2);
    }
  }

  // 2. Explicit 2-part syllabus code (A.2, A1.1, S1.4, R3.2, 1.2, SL 1.1, HL 5.3).
  final code = syllabusCode(raw);
  if (code.isNotEmpty) {
    RegExpMatch? m;
    if ((m = RegExp(r'^([SR])(\d)\.').firstMatch(code)) != null) {
      final uk = '${m!.group(1)}${m.group(2)}';
      final meta = _chemThemes[uk] ?? (10, '${m.group(1) == 'S' ? 'Structure' : 'Reactivity'} ${m.group(2)}');
      return ResolvedTopicUnit(uk, meta.$2, meta.$1, code);
    }
    if ((m = RegExp(r'^([A-E])\d?\.').firstMatch(code)) != null) {
      final uk = m!.group(1)!;
      final table = family == 'biology' ? _bioThemes : _physicsThemes;
      final meta = table[uk] ?? (uk.codeUnitAt(0) - 64, 'Theme $uk');
      return ResolvedTopicUnit(uk, meta.$2, meta.$1, code);
    }
    if ((m = RegExp(r'^(?:SL|AHL|HL)?(\d+)\.').firstMatch(code)) != null) {
      var n = int.parse(m!.group(1)!);
      if (family == 'math') {
        if (n == 6 && RegExp(r'calc|diff|integ|kinematic|limit|maclaurin|series').hasMatch(tnorm)) n = 5;
        final uk = 'T$n';
        final meta = _mathThemes[uk] ?? (n, 'Topic $n');
        return ResolvedTopicUnit(uk, meta.$2, meta.$1, code);
      }
      return ResolvedTopicUnit('T$n', 'Topic $n', n, code);
    }
  }

  // 3. Subject keyword / syllabus rules (handles "1. Space, time & motion", "1. Structure: ...",
  //    "1. Algebra", "Quadratics", "Complex Numbers", "Differentiation", "Energetics", etc.).
  if (family == 'chemistry' && tnorm.isNotEmpty) {
    if (RegExp(r'reactivity 3|proton transfer|acid|base|\bph\b|titration|buffer|electron transfer|redox|electrochem|voltaic|electrolyt|electron pair sharing|electron sharing|radical|nucleophil|electrophil|substitution|addition|elimination|mechanism').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('R3', 'Reactivity 3 · Mechanisms of Change', 6, '');
    }
    if (RegExp(r'reactivity 2|how much|how fast|how far|\brate\b|rates|kinetic|activation|arrhenius|catalyst|equilibri|le chatelier|\bkc\b|\bkp\b|yield|atom economy').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('R2', 'Reactivity 2 · Kinetics & Equilibrium', 5, '');
    }
    if (RegExp(r'reactivity 1|what drives|enthalpy|energetic|thermochem|hess|bond energy|fuel|combustion|entropy|spontaneit|gibbs|calorimetr').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('R1', 'Reactivity 1 · Energetics & Entropy', 4, '');
    }
    if (RegExp(r'structure 3|periodic|classification|functional group|organic|isomer|iupac|spectroscop|\bnmr\b|infrared|alkane|alkene|alcohol|carbonyl|polymer').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('S3', 'Structure 3 · Classification of Matter', 3, '');
    }
    if (RegExp(r'structure 1|particulate|stoichiometr|\bmole\b|moles|nuclear atom|atomic|electronic config|electron config|mass spec|ideal gas|gas law|avogadro|empirical|counting particles').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('S1', 'Structure 1 · Particulate Nature', 1, '');
    }
    if (RegExp(r'structure 2|bonding|ionic|covalent|metallic|vsepr|hybridiz|intermolecular|materials|lewis|polarity|resonance|allotrope').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('S2', 'Structure 2 · Bonding & Structure', 2, '');
    }
    if (RegExp(r'\btool\b|measurement|uncertaint|data processing|error|graphing').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('T', 'Tools · Experimental Skills', 7, '');
    }
  } else if (family == 'physics' && tnorm.isNotEmpty) {
    if (RegExp(r'space|kinematic|force|momentum|impulse|\bwork\b|energy|power|mechanic|circular|projectile|newton|rigid body|torque|rotational|relativit|lorentz').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('A', 'A · Space, Time & Motion', 1, '');
    }
    if (RegExp(r'particulate|thermal|heat|temperature|greenhouse|climate|gas law|ideal gas|thermodynamic|entropy|current|circuit|electricit|resistor|ohm|kirchhoff').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('B', 'B · Particulate Nature of Matter', 2, '');
    }
    if (RegExp(r'wave|\bshm\b|harmonic|oscillat|standing|resonance|doppler|diffract|interferenc|optic|imaging|refract|sound|\blight\b|polariz').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('C', 'C · Wave Behaviour', 3, '');
    }
    if (RegExp(r'field|gravitat|orbit|kepler|coulomb|electrostatic|magnet|electromagnetic|induction|faraday|lenz|transformer|capacit').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('D', 'D · Fields', 4, '');
    }
    if (RegExp(r'nuclear|quantum|\batom\b|photoelectric|radioactiv|decay|half life|fission|fusion|star|astrophys|bohr|de broglie|heisenberg|particle phys').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('E', 'E · Nuclear & Quantum Physics', 5, '');
    }
    if (RegExp(r'\btool\b|measurement|uncertaint|vector|scalar|data|error').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('T', 'Tools · Experimental Skills', 6, '');
    }
  } else if (family == 'biology' && tnorm.isNotEmpty) {
    if (RegExp(r'unity|diversity|\bwater\b|nucleic|origins of cells|cell structure|virus|classification|cladist|evolu|speciat|biodivers').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('A', 'A · Unity & Diversity', 1, '');
    }
    if (RegExp(r'form|function|carbohydr|lipid|protein(?! synth)|membrane|organelle|specialisat|gas exchange|transport|muscle|motility|adaptat|niche|physiol').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('B', 'B · Form & Function', 2, '');
    }
    if (RegExp(r'interaction|interdepend|enzyme|metabol|respirat|photosynth|signal|neural|body system|defence|immune|disease|populat|communit|ecolog').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('C', 'C · Interaction & Interdependence', 3, '');
    }
    if (RegExp(r'continuity|change|\bdna\b|protein synth|mutat|gene edit|nuclear division|mitosis|meiosis|gene express|water potential|reproduct|inherit|genetic|homeostas|natural selection|stability|climate').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('D', 'D · Continuity & Change', 4, '');
    }
    if (RegExp(r'\btool\b|measurement|microscop|practical').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('T', 'Tools · Practical Skills', 5, '');
    }
  } else if (family == 'math' && tnorm.isNotEmpty) {
    if (RegExp(r'calculus|differentiat|integrat|derivative|tangent|normal|extrema|concav|optimiz|related rate|implicit|\blimit\b|limits|maclaurin|taylor|kinematic|differential equation|euler|\barea\b|volume|slope field|relative velocity').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('T5', '5 · Calculus', 5, '');
    }
    if (RegExp(r'statist|probabil|distribut|normal dist|binomial dist|poisson|chi sq|correlat|regress|bivariate|bayes|markov|hypothesis|variance|standard dev|mean|median|data').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('T4', '4 · Statistics & Probability', 4, '');
    }
    if (RegExp(r'geometr|trig|radian|circular|vector|\bline\b|lines|\bplane\b|planes|triangle|sine|cosine|voronoi|bearing|circle|3d').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('T3', '3 · Geometry & Trigonometry', 3, '');
    }
    if (RegExp(r'function|quadratic|polynomial|graph|transform|rational|modelling|modeling|asymptote|inverse|composite|equation|inequalit|\broot\b|roots|remainder|factor theorem').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('T2', '2 · Functions', 2, '');
    }
    if (RegExp(r'algebra|number|sequence|series|\blog\b|logarithm|exponent|binomial|permut|combinat|complex|induct|proof|matric|matrix|linear algebra|financial|surd|set|logic').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('T1', '1 · Number & Algebra', 1, '');
    }
    if (RegExp(r'option|discrete|relation|group|graph theory').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('T6', 'Options & Discrete', 6, '');
    }
  } else if (family == 'economics' && tnorm.isNotEmpty) {
    if (RegExp(r'micro|demand|supply|elasticit|market failure|firm|monopoly|oligopoly').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('E1', '1 · Microeconomics', 1, '');
    }
    if (RegExp(r'macro|\bgdp\b|inflation|unemployment|fiscal|monetary|aggregate').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('E2', '2 · Macroeconomics', 2, '');
    }
    if (RegExp(r'global|trade|tariff|exchange rate|balance of payments|development|poverty').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('E3', '3 · Global Economy', 3, '');
    }
  } else if (family == 'politics' && tnorm.isNotEmpty) {
    if (RegExp(r'power|sovereign|international|state|legitimacy').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('P1', '1 · Power & Sovereignty', 1, '');
    }
    if (RegExp(r'human right|justice|liberty|equality').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('P2', '2 · Human Rights', 2, '');
    }
    if (RegExp(r'develop|inequalit|sustainab|globaliz').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('P3', '3 · Development', 3, '');
    }
    if (RegExp(r'peace|conflict|violence|war|security').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('P4', '4 · Peace & Conflict', 4, '');
    }
  } else if (family == 'psychology' && tnorm.isNotEmpty) {
    if (RegExp(r'biolog|brain|neuro|hormone|pheromone|genetic|evolution').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('PS1', '1 · Biological Approach', 1, '');
    }
    if (RegExp(r'cognit|memory|schema|thinking|decision|emotion').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('PS2', '2 · Cognitive Approach', 2, '');
    }
    if (RegExp(r'sociocult|social|cultur|group|identity|stereotype').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('PS3', '3 · Sociocultural Approach', 3, '');
    }
    if (RegExp(r'abnormal|disorder|health|developmental|relationship|treatment|diagnos').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('PS4', '4 · Applied & Options', 4, '');
    }
    if (RegExp(r'research|method|ethic|experiment|qualitative|quantitative').hasMatch(tnorm)) {
      return const ResolvedTopicUnit('PS5', '5 · Research Methodology', 5, '');
    }
  }

  // 4. Single-integer numbered syllabus topics ("1. Being human", "2. Aesthetics", etc.).
  final ms = _singleNumRe.firstMatch(raw);
  if (ms != null) {
    final n = int.parse(ms.group(1)!);
    if (family == 'physics' && n >= 1 && n <= 5) {
      final uk = 'ABCDE'[n - 1];
      final meta = _physicsThemes[uk]!;
      return ResolvedTopicUnit(uk, meta.$2, meta.$1, uk);
    }
    if (family == 'biology' && n >= 1 && n <= 4) {
      final uk = 'ABCD'[n - 1];
      final meta = _bioThemes[uk]!;
      return ResolvedTopicUnit(uk, meta.$2, meta.$1, uk);
    }
    if (family == 'math' && n >= 1 && n <= 6) {
      final uk = 'T$n';
      final meta = _mathThemes[uk] ?? (n, 'Topic $n');
      return ResolvedTopicUnit(uk, meta.$2, meta.$1, '$n');
    }
    return ResolvedTopicUnit('T$n', 'Topic $n', n, '');
  }

  return const ResolvedTopicUnit('zz', 'Other topics', 99, '');
}

/// Theme / Structure / Topic group for a syllabus code (legacy helper kept compatible).
(String, String) topicGroup(String topic, {String subject = ''}) {
  final u = resolveTopicUnitByName(subject, topic);
  return (u.key, u.label);
}

/// Topic name without its code: "A.2 Forces and momentum" → "Forces and momentum".
String topicTitle(String topic) {
  final code = syllabusCode(topic);
  if (code.isEmpty) return topic;
  final t = topic.replaceFirst(_themePrefix, '').trim();
  final long = RegExp(r'^(?:Structure|Reactivity)\s+\d\.\d+\s*[:\-–·]?\s*', caseSensitive: false);
  final out = (long.hasMatch(t) ? t.replaceFirst(long, '') : t.replaceFirst(RegExp(r'^\S+\s*[:\-–·]?\s*'), '')).trim();
  return out.isEmpty ? topic : out;
}

/// Every topic as a readable, mastery-coloured row grouped by subject and collapsible theme.
/// Keeps a glanceable heatmap strip on every theme header while showing real topic titles.
class TopicMap extends StatefulWidget {
  final List<Map<String, dynamic>> topics;
  final ValueChanged<Map<String, dynamic>> onTap;
  const TopicMap({super.key, required this.topics, required this.onTap});

  @override
  State<TopicMap> createState() => _TopicMapState();
}

class _TopicMapState extends State<TopicMap> {
  String _selectedSubject = '';
  bool _weakestFirst = false;
  final Set<String> _expandedThemes = <String>{};
  bool _initializedExpansion = false;

  Map<String, List<Map<String, dynamic>>> _groupBySubject(List<Map<String, dynamic>> list) {
    final map = <String, List<Map<String, dynamic>>>{};
    for (final t in list) {
      final rawSubj = asStr(t['subject_name'], asStr(t['subject'], 'Other'));
      final canon = canonicalSubjectName(rawSubj);
      map.putIfAbsent(canon.isEmpty ? rawSubj : canon, () => []).add(t);
    }
    return map;
  }

  void _syncSelection(Map<String, List<Map<String, dynamic>>> bySubject) {
    if (bySubject.isEmpty) {
      _selectedSubject = '';
      _expandedThemes.clear();
      _initializedExpansion = false;
      return;
    }
    if (_selectedSubject.isEmpty || !bySubject.containsKey(_selectedSubject)) {
      // Pick the subject with attempted topics & lowest average mastery first, else the first subject.
      String pick = bySubject.keys.first;
      double bestScore = double.infinity;
      for (final e in bySubject.entries) {
        final attempted = e.value.where((t) => asInt(t['attempted']) > 0).toList();
        if (attempted.isEmpty) continue;
        final avg = attempted.fold<double>(0, (sum, t) => sum + (asDoubleOrNull(t['mastery_pct']) ?? 0)) / attempted.length;
        if (avg < bestScore) {
          bestScore = avg;
          pick = e.key;
        }
      }
      _selectedSubject = pick;
      _initializedExpansion = false;
    }
    if (!_initializedExpansion) {
      _seedExpandedForSubject(bySubject[_selectedSubject] ?? const []);
      _initializedExpansion = true;
    }
  }

  void _seedExpandedForSubject(List<Map<String, dynamic>> items) {
    _expandedThemes.clear();
    final groups = _groupThemes(items);
    if (groups.isEmpty) return;
    final keys = _sortedGroupKeys(groups);
    // If there are only 1-2 themes, open them all; otherwise open the weakest theme (or first).
    if (keys.length <= 2) {
      _expandedThemes.addAll(keys);
      return;
    }
    String weakestKey = keys.first;
    double lowestAvg = double.infinity;
    for (final k in keys) {
      final list = groups[k]!.$3;
      final tried = list.where((t) => asInt(t['attempted']) > 0).toList();
      if (tried.isEmpty) continue;
      final avg = tried.fold<double>(0, (s, t) => s + (asDoubleOrNull(t['mastery_pct']) ?? 0)) / tried.length;
      if (avg < lowestAvg) {
        lowestAvg = avg;
        weakestKey = k;
      }
    }
    _expandedThemes.add(weakestKey);
  }

  Map<String, (int, String, List<Map<String, dynamic>>)> _groupThemes(List<Map<String, dynamic>> list) {
    final groups = <String, (int, String, List<Map<String, dynamic>>)>{};
    for (final t in list) {
      final u = resolveTopicUnit(t);
      groups.putIfAbsent(u.key, () => (u.order, u.label, []));
      groups[u.key]!.$3.add(t);
    }
    return groups;
  }

  List<String> _sortedGroupKeys(Map<String, (int, String, List<Map<String, dynamic>>)> groups) {
    final keys = groups.keys.toList();
    keys.sort((a, b) {
      final cmp = groups[a]!.$1.compareTo(groups[b]!.$1);
      return cmp != 0 ? cmp : groups[a]!.$2.compareTo(groups[b]!.$2);
    });
    return keys;
  }

  @override
  void didUpdateWidget(covariant TopicMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.topics != widget.topics) {
      final bySubject = _groupBySubject(widget.topics);
      if (_selectedSubject.isNotEmpty && !bySubject.containsKey(_selectedSubject)) {
        _selectedSubject = '';
        _initializedExpansion = false;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final bySubject = _groupBySubject(widget.topics);
    _syncSelection(bySubject);
    if (bySubject.isEmpty) return const SizedBox.shrink();

    final subjects = bySubject.keys.toList();
    final activeItems = bySubject[_selectedSubject] ?? const <Map<String, dynamic>>[];
    final groups = _groupThemes(activeItems);
    final keys = _sortedGroupKeys(groups);
    // Flat mode when there is only 1 ungrouped bucket OR every bucket has just 1 top-level topic
    // (e.g. Economics 1..3, Global Politics 1..4, Philosophy 1..8) — avoids useless 1-item accordions!
    final useFlatCard = (keys.length == 1 && keys.first == 'zz') || (keys.length > 1 && keys.every((k) => groups[k]!.$3.length == 1));
    final allExpanded = keys.isNotEmpty && keys.every(_expandedThemes.contains);
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.5);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (subjects.length > 1) ...[
        SizedBox(
          height: 40 + (scale - 1) * 28,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: subjects.length,
            separatorBuilder: (_, __) => const SizedBox(width: 6),
            itemBuilder: (_, i) {
              final sj = subjects[i];
              return PPChip(
                shortSubject(sj),
                icon: subjectIconKey(sj),
                selected: sj == _selectedSubject,
                onTap: () => setState(() {
                  _selectedSubject = sj;
                  _seedExpandedForSubject(bySubject[sj] ?? const []);
                }),
              );
            },
          ),
        ),
        const SizedBox(height: 10),
      ],
      // Compact 4-band mastery legend + quick sort & expand/collapse controls.
      Wrap(
        spacing: 10,
        runSpacing: 6,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Wrap(spacing: 10, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
            _legendDot(context, c, 'none', 'New'),
            _legendDot(context, c, 'weak', '<50%'),
            _legendDot(context, c, 'building', '<75%'),
            _legendDot(context, c, 'strong', '75%+'),
          ]),
          Wrap(spacing: 4, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => setState(() => _weakestFirst = !_weakestFirst),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Text(
                  _weakestFirst ? 'Syllabus' : 'Weakest',
                  style: PPType.mono(context, size: 10.5, color: _weakestFirst ? c.accent : c.muted),
                ),
              ),
            ),
            if (!useFlatCard && keys.length > 1)
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => setState(() {
                  if (allExpanded) {
                    _expandedThemes.clear();
                  } else {
                    _expandedThemes.addAll(keys);
                  }
                }),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Text(
                    allExpanded ? 'Collapse' : 'Expand all',
                    style: PPType.mono(context, size: 10.5, color: c.accent),
                  ),
                ),
              ),
          ]),
        ],
      ),
      const SizedBox(height: 10),
      if (useFlatCard)
        _flatSubjectCard(context, c, activeItems)
      else
        for (final k in keys) ...[
          _themeCard(context, c, k, groups[k]!.$2, groups[k]!.$3, reduce),
          const SizedBox(height: 8),
        ],
    ]);
  }

  Widget _legendDot(BuildContext context, PPColors c, String band, String label) {
    final (fill, _) = bandColors(c, band);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(2.5),
          border: band == 'none' ? Border.all(color: c.line2) : null,
        ),
      ),
      const SizedBox(width: 4),
      Text(label, style: PPType.body(context, size: 11, color: c.muted, height: 1.1)),
    ]);
  }

  List<Map<String, dynamic>> _sortTopics(List<Map<String, dynamic>> rawItems) {
    final items = List<Map<String, dynamic>>.of(rawItems);
    if (_weakestFirst) {
      items.sort((a, b) {
        final pa = asInt(a['attempted']) > 0 ? (asDoubleOrNull(a['mastery_pct']) ?? 101.0) : 101.0;
        final pb = asInt(b['attempted']) > 0 ? (asDoubleOrNull(b['mastery_pct']) ?? 101.0) : 101.0;
        final cmp = pa.compareTo(pb);
        return cmp != 0 ? cmp : _natCompare(asStr(a['topic']), asStr(b['topic']));
      });
    } else {
      items.sort((a, b) {
        final ua = resolveTopicUnit(a);
        final ub = resolveTopicUnit(b);
        final oc = ua.order.compareTo(ub.order);
        if (oc != 0) return oc;
        final ca = ua.code.isNotEmpty ? ua.code : asStr(a['topic']);
        final cb = ub.code.isNotEmpty ? ub.code : asStr(b['topic']);
        return _natCompare(ca, cb);
      });
    }
    return items;
  }

  int _natCompare(String a, String b) {
    final pa = RegExp(r'\d+|\D+').allMatches(a.toLowerCase()).map((m) => m.group(0)!).toList();
    final pb = RegExp(r'\d+|\D+').allMatches(b.toLowerCase()).map((m) => m.group(0)!).toList();
    final len = math.min(pa.length, pb.length);
    for (var i = 0; i < len; i++) {
      final na = int.tryParse(pa[i]);
      final nb = int.tryParse(pb[i]);
      final c = (na != null && nb != null) ? na.compareTo(nb) : pa[i].compareTo(pb[i]);
      if (c != 0) return c;
    }
    return pa.length.compareTo(pb.length);
  }

  Widget _flatSubjectCard(BuildContext context, PPColors c, List<Map<String, dynamic>> rawItems) {
    final items = _sortTopics(rawItems);
    return Material(
      color: c.paper,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: c.line)),
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        for (var i = 0; i < items.length; i++) _topicRow(context, c, items[i], topBorder: i > 0),
      ]),
    );
  }

  Widget _themeCard(BuildContext context, PPColors c, String key, String label, List<Map<String, dynamic>> rawItems, bool reduce) {
    final items = _sortTopics(rawItems);

    final tried = items.where((t) => asInt(t['attempted']) > 0).toList();
    final avgPct = tried.isEmpty
        ? null
        : (tried.fold<double>(0, (s, t) => s + (asDoubleOrNull(t['mastery_pct']) ?? 0)) / tried.length).round();
    final open = _expandedThemes.contains(key);

    return Material(
      color: c.paper,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: c.line)),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          onTap: () => setState(() {
            if (open) {
              _expandedThemes.remove(key);
            } else {
              _expandedThemes.add(key);
            }
          }),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: PPType.body(context, size: 13.5, weight: FontWeight.w600, height: 1.2),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '${tried.length}/${items.length}${avgPct == null ? '' : ' · $avgPct%'}',
                      style: PPType.mono(context, size: 10.5, color: c.muted),
                    ),
                  ]),
                  const SizedBox(height: 6),
                  // Inline mini heat-strip: instant macro scan even when collapsed.
                  Wrap(spacing: 3, runSpacing: 3, children: [
                    for (final t in items)
                      Builder(builder: (_) {
                        final pct = asInt(t['attempted']) > 0 ? asDoubleOrNull(t['mastery_pct']) : null;
                        final band = masteryBand(pct);
                        final (fill, _) = bandColors(c, band);
                        return Container(
                          width: 14,
                          height: 6,
                          decoration: BoxDecoration(
                            color: band == 'none' ? c.surface2 : fill,
                            borderRadius: BorderRadius.circular(2),
                            border: band == 'none' ? Border.all(color: c.line2, width: 0.7) : null,
                          ),
                        );
                      }),
                  ]),
                ]),
              ),
              const SizedBox(width: 8),
              AnimatedRotation(
                turns: open ? 0.5 : 0.0,
                duration: reduce ? Duration.zero : const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                child: PPIcon('chev-down', size: 16, color: c.muted),
              ),
            ]),
          ),
        ),
        if (reduce)
          if (open)
            Column(children: [
              for (var i = 0; i < items.length; i++) _topicRow(context, c, items[i]),
            ])
          else
            const SizedBox.shrink()
        else
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: open
                ? Column(children: [
                    for (var i = 0; i < items.length; i++) _topicRow(context, c, items[i]),
                  ])
                : const SizedBox.shrink(),
          ),
      ]),
    );
  }

  Widget _topicRow(BuildContext context, PPColors c, Map<String, dynamic> t, {bool topBorder = true}) {
    final topic = asStr(t['topic']);
    final pct = asInt(t['attempted']) > 0 ? asDoubleOrNull(t['mastery_pct']) : null;
    final band = masteryBand(pct);
    final (fill, ink) = bandColors(c, band);
    final resolved = resolveTopicUnit(t);
    final code = resolved.code.isNotEmpty ? resolved.code : syllabusCode(topic);
    final title = topicTitle(topic);
    final rowBg = band == 'none'
        ? Colors.transparent
        : (band == 'strong' ? c.accent.withValues(alpha: 0.14) : fill.withValues(alpha: 0.55));
    final barColor = band == 'none' ? c.line2 : (band == 'strong' ? c.accent : fill);

    return Semantics(
      button: true,
      label: '$topic, ${masteryBandLabel(pct)}',
      excludeSemantics: true,
      child: Material(
        color: rowBg,
        child: InkWell(
          onTap: () => widget.onTap(t),
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            decoration: topBorder ? BoxDecoration(border: Border(top: BorderSide(color: c.line))) : null,
            padding: const EdgeInsets.fromLTRB(0, 8, 10, 8),
            child: Row(children: [
              Container(
                width: 4,
                height: 24,
                margin: const EdgeInsets.only(right: 10),
                decoration: BoxDecoration(
                  color: barColor,
                  borderRadius: const BorderRadius.horizontal(right: Radius.circular(3)),
                ),
              ),
              if (code.isNotEmpty) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: band == 'strong' ? c.accent : c.surface2,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    code,
                    style: PPType.mono(context, size: 10.5, weight: FontWeight.w700, color: band == 'strong' ? c.onAccent : c.ink),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: PPType.body(context, size: 13, weight: FontWeight.w500, color: c.ink, height: 1.25),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: band == 'none' ? Colors.transparent : fill,
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Text(
                  pct == null ? '—' : '${pct.round()}%',
                  style: PPType.mono(context, size: 11.5, weight: FontWeight.w700, color: band == 'none' ? c.muted : ink),
                ),
              ),
              const SizedBox(width: 2),
              PPIcon('chev-right', size: 14, color: c.muted),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Bottom sheet for one topic: mastery ring, attempts, marks lost, and Practise / Revise.
Future<void> showTopicSheet(BuildContext context, Map<String, dynamic> t, NavController nav, {String? notebookLine, VoidCallback? onContinue}) {
  final c = PPColors.of(context);
  final topic = asStr(t['topic']);
  final subject = asStr(t['subject_name'], asStr(t['subject']));
  final attempted = asInt(t['attempted']);
  final total = asInt(t['total'], asInt(t['total_questions']));
  final correct = asInt(t['correct']);
  final partial = asInt(t['partial']);
  final wrong = asInt(t['wrong']);
  final pct = attempted > 0 ? asDoubleOrNull(t['mastery_pct']) : null;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: c.bg,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SheetHandle(),
          const SizedBox(height: 8),
          Row(children: [
            SizedBox(width: 64, height: 64, child: CustomPaint(painter: MasteryRingPainter(pct == null ? null : pct / 100, c.accent, c.line))),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                MonoLabel('${shortSubject(subject)} · ${topicGroup(topic).$2}'),
                const SizedBox(height: 2),
                Text(topic, style: PPType.display(ctx, size: 20, weight: FontWeight.w600)),
                Text(masteryBandLabel(pct), style: PPType.body(ctx, size: 13, color: c.muted)),
              ]),
            ),
          ]),
          const SizedBox(height: 18),
          Row(children: [
            _kv(ctx, c, 'Tried', total > 0 ? '$attempted of $total' : '$attempted'),
            _kv(ctx, c, 'Got it', '$correct'),
            _kv(ctx, c, 'Partly', '$partial'),
            _kv(ctx, c, 'Missed', '$wrong'),
          ]),
          if (attempted > 0) ...[
            const SizedBox(height: 12),
            Semantics(
              label: 'Marks: $correct got it, $partial partly, $wrong missed',
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: SizedBox(
                  height: 8,
                  child: Row(children: [
                    if (correct > 0) Expanded(flex: correct, child: Container(color: c.ok)),
                    if (partial > 0) Expanded(flex: partial, child: Container(color: c.warn)),
                    if (wrong > 0) Expanded(flex: wrong, child: Container(color: c.bad)),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              wrong + partial == 0
                  ? 'No marks lost so far.'
                  : 'Marks lost on ${wrong + partial} of $attempted questions. Redo those first.',
              style: PPType.body(ctx, size: 13, color: c.muted),
            ),
          ],
          if (notebookLine != null) ...[
            const SizedBox(height: 14),
            PPCard(
              radius: 14,
              padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
              onTap: onContinue == null
                  ? null
                  : () {
                      Navigator.pop(ctx);
                      onContinue();
                    },
              child: Row(children: [
                const MonoLabel('Notebook'),
                const SizedBox(width: 10),
                Expanded(child: Text(notebookLine, style: PPType.body(ctx, size: 14))),
                if (onContinue != null) Text('Continue', style: PPType.body(ctx, size: 14, weight: FontWeight.w600)),
              ]),
            ),
          ],
          const SizedBox(height: 18),
          Row(children: [
            Expanded(
              child: PPButton('Revise', expand: true, height: 48, onPressed: () {
                Navigator.pop(ctx);
                nav.openNote(subject: subject, topic: topic);
              }),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: PPButton('Practise', kind: BtnKind.primary, expand: true, height: 48, onPressed: () {
                Navigator.pop(ctx);
                nav.openBank(BankRequest(subject: subject, topic: topic, sort: 'weakest'));
              }),
            ),
          ]),
        ]),
      ),
    ),
  );
}

Widget _kv(BuildContext context, PPColors c, String k, String v) => Expanded(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(v, style: PPType.display(context, size: 18, weight: FontWeight.w600)),
        Text(k, style: PPType.body(context, size: 12, color: c.muted, height: 1.2)),
      ]),
    );

/// Ring for a mastery value in 0..1; null means not started (shown as "—"),
/// which is different from 0% (tried, nothing right yet).
class MasteryRingPainter extends CustomPainter {
  final double? value;
  final Color color;
  final Color track;
  final bool label;
  MasteryRingPainter(this.value, this.color, this.track, {this.label = true});
  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.shortestSide < 50 ? 3.5 : 6.0;
    final r = math.min(size.width, size.height) / 2 - stroke / 2 - 1;
    final center = size.center(Offset.zero);
    final base = Paint()
      ..color = track
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    canvas.drawCircle(center, r, base);
    final v = value;
    if (v != null && v > 0) {
      canvas.drawArc(Rect.fromCircle(center: center, radius: r), -math.pi / 2, 2 * math.pi * v.clamp(0, 1), false,
          base
            ..color = color
            ..strokeCap = StrokeCap.round);
    }
    if (!label) return;
    final tp = TextPainter(
      text: TextSpan(text: v == null ? '—' : '${(v * 100).round()}%', style: TextStyle(fontFamily: 'InterTight', fontSize: 14, fontWeight: FontWeight.w700, color: color)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  bool shouldRepaint(MasteryRingPainter old) => old.value != value || old.color != color || old.track != track;
}
