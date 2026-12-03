import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../theme/tokens.dart';

enum AuthStatus { unknown, signedOut, signedIn }

enum SyncState { synced, syncing, offline, retry }

/// App-wide state: who is signed in, look-and-feel choices, the practice pack
/// being built, and small status signals (sync, PDF queue).
class AppState extends ChangeNotifier {
  final Api api = Api.instance;
  SharedPreferences? _prefs;

  AuthStatus auth = AuthStatus.unknown;
  User? user;

  PPTheme theme = PPTheme.light;
  final Map<PPTheme, String> _accentIds = {};
  String? _localAvatar;

  /// How the question list shows: 'list' (compact rows) or 'feed' (full questions).
  String bankView = 'list';

  /// Questions currently in the pack builder.
  final List<Question> packItems = [];

  SyncState sync = SyncState.synced;
  int _inFlight = 0;

  int readyPdfs = 0;
  bool pdfBuilding = false;
  Timer? _pdfTimer;

  String maintenance = '';

  /// True while a request is slow because the server is waking up.
  bool serverWaking = false;

  /// The note the student read last: {id, title, subject, page, pages}.
  Map<String, dynamic> lastNote = {};

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    await api.load();
    theme = ppThemeFromName(_prefs!.getString('ib_studio_theme'));
    for (final t in PPTheme.values) {
      final v = _prefs!.getString('pp_accent_${t.name}');
      if (v != null) _accentIds[t] = v;
    }
    bankView = _prefs!.getString('pp_bank_view') == 'feed' ? 'feed' : 'list';
    final pk = _prefs!.getString('pp_pack_items');
    if (pk != null) {
      try {
        packItems.addAll(asList(jsonDecode(pk)).map((e) => Question(asMap(e))));
      } catch (_) {}
    }
    final ln = _prefs!.getString('pp_last_note');
    if (ln != null) {
      try {
        lastNote = asMap(jsonDecode(ln));
      } catch (_) {}
    }
    api.onSlow = (slow) {
      serverWaking = slow;
      notifyListeners();
    };
    api.onUnauthorized = () {
      if (auth == AuthStatus.signedIn) {
        auth = AuthStatus.signedOut;
        user = null;
        notifyListeners();
      }
    };
    api.onMaintenance = (reason) {
      maintenance = reason;
      notifyListeners();
    };
    if (!api.hasSession) {
      auth = AuthStatus.signedOut;
      // Start waking the free server while the student types.
      api.warmUp();
    } else {
      await refreshMe();
    }
    notifyListeners();
  }

  // ---------- Look and feel ----------
  AccentOption get accent => accentFor(theme, _accentIds[theme]);

  void setTheme(PPTheme t) {
    theme = t;
    _prefs?.setString('ib_studio_theme', t.name);
    notifyListeners();
  }

  void setAccent(String id) {
    _accentIds[theme] = id;
    _prefs?.setString('pp_accent_${theme.name}', id);
    notifyListeners();
  }

  void setBankView(String v) {
    bankView = v;
    _prefs?.setString('pp_bank_view', v);
    notifyListeners();
  }

  String get _avatarKey => 'pp_avatar_${user?.id ?? user?.username ?? 'anon'}';

  /// The chosen profile icon id, or null for the initial.
  String? get avatar {
    final server = user?.avatar;
    if (server != null && server.isNotEmpty) return server;
    final l = _localAvatar ?? _prefs?.getString(_avatarKey);
    return (l == null || l.isEmpty) ? null : l;
  }

  Future<void> setAvatar(String? id) async {
    _localAvatar = id ?? '';
    await _prefs?.setString(_avatarKey, id ?? '');
    if (user != null) {
      user = User(
        id: user!.id,
        username: user!.username,
        displayName: user!.displayName,
        role: user!.role,
        isRootOwner: user!.isRootOwner,
        avatar: id,
        subjects: user!.subjects,
      );
    }
    notifyListeners();
    // Also saved to the account so it follows the student (ignored if the server doesn't store it yet).
    try {
      await api.patch('/api/auth/profile', {'avatar': id});
    } catch (_) {}
  }

  void rememberNote(Map<String, dynamic> note) {
    lastNote = note;
    _prefs?.setString('pp_last_note', jsonEncode(note));
    notifyListeners();
  }

  // ---------- Auth ----------
  Future<void> refreshMe() async {
    try {
      final d = asMap(await api.get('/api/auth/me'));
      if (asBool(d['authenticated']) && d['user'] != null) {
        user = User.fromJson(d['user']);
        auth = AuthStatus.signedIn;
        _localAvatar = null;
        _startPdfPolling();
      } else {
        auth = AuthStatus.signedOut;
      }
    } on ApiException catch (e) {
      // Offline but we have a session: let the student in; screens show cached errors.
      auth = e.offline ? AuthStatus.signedIn : AuthStatus.signedOut;
      if (e.offline) sync = SyncState.offline;
    }
    notifyListeners();
  }

  Future<void> signIn(String mode, Map<String, dynamic> body) async {
    final path = mode == 'register' ? '/api/auth/register' : '/api/auth/login';
    dynamic r;
    try {
      r = await api.post(path, body);
    } on ApiException catch (e) {
      if (e.status == 404) {
        // The server answered, but not with PaperPilot's sign-in.
        final host = Uri.tryParse(api.baseUrl)?.host ?? api.baseUrl;
        throw ApiException(404,
            'Couldn\'t find PaperPilot\'s sign-in at $host (404). Update the app to the newest version, or tell your teacher this message.');
      }
      rethrow;
    }
    final d = asMap(r);
    user = d['user'] != null ? User.fromJson(d['user']) : null;
    if (user == null) {
      await refreshMe();
      return;
    }
    auth = AuthStatus.signedIn;
    _startPdfPolling();
    notifyListeners();
  }

  Future<void> signOut() async {
    try {
      await api.post('/api/auth/logout');
    } catch (_) {}
    await api.clearSession();
    _pdfTimer?.cancel();
    user = null;
    auth = AuthStatus.signedOut;
    notifyListeners();
  }

  void setUser(User u) {
    user = u;
    notifyListeners();
  }

  // ---------- Writes with a sync signal ----------
  Future<T> write<T>(Future<T> Function() fn) async {
    _inFlight++;
    sync = SyncState.syncing;
    notifyListeners();
    try {
      final r = await fn();
      _inFlight--;
      sync = _inFlight > 0 ? SyncState.syncing : SyncState.synced;
      notifyListeners();
      return r;
    } on ApiException catch (e) {
      _inFlight--;
      sync = e.offline ? SyncState.offline : SyncState.retry;
      notifyListeners();
      rethrow;
    }
  }

  // ---------- Pack ----------
  bool inPack(int qid) => packItems.any((q) => q.id == qid);

  void togglePack(Question q) {
    final i = packItems.indexWhere((x) => x.id == q.id);
    if (i >= 0) {
      packItems.removeAt(i);
    } else {
      packItems.add(q);
    }
    _savePack();
    notifyListeners();
  }

  void setPack(List<Question> qs) {
    packItems
      ..clear()
      ..addAll(qs);
    _savePack();
    notifyListeners();
  }

  void removeFromPack(int qid) {
    packItems.removeWhere((q) => q.id == qid);
    _savePack();
    notifyListeners();
  }

  void _savePack() {
    _prefs?.setString('pp_pack_items', jsonEncode(packItems.map((q) => q.raw).toList()));
  }

  // ---------- PDF queue ----------
  void _startPdfPolling() {
    _pdfTimer?.cancel();
    refreshPdfQueue();
    _pdfTimer = Timer.periodic(const Duration(seconds: 20), (_) => refreshPdfQueue());
  }

  /// Latest PDF queue payload (`queue`, `my_ready_pdfs`, `storage`).
  Map<String, dynamic> pdfQueue = {};

  Future<Map<String, dynamic>> refreshPdfQueue() async {
    try {
      final d = asMap(await api.get('/api/export/pdf-queue'));
      pdfQueue = d;
      final q = asMap(d['queue']);
      final ready = asList(d['my_ready_pdfs']);
      final building = asInt(q['my_position']) > 0;
      if (ready.length != readyPdfs || building != pdfBuilding) {
        readyPdfs = ready.length;
        pdfBuilding = building;
      }
      notifyListeners();
      return d;
    } catch (_) {
      return pdfQueue;
    }
  }

  @override
  void dispose() {
    _pdfTimer?.cancel();
    super.dispose();
  }
}
