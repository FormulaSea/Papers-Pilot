import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../core/class_room.dart';
import '../core/bank_filters.dart';
import '../core/coursework.dart';
import '../core/fcm_service.dart';
import '../core/models.dart';
import '../core/notification_service.dart';
import '../core/offline_pack_sync.dart';
import '../core/offline_store.dart';
import '../core/own_photo.dart';
import '../core/zk_crypto.dart';
import '../theme/tokens.dart';
import '../widgets/ink.dart';
import '../widgets/net_image.dart';

enum AuthStatus { unknown, signedOut, signedIn }

enum SyncState { synced, syncing, offline, retry }

/// App-wide state: who is signed in, look-and-feel choices, the practice pack
/// being built, local on-device PDFs, and offline write outbox status.
class AppState extends ChangeNotifier {
  final Api api;
  final OfflineStore store;
  SharedPreferences? _prefs;
  bool _disposed = false;
  bool get isDisposed => _disposed;

  void Function(bool slow)? _onSlowCb;
  void Function()? _onUnauthorizedCb;
  void Function(String reason)? _onMaintenanceCb;

  AppState({Api? api, OfflineStore? store})
      : api = api ?? Api.instance,
        store = store ?? OfflineStore.instance;

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  static const _kCachedUser = 'pp_cached_user';

  /// Id of the last account whose data is on this device. Unlike [_kCachedUser] it is NOT cleared
  /// when the session merely ends (expired cookie, `/me` says unauthenticated); only an explicit
  /// sign-out clears it, after the user's data was purged. Sign-in compares against it so the next
  /// student never inherits the previous student's local data.
  static const _kLastUserId = 'pp_last_user_id';

  Future<int?> _previousUserId(SharedPreferences p) async {
    final id = p.getInt(_kLastUserId);
    if (id != null && id != 0) return id;
    // Legacy installs: fall back to the cached user written by older builds.
    final raw = p.getString(_kCachedUser);
    if (raw != null && raw.isNotEmpty) {
      try {
        final u = User.fromJson(jsonDecode(raw));
        if (u.id != 0) return u.id;
      } catch (_) {}
    }
    return null;
  }

  /// True when local data may belong to someone other than [next]. Order of evidence: the explicit
  /// last-user marker, the legacy cached user, then the `u_<id>` scopes found on disk (covers devices
  /// where the old sign-out bug already removed both markers). With no owner determinable, the
  /// low-risk UI prefs are purged but the (empty-by-definition) offline stores are left alone.
  Future<bool> _isDifferentOwner(SharedPreferences p, int next) async {
    final prev = await _previousUserId(p);
    if (prev != null) return prev != next;
    final owners = await store.diskOwnerIds();
    if (owners.isNotEmpty) return owners.any((id) => id != next);
    for (final k in const ['pp_pack_items', 'pp_pack_saved_ids', 'pp_last_note', 'pp_dismissed_ann']) {
      await p.remove(k);
    }
    await BankFilters.clearAllFromPrefs(p);
    return false;
  }

  Future<void> _wipeLocalUserData(SharedPreferences p) async {
    OfflineVaultSync.instance.cancel();
    ZkVaultSession.instance.lock();
    _forgetPhoto();
    classInfo = const ClassInfo();
    await store.purgeAllUserData(keepUnsent: true);
    await NotificationService.instance.cancelAll();
    await p.remove('pp_pack_items');
    await p.remove('pp_pack_saved_ids');
    _savedPackIds = '';
    await p.remove('pp_last_note');
    await p.remove('pp_dismissed_ann');
    await BankFilters.clearAllFromPrefs(p);
    packItems.clear();
    _clearNoteState();
    localPdfs = const [];
    outboxCount = 0;
    deadLetterCount = 0;
  }

  AuthStatus auth = AuthStatus.unknown;
  User? user;

  PPTheme theme = PPTheme.light;

  /// The experimental theme chosen on this device, or ''. The account keeps the ordinary one under it.
  String _extraTheme = '';
  final Map<PPTheme, String> _accentIds = {};
  String? _localAvatar;

  /// How the question list shows: 'list' (compact rows) or 'feed' (full questions).
  String bankView = 'list';

  /// Length of a timed paper in minutes, as last chosen on this device.
  int timedMinutes = 25;

  /// Questions currently in the pack builder.
  final List<Question> packItems = [];

  SyncState sync = SyncState.synced;
  int _inFlight = 0;
  int outboxCount = 0;
  bool _drainingOutbox = false;

  /// Locally generated on-device practice pack PDFs.
  List<LocalPackPdf> localPdfs = const [];
  bool pdfBuilding = false;
  int get readyPdfs => localPdfs.length;

  String maintenance = '';
  bool maintenanceDismissed = false;

  /// True while a request is slow because the server is waking up.
  bool serverWaking = false;

  /// The note the student read last: {id, title, subject, page, pages}.
  Map<String, dynamic> lastNote = {};
  Timer? _lastNoteSyncTimer;

  /// Reading progress recorded on this device since the notes list was loaded,
  /// keyed by note id. Same shape as `read` on /api/notes.
  final Map<int, Map<String, dynamic>> noteReads = {};

  /// Bumped on every change to [noteReads], so screens that select on AppState rebuild
  /// when an existing note's progress changes (its map length stays the same).
  int noteReadsVersion = 0;
  Timer? _noteReadTimer;
  Timer? _packDraftSyncTimer;

  /// Fast local-only initialization (never blocks `runApp()` on network I/O).
  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    if (_disposed) return;
    await api.load();
    if (_disposed) return;

    var cid = _prefs!.getString('pp_client_id_v1');
    if (cid == null || cid.length < 6) {
      cid = InkDoc.clientId;
      unawaited(_prefs!.setString('pp_client_id_v1', cid));
    } else {
      InkDoc.clientId = cid;
    }

    theme = ppThemeFromName(_prefs!.getString('ib_studio_theme'));
    _extraTheme = _prefs!.getString('pp_xtheme') ?? '';
    if (_extraTheme.isNotEmpty) theme = ppThemeFromName(_extraTheme);
    for (final t in PPTheme.values) {
      final v = _prefs!.getString('pp_accent_${t.name}');
      if (v != null) _accentIds[t] = v;
    }
    bankView = _prefs!.getString('pp_bank_view') == 'feed' ? 'feed' : 'list';
    timedMinutes = (_prefs!.getInt('pp_timed_minutes') ?? 25).clamp(5, 120);

    final pk = _prefs!.getString('pp_pack_items');
    if (pk != null) {
      try {
        packItems.addAll(asList(jsonDecode(pk)).map((e) => Question(asMap(e))));
      } catch (_) {}
    }
    _savedPackIds = _prefs!.getString('pp_pack_saved_ids') ?? '';
    final ln = _prefs!.getString('pp_last_note');
    if (ln != null) {
      try {
        lastNote = asMap(jsonDecode(ln));
      } catch (_) {}
    }

    _onSlowCb = (slow) {
      if (_disposed || serverWaking == slow) return;
      serverWaking = slow;
      notifyListeners();
    };
    api.onSlow = _onSlowCb;
    _onUnauthorizedCb = () {
      if (_disposed) return;
      if (auth == AuthStatus.signedIn) {
        OfflineVaultSync.instance.cancel();
        ZkVaultSession.instance.lock();
        auth = AuthStatus.signedOut;
        user = null;
        _localAvatar = null;
        store.sessionEnded();
        unawaited(NotificationService.instance.cancelAll());
        NotificationService.instance.setUserScope(null);
        packItems.clear();
        _clearNoteState();
        localPdfs = const [];
        outboxCount = 0;
        deadLetterCount = 0;
        unawaited(api.clearSession());
        FcmService.instance.clearRegistrationCache();
        notifyListeners();
      }
    };
    api.onUnauthorized = _onUnauthorizedCb;
    _onMaintenanceCb = (reason) {
      if (_disposed) return;
      if (maintenance != reason) {
        maintenance = reason;
        maintenanceDismissed = false;
        notifyListeners();
      }
    };
    api.onMaintenance = _onMaintenanceCb;

    if (!api.hasSession) {
      auth = AuthStatus.signedOut;
      store.setUserScope(null);
      NotificationService.instance.setUserScope(null);
      unawaited(api.warmUp());
    } else {
      // Restore cached user immediately so first frame renders instantly without ANR/hang.
      final rawUser = _prefs!.getString(_kCachedUser);
      if (rawUser != null && rawUser.isNotEmpty) {
        try {
          user = User.fromJson(jsonDecode(rawUser));
          store.setUserScope(user?.id);
          NotificationService.instance.setUserScope(user?.id);
          _applyUiPrefsFromUser(user);
        } catch (_) {}
      }
      // A session without a known student (it ended earlier) would drop every answer: wait for the server instead.
      if (user != null) auth = AuthStatus.signedIn;
      unawaited(_postBootSync());
    }
    notifyListeners();
  }

  Future<void> _postBootSync() async {
    await refreshLocalPdfs();
    await _refreshOutboxCount();
    await refreshDeadLetters();
    unawaited(OfflineVaultSync.instance.refreshStats());
    await refreshMe();
    if (auth == AuthStatus.unknown) {
      auth = AuthStatus.signedOut;
      notifyListeners();
    }
    if (auth == AuthStatus.signedIn) {
      unawaited(drainOutbox());
      unawaited(NotificationService.instance.checkCloudCoachNudges(api));
    }
  }

  // ---------- Look and feel ----------
  AccentOption get accent => accentFor(theme, _accentIds[theme]);

  void _applyUiPrefsFromUser(User? u) {
    if (u == null || u.uiPrefs.isEmpty) return;
    final serverTheme = asStr(u.uiPrefs['theme']);
    if (serverTheme.isNotEmpty) {
      final ordinary = ppThemeFromName(serverTheme);
      _prefs?.setString('ib_studio_theme', ordinary.name);
      if (_extraTheme.isEmpty) theme = ordinary;
    }
    final rawAccent = u.uiPrefs['accent'];
    if (rawAccent is Map) {
      for (final t in PPTheme.values) {
        final col = asStr(rawAccent[t.name]);
        if (col.isNotEmpty) {
          _accentIds[t] = col;
          _prefs?.setString('pp_accent_${t.name}', col);
        }
      }
    } else if (rawAccent is String && rawAccent.isNotEmpty) {
      final ordinary = theme.isExperimental ? ppThemeFromName(serverTheme) : theme;
      _accentIds[ordinary] = rawAccent;
      _prefs?.setString('pp_accent_${ordinary.name}', rawAccent);
    }
    final rawLast = u.uiPrefs['last_note'];
    if (rawLast is Map && lastNote.isEmpty) {
      final ln = asMap(rawLast);
      if (asInt(ln['id']) > 0) {
        lastNote = ln;
        _prefs?.setString('pp_last_note', jsonEncode(ln));
      }
    }
  }

  void setTheme(PPTheme t) {
    if (theme == t) return;
    theme = t;
    if (!tourSandboxActive) {
      if (t.isExperimental) {
        // As on the website, an experimental theme belongs to this device only.
        _extraTheme = t.name;
        _prefs?.setString('pp_xtheme', t.name);
      } else {
        _extraTheme = '';
        _prefs?.remove('pp_xtheme');
        _prefs?.setString('ib_studio_theme', t.name);
        _syncUiPrefs({'theme': t.name});
      }
    }
    notifyListeners();
  }

  void setAccent(String id) {
    if (theme.isExperimental || _accentIds[theme] == id) return;
    _accentIds[theme] = id;
    if (!tourSandboxActive) {
      _prefs?.setString('pp_accent_${theme.name}', id);
      _syncUiPrefs({'accent': {theme.name: accentFor(theme, id).id}});
    }
    notifyListeners();
  }

  /// Notifications read on any device: kept on the account, the same list the website keeps.
  Set<String> get noticesRead => {for (final id in asList(user?.uiPrefs['ann_read'])) '$id'};
  void saveNoticesRead(Iterable<String> ids) {
    final list = ids.toList();
    if (auth != AuthStatus.signedIn || tourSandboxActive) return;
    if (user != null) {
      user = user!.copyWith(uiPrefs: {...user!.uiPrefs, 'ann_read': list});
      _cacheUser(user);
    }
    final uid = user?.id;
    final epoch = api.sessionEpoch;
    final body = {'ui_prefs': {'ann_read': list}};
    unawaited(api.patch('/api/auth/profile', body).catchError((Object e) async {
      if (e is ApiException && e.shouldQueue && auth == AuthStatus.signedIn && user?.id == uid && api.sessionEpoch == epoch) {
        await queueOfflineWrite(method: 'PATCH', path: '/api/auth/profile', body: body, dedupeKey: 'ui_prefs:ann_read');
      }
      return null;
    }));
  }

  /// Sends only what was changed here: the other colours may have been changed on the website since.
  void _syncUiPrefs(Map<String, dynamic> payload) {
    if (auth != AuthStatus.signedIn || tourSandboxActive) return;
    if (user != null) {
      user = user!.copyWith(uiPrefs: {
        ...user!.uiPrefs,
        ...payload,
        if (payload['accent'] is Map) 'accent': {...asMap(user!.uiPrefs['accent']), ...asMap(payload['accent'])},
      });
      _cacheUser(user);
    }
    unawaited(api.patch('/api/auth/profile', {'ui_prefs': payload}).catchError((_) => null));
  }

  void setBankView(String v) {
    if (bankView == v) return;
    bankView = v;
    if (!tourSandboxActive) {
      _prefs?.setString('pp_bank_view', v);
    }
    notifyListeners();
  }

  /// No notify: the slider that sets it redraws itself.
  void setTimedMinutes(int v) {
    timedMinutes = v;
    if (!tourSandboxActive) {
      _prefs?.setInt('pp_timed_minutes', v);
    }
  }

  String get _avatarKey => 'pp_avatar_${user?.id ?? user?.username ?? 'anon'}';

  /// The chosen profile icon id, or null for the initial.
  /// A saved "plane" (the paper plane, before the lanterns) is the lantern now, as on the website.
  String? get avatar {
    final server = user?.avatar;
    if (server != null && server.isNotEmpty) return server == 'plane' ? 'lantern' : server;
    final l = _localAvatar ?? _prefs?.getString(_avatarKey);
    if (l == 'plane') return 'lantern';
    return (l == null || l.isEmpty) ? null : l;
  }

  Future<void> setAvatar(String? id) async {
    if (tourSandboxActive) return;
    _localAvatar = id ?? '';
    await _prefs?.setString(_avatarKey, id ?? '');
    if (user != null) {
      user = user!.copyWith(avatar: id, clearAvatar: id == null);
      _cacheUser(user);
    }
    notifyListeners();
    try {
      await api.patch('/api/auth/profile', {'avatar': id});
    } catch (_) {}
  }

  // ---------- The student's own photo ----------

  ({int user, String version, Uint8List bytes, String image})? _photo;
  final Map<String, DateTime> _photoAsked = {};

  void _forgetPhoto() {
    _photo = null;
    _photoAsked.clear();
    unawaited(OwnPhoto.forget());
  }

  /// The student's own photo, shown instead of an icon. Null while it is not on this phone yet.
  Uint8List? get photo {
    final u = user, v = u?.photo;
    if (u == null || v == null || tourSandboxActive) return null;
    final p = _photo;
    if (p != null && p.user == u.id && p.version == v) return p.bytes;
    final ask = '${u.id} $v', now = DateTime.now();
    if (_photoAsked[ask]?.isAfter(now) != true) {
      _photoAsked[ask] = now.add(const Duration(seconds: 30));
      unawaited(_loadPhoto(u.id, v));
    }
    return null;
  }

  void _showPhoto(int id, String version, String image) {
    final bytes = OwnPhoto.bytesOf(image);
    if (bytes == null) return;
    _photo = (user: id, version: version, bytes: bytes, image: image);
    if (user!.photo != version) {
      user = user!.withPhoto(version);
      _cacheUser(user);
    }
    notifyListeners();
  }

  Future<void> _loadPhoto(int id, String version) async {
    final kept = await OwnPhoto.read(id, version);
    if (user?.id != id || user?.photo != version) return;
    if (kept != null) return _showPhoto(id, version, kept);
    final epoch = api.sessionEpoch;
    try {
      final d = asMap(await api.get('/api/auth/photo'));
      final v = asStr(d['photo']), image = asStr(d['image']);
      if (epoch != api.sessionEpoch || user?.id != id || user?.photo != version || v.isEmpty) return;
      _showPhoto(id, v, image);
      await OwnPhoto.keep(id, v, image);
    } on ApiException catch (e) {
      if (e.status != 404 || epoch != api.sessionEpoch || user?.id != id || user?.photo != version) return;
      user = user!.withPhoto(null);
      _cacheUser(user);
      notifyListeners();
    } catch (_) {}
  }

  /// Saves a photo made by [OwnPhoto.prepare].
  Future<void> savePhoto(String image) async {
    final id = user?.id, epoch = api.sessionEpoch;
    if (id == null || tourSandboxActive) return;
    final d = asMap(await api.post('/api/auth/photo', {'image': image}));
    final v = asStr(d['photo']), small = asStr(d['image']);
    if (epoch != api.sessionEpoch || user?.id != id || v.isEmpty) return;
    _showPhoto(id, v, small);
    await OwnPhoto.keep(id, v, small);
  }

  /// Takes the photo away, on the server too, and shows [icon] unless [keepIcon]. Returns the photo, to put it back
  /// with [savePhoto]. When the server cannot be asked the photo stays and this throws.
  Future<String?> removePhoto({String? icon, bool keepIcon = false}) async {
    final u = user, had = _photo, before = _localAvatar;
    if (u == null || u.photo == null || tourSandboxActive) return null;
    final epoch = api.sessionEpoch;
    if (!keepIcon) _localAvatar = icon ?? '';
    user = (keepIcon ? u : u.copyWith(avatar: icon, clearAvatar: icon == null)).withPhoto(null);
    notifyListeners();
    try {
      await api.patch('/api/auth/profile', {if (!keepIcon) 'avatar': icon, 'photo': null});
    } catch (_) {
      if (epoch == api.sessionEpoch && user?.id == u.id && user?.photo == null) {
        _localAvatar = before;
        user = user!.copyWith(avatar: u.avatar, clearAvatar: u.avatar == null).withPhoto(u.photo);
        notifyListeners();
      }
      rethrow;
    }
    if (epoch != api.sessionEpoch || user?.id != u.id) return null;
    if (!keepIcon) await _prefs?.setString(_avatarKey, icon ?? '');
    _cacheUser(user);
    _forgetPhoto();
    return had?.image;
  }

  /// Forgets everything about the signed-in student's reading: the last note, local
  /// reading progress and any pending sync, so nothing leaks into the next account.
  void _clearNoteState() {
    CourseworkStore.instance.reset();
    lastNote = {};
    noteReads.clear();
    noteReadsVersion++;
    _noteReadTimer?.cancel();
    _noteReadTimer = null;
    _noteReadSend = null;
    _packDraftSyncTimer?.cancel();
    _packDraftSyncTimer = null;
    _lastNoteSyncTimer?.cancel();
    _lastNoteSyncTimer = null;
    NetImage.clearCache();
  }

  /// First-visit flags shared with the website (ui_prefs.onboarding).
  Map<String, dynamic> get onboarding => asMap(user?.uiPrefs['onboarding']);

  void setOnboarding(Map<String, bool> patch) {
    final cur = onboarding;
    final changed = patch.entries.any((e) => asBool(cur[e.key]) != e.value);
    if (!changed || user == null || tourSandboxActive) return;
    user = user!.copyWith(uiPrefs: {...user!.uiPrefs, 'onboarding': {...cur, ...patch}});
    _cacheUser(user);
    notifyListeners();
    if (auth == AuthStatus.signedIn) {
      unawaited(api.patch('/api/auth/profile', {'ui_prefs': {'onboarding': patch}}).catchError((_) => null));
    }
  }

  /// Coursework checklists shared with the website (ui_prefs.coursework): {piece: {done: [ticks], due: date}}.
  Map<String, dynamic> get coursework => asMap(user?.uiPrefs['coursework']);

  /// One tick, or the draft date ('' takes it off). The server merges ticks one by one; without a connection the
  /// change waits with the other offline changes.
  void saveCoursework(String key, {String? tick, bool on = false, String? due}) {
    if (user == null || tourSandboxActive) return;
    final entry = Map<String, dynamic>.of(asMap(coursework[key]));
    final patch = <String, dynamic>{};
    if (tick != null) {
      final done = {for (final t in asList(entry['done'])) '$t'};
      on ? done.add(tick) : done.remove(tick);
      entry['done'] = done.toList()..sort();
      patch['set'] = {tick: on};
    }
    if (due != null) {
      entry['due'] = due;
      patch['due'] = due.isEmpty ? null : due;
    }
    // When it was set: a change made offline and sent late must not undo a later one from the website
    patch['at'] = {tick ?? 'due': clock().millisecondsSinceEpoch ~/ 1000};
    user = user!.copyWith(uiPrefs: {...user!.uiPrefs, 'coursework': {...coursework, key: entry}});
    _cacheUser(user);
    notifyListeners();
    if (auth == AuthStatus.signedIn) unawaited(_sendCoursework(key, tick ?? 'due', patch));
  }

  Future<void> _sendCoursework(String key, String what, Map<String, dynamic> patch) async {
    final body = {
      'ui_prefs': {
        'coursework': {key: patch},
      },
    };
    final dedupe = 'coursework:$key:$what';
    try {
      await write(() => api.patch('/api/auth/profile', body));
      // An older offline change of the same tick must not undo this one.
      await removeOutboxKey(dedupe);
    } on ApiException catch (e) {
      if (e.shouldQueue) await queueOfflineWrite(method: 'PATCH', path: '/api/auth/profile', body: body, dedupeKey: dedupe);
    } catch (_) {}
  }

  ({int nid, int page, int? uid})? _noteReadSend;

  Future<void> _flushNoteRead() async {
    _noteReadTimer?.cancel();
    _noteReadTimer = null;
    final r = _noteReadSend;
    _noteReadSend = null;
    if (r != null) await _sendNoteRead(r.nid, r.page, r.uid);
  }

  /// Saves the reading position. Without a connection it waits in the outbox like any other change; the server
  /// goes by the time of reading, so an old position sent late never replaces a newer one.
  Future<void> _sendNoteRead(int nid, int page, int? uid) async {
    final furthest = asInt(noteReads[nid]?['max_page']);
    try {
      await api.post('/api/notes/$nid/read', {'page': page, if (furthest > page) 'max_page': furthest});
      if (user?.id == uid) setOnboarding({'note': true});
    } on ApiException catch (e) {
      if (e.shouldQueue) await _queueNoteRead(nid, page, uid);
    } catch (_) {}
  }

  Future<void> _queueNoteRead(int nid, int page, int? uid) async {
    if (_disposed || uid == null || user?.id != uid) return;
    final furthest = asInt(noteReads[nid]?['max_page']);
    await queueOfflineWrite(
      method: 'POST',
      path: '/api/notes/$nid/read',
      body: {'page': page, if (furthest > page) 'max_page': furthest},
      dedupeKey: 'note_read:$nid',
    );
  }

  void rememberNote(Map<String, dynamic> note) {
    lastNote = note;
    final nid = asInt(note['id']);
    final page = asInt(note['page'], 1);
    if (nid > 0 && !tourSandboxActive) {
      final prev = noteReads[nid] ?? const {};
      final pages = asInt(note['pages'], asInt(prev['page_count']));
      noteReads[nid] = {
        'last_page': page,
        'max_page': page > asInt(prev['max_page']) ? page : asInt(prev['max_page']),
        'page_count': pages,
        'opened_at': DateTime.now().toUtc().toIso8601String(),
      };
      noteReadsVersion++;
      if (auth == AuthStatus.signedIn) {
        _noteReadTimer?.cancel();
        final uid = user?.id;
        _noteReadSend = (nid: nid, page: page, uid: uid);
        _noteReadTimer = Timer(const Duration(milliseconds: 1500), () => unawaited(_flushNoteRead()));
      }
    }
    _prefs?.setString('pp_last_note', jsonEncode(note));
    notifyListeners();
    if (auth == AuthStatus.signedIn && asInt(note['id']) > 0) {
      _lastNoteSyncTimer?.cancel();
      _lastNoteSyncTimer = Timer(const Duration(seconds: 2), () {
        final slim = {
          'id': asInt(note['id']),
          'page': asInt(note['page'], 1),
          'pages': asInt(note['pages']),
          'title': asStr(note['title']),
          'code': asStr(note['code']),
          'subject': asStr(note['subject']),
        };
        unawaited(api.patch('/api/auth/profile', {'ui_prefs': {'last_note': slim}}).catchError((_) => null));
      });
    }
  }

  void dismissMaintenance() {
    if (!maintenanceDismissed) {
      maintenanceDismissed = true;
      notifyListeners();
    }
  }

  void _cacheUser(User? u) {
    if (u == null) {
      _prefs?.remove(_kCachedUser);
      _forgetPhoto();
    } else {
      _prefs?.setString(_kCachedUser, jsonEncode(u.toJson()));
    }
  }

  // ---------- Auth ----------
  Future<void> refreshMe() async {
    final reqEpoch = api.sessionEpoch;
    try {
      final d = asMap(await api.get('/api/auth/me'));
      if (reqEpoch != api.sessionEpoch) return;
      if (asBool(d['authenticated']) && d['user'] != null) {
        final nextUser = User.fromJson(d['user']);
        final p = _prefs ??= await SharedPreferences.getInstance();
        // If a different user somehow replaced the cookie, isolate immediately.
        if ((user != null && user!.id != 0 && user!.id != nextUser.id) ||
            await _isDifferentOwner(p, nextUser.id)) {
          await _wipeLocalUserData(p);
        }
        await p.setInt(_kLastUserId, nextUser.id);
        user = nextUser;
        store.setUserScope(nextUser.id);
        NotificationService.instance.setUserScope(nextUser.id);
        _cacheUser(nextUser);
        _applyUiPrefsFromUser(nextUser);
        auth = AuthStatus.signedIn;
        _localAvatar = null;
        if (sync == SyncState.offline) sync = SyncState.synced;
        unawaited(refreshLocalPdfs());
        unawaited(drainOutbox());
        unawaited(FcmService.instance.registerWithServer(api));
        if (packItems.isEmpty) unawaited(_pullServerPackDraft());
      } else {
        OfflineVaultSync.instance.cancel();
        ZkVaultSession.instance.lock();
        auth = AuthStatus.signedOut;
        user = null;
        _localAvatar = null;
        store.sessionEnded();
        unawaited(NotificationService.instance.cancelAll());
        NotificationService.instance.setUserScope(null);
        packItems.clear();
        _clearNoteState();
        localPdfs = const [];
        outboxCount = 0;
        deadLetterCount = 0;
        unawaited(api.clearSession()); // the server no longer knows it
        _cacheUser(null);
        FcmService.instance.clearRegistrationCache();
      }
    } on ApiException catch (e) {
      // Only sign out on genuine 401 unauthorized; keep signed-in cached state on offline or transient 5xx/429 server hiccups!
      if (e.status == 401) {
        OfflineVaultSync.instance.cancel();
        ZkVaultSession.instance.lock();
        auth = AuthStatus.signedOut;
        user = null;
        _localAvatar = null;
        store.sessionEnded();
        unawaited(NotificationService.instance.cancelAll());
        NotificationService.instance.setUserScope(null);
        packItems.clear();
        _clearNoteState();
        localPdfs = const [];
        outboxCount = 0;
        deadLetterCount = 0;
        unawaited(api.clearSession()); // the server no longer knows it
        unawaited(NotificationService.instance.cancelAll());
      } else {
        auth = user == null ? AuthStatus.signedOut : AuthStatus.signedIn;
        if (e.offline || e.status >= 500 || e.status == 429) sync = SyncState.offline;
      }
    }
    notifyListeners();
  }

  Future<void> signIn(String mode, Map<String, dynamic> body) async {
    // 'reset': a new password with the code from the mail, which also signs in
    final path = switch (mode) { 'register' => '/api/auth/register', 'reset' => '/api/auth/email/reset', _ => '/api/auth/login' };
    dynamic r;
    try {
      r = await api.post(path, body);
    } on ApiException catch (e) {
      if (e.status == 404) {
        final host = Uri.tryParse(api.baseUrl)?.host ?? api.baseUrl;
        throw ApiException(
          404,
          'Couldn\'t find Studylantern\'s sign-in at $host (404). Update the app to the newest version, or tell your teacher this message.',
        );
      }
      rethrow;
    }
    final d = asMap(r);
    final nextUser = d['user'] != null ? User.fromJson(d['user']) : null;
    if (nextUser == null) {
      await refreshMe();
      return;
    }
    // Cross-user privacy guard: if a different account signs in (e.g. after a 401 session expiry),
    // cancel any in-flight sync, lock ZK vault, and wipe the previous user's local downloads & prefs.
    final p = _prefs ??= await SharedPreferences.getInstance();
    if (await _isDifferentOwner(p, nextUser.id)) {
      await _wipeLocalUserData(p);
    } else {
      // Always lock any prior RAM VMK before unlocking under the signing-in user
      ZkVaultSession.instance.lock();
    }
    await p.setInt(_kLastUserId, nextUser.id);
    api.sessionStarted();
    user = nextUser;
    store.setUserScope(user!.id);
    NotificationService.instance.setUserScope(user!.id);
    _cacheUser(user);
    _applyUiPrefsFromUser(user);
    auth = AuthStatus.signedIn;
    _localAvatar = null;
    sync = SyncState.synced;
    maintenance = '';
    unawaited(refreshLocalPdfs());
    unawaited(_refreshOutboxCount());
    unawaited(drainOutbox());
    unawaited(OfflineVaultSync.instance.refreshStats());
    unawaited(NotificationService.instance.checkCloudCoachNudges(api));
    unawaited(FcmService.instance.registerWithServer(api));
    final pw = '${body['password'] ?? ''}';
    if (pw.isNotEmpty) {
      unawaited(
        ZkVaultSession.instance
            .unlockWithPassword(api: api, username: user!.username, password: pw)
            .catchError((_) => false),
      );
    }
    if (packItems.isEmpty) unawaited(_pullServerPackDraft());
    notifyListeners();
  }

  ClassInfo classInfo = const ClassInfo();

  Future<void> loadClassInfo() async {
    final id = user?.id;
    try {
      final info = await ClassInfo.load(api);
      if (user?.id == id) setClassInfo(info);
    } catch (_) {} // what was known stays
  }

  void setClassInfo(ClassInfo info) {
    classInfo = info;
    notifyListeners();
  }

  /// Before a sign-out: send what is still waiting on this phone, for a few seconds at most. Returns how many changes
  /// are left; signing out deletes those.
  Future<int> sendBeforeSignOut({Duration limit = const Duration(seconds: 8)}) async {
    final scope = store.userScope;
    // the page being read goes into the outbox first, so it is counted if it cannot be sent in time
    _noteReadTimer?.cancel();
    final r = _noteReadSend;
    _noteReadSend = null;
    if (r != null) await _queueNoteRead(r.nid, r.page, r.uid);
    // a reading position the server refuses (the note was removed) is nothing to warn about
    Future<int> refused() async =>
        (await store.readDeadLetters()).where((e) => !e.dedupeKey.startsWith('note_read:')).length;
    final before = await refused();
    final id = user?.id ?? 0;
    try {
      await Future.wait([drainOutbox(force: true), HomeworkDrafts.send(api, id)]).timeout(limit);
    } catch (_) {}
    final homework = await HomeworkDrafts.count(id);
    // an ended session (401) leaves this student's folder: count there, not in the signed-out one
    return homework +
        (await store.readOutbox(scope: scope)).length +
        (store.userScope == scope ? await refused() : before);
  }

  /// Strict cross-user privacy wipe on logout (matching PaperPilot web).
  Future<void> signOut() async {
    final leavingUid = user?.id;
    final scopeToPurge = leavingUid != null ? 'u_$leavingUid' : store.userScope;
    OfflineVaultSync.instance.cancel();
    try {
      await FcmService.instance.unregisterFromServer(api).timeout(const Duration(seconds: 4));
    } catch (_) {}
    try {
      await api.post('/api/auth/logout').timeout(const Duration(seconds: 4));
    } catch (_) {}
    ZkVaultSession.instance.lock();
    await api.clearSession();
    _forgetPhoto();
    if (leavingUid != null) await HomeworkDrafts.forget(leavingUid);
    classInfo = const ClassInfo();
    await store.purgeAllUserData(scope: scopeToPurge);
    await NotificationService.instance.cancelAll();
    NotificationService.instance.setUserScope(null);
    unawaited(OfflineVaultSync.instance.refreshStats());

    final p = _prefs ?? await SharedPreferences.getInstance();
    await p.remove(_kCachedUser);
    await p.remove(_kLastUserId);
    await p.remove('pp_pack_items');
    await p.remove('pp_pack_saved_ids');
    _savedPackIds = '';
    await p.remove('pp_last_note');
    await p.remove('pp_dismissed_ann');
    if (leavingUid != null) {
      final langPrefix = 'pp_lang_${leavingUid}_';
      for (final k in p.getKeys().where((k) => k.startsWith(langPrefix)).toList()) {
        await p.remove(k);
      }
    }
    await BankFilters.clearAllFromPrefs(p);

    packItems.clear();
    _clearNoteState();
    localPdfs = const [];
    outboxCount = 0;
    deadLetterCount = 0;
    pdfBuilding = false;
    _localAvatar = null;
    maintenance = '';
    sync = SyncState.synced;
    user = null;
    auth = AuthStatus.signedOut;
    notifyListeners();
  }

  int subjectsVersion = 0;

  void setUser(User u) {
    final prevSig = (user?.subjects ?? const <SubjectPref>[])
        .map((e) => '${e.subject}|${e.level}')
        .join(',');
    final nextSig = u.subjects.map((e) => '${e.subject}|${e.level}').join(',');
    if (user != null && prevSig != nextSig) {
      subjectsVersion++;
    }
    user = u;
    store.setUserScope(u.id);
    _cacheUser(u);
    notifyListeners();
  }

  // ---------- Writes with sync signal + offline outbox ----------
  Future<T> write<T>(Future<T> Function() fn) async {
    _inFlight++;
    if (sync != SyncState.syncing) {
      sync = SyncState.syncing;
      notifyListeners();
    }
    try {
      final r = await fn();
      _inFlight = (_inFlight - 1).clamp(0, 999);
      final next = _inFlight > 0 ? SyncState.syncing : SyncState.synced;
      if (sync != next) {
        sync = next;
        notifyListeners();
      }
      return r;
    } on ApiException catch (e) {
      _inFlight = (_inFlight - 1).clamp(0, 999);
      sync = e.offline ? SyncState.offline : SyncState.retry;
      notifyListeners();
      rethrow;
    }
  }

  bool tourSandboxActive = false;

  void setTourSandbox(bool on) {
    if (tourSandboxActive == on) return;
    tourSandboxActive = on;
    Api.tourSandboxActive = on;
    notifyListeners();
  }

  /// Enqueues an offline mutation so marks/notes/reviews survive Airplane mode.
  Future<void> queueOfflineWrite({
    required String method,
    required String path,
    Map<String, dynamic>? body,
    String? dedupeKey,
    String? idempotencyKey,
  }) async {
    if (tourSandboxActive || Api.tourSandboxActive) return;
    outboxCount = await store.enqueueWrite(
      method: method,
      path: path,
      body: body,
      dedupeKey: dedupeKey,
      idempotencyKey: idempotencyKey,
    );
    sync = SyncState.offline;
    notifyListeners();
  }

  /// The body of a change that is still waiting on this device, so a screen can show it instead of an older copy.
  Future<Map<String, dynamic>?> queuedBody(String dedupeKey) async {
    for (final e in (await store.readOutbox()).reversed) {
      if (e.dedupeKey == dedupeKey) return e.body;
    }
    return null;
  }

  Future<void> _refreshOutboxCount() async {
    final entries = await store.readOutbox();
    if (outboxCount != entries.length) {
      outboxCount = entries.length;
      notifyListeners();
    }
  }

  /// The phone's part of "Reset study stats".
  Future<void> forgetProgress() async {
    outboxCount = await store.forgetProgress();
    await refreshDeadLetters();
    await NotificationService.instance.forgetStreakDay();
    notifyListeners();
  }

  Future<void> removeOutboxKey(String dedupeKey) async {
    final next = await store.removeOutboxByKey(dedupeKey);
    if (outboxCount != next) {
      outboxCount = next;
      notifyListeners();
    }
    if (deadLetterCount > 0) await refreshDeadLetters();
  }

  /// Changes the server refused for good (kept on the phone until the user retries them).
  int deadLetterCount = 0;

  /// Test hook: clock used for back-off and the 24 h dead-letter rule.
  DateTime Function() clock = DateTime.now;

  Future<void> refreshDeadLetters() async {
    final n = (await store.readDeadLetters()).length;
    if (n != deadLetterCount) {
      deadLetterCount = n;
      notifyListeners();
    }
  }

  /// Requeues every dead-lettered change with fresh counters and tries to send them now.
  Future<int> retryDeadLetters() async {
    outboxCount = await store.retryDeadLetters();
    deadLetterCount = 0;
    notifyListeners();
    return drainOutbox(force: true);
  }

  /// Drains queued offline mutations in FIFO order when connectivity is back.
  ///
  /// Policy: offline errors (or two time-outs in a row) and 401 stop the drain without counting; 404/410 on a DELETE count as done;
  /// 5xx/408/429 back off that entry (and later entries for the same target) and the drain continues;
  /// other 4xx dead-letter at once. Each success is removed immediately. [force] ignores back-off waits.
  Future<int> drainOutbox({bool force = false}) {
    // Single-flight: the in-flight guard used to be set only after an await, so two callers both sent every entry.
    // A call that arrives mid-drain (e.g. a fresh answer was queued) triggers one follow-up pass afterwards.
    final running = _drainFlight;
    if (running != null) {
      _drainAgain = true;
      _drainAgainForce = _drainAgainForce || force;
      return running;
    }
    return _drainFlight = _drainLoop(force);
  }

  Future<int>? _drainFlight;
  bool _drainAgain = false;
  bool _drainAgainForce = false;

  Future<int> _drainLoop(bool force) async {
    try {
      var total = await _drainOutbox(force: force);
      while (_drainAgain) {
        final f = _drainAgainForce;
        _drainAgain = false;
        _drainAgainForce = false;
        total += await _drainOutbox(force: f);
      }
      return total;
    } finally {
      _drainAgain = false;
      _drainAgainForce = false;
      _drainFlight = null;
    }
  }

  Future<int> _drainOutbox({bool force = false}) async {
    final startUid = user?.id;
    if (_drainingOutbox || auth != AuthStatus.signedIn || startUid == null || startUid <= 0) return 0;
    final startScope = store.userScope;
    final entries = await store.readOutbox();
    if (entries.isEmpty) {
      if (outboxCount != 0) {
        outboxCount = 0;
        notifyListeners();
      }
      await refreshDeadLetters();
      return 0;
    }
    _drainingOutbox = true;
    var synced = 0;
    var hitOffline = false;
    var authAborted = false;
    var timeouts = 0;
    final blocked = <String>{};
    bool stale() => auth != AuthStatus.signedIn || user?.id != startUid;
    try {
      for (final e in entries) {
        if (hitOffline || authAborted) break;
        // A newer save may have removed this entry since the list was read: sending it would bring the old version back.
        if (!(await store.readOutbox(scope: startScope)).any((x) => x.id == e.id)) continue;
        if (stale()) {
          authAborted = true;
          break;
        }
        if (blocked.contains(e.target) || blocked.contains('key:${e.dedupeKey}')) continue;
        // A margin note that has not arrived yet cannot be deleted yet
        if (e.dedupeKey.startsWith('note_ann_del:') && blocked.contains(e.dedupeKey.replaceFirst('note_ann_del:', 'key:note_ann:'))) continue;
        if (!force && !e.isDue(clock())) {
          blocked..add(e.target)..add('key:${e.dedupeKey}');
          continue;
        }
        try {
          try {
            await api.request(e.method, e.path,
                body: e.body, idempotencyKey: e.idempotencyKey, actionAge: DateTime.now().difference(e.createdAt));
          } on ApiException catch (err) {
            if (err.status == 409 && !err.isRetryLater && !err.isSuperseded && e.method.toUpperCase() == 'PUT' && e.body is Map) {
              // Non-destructive auto-merge for concurrent offline canvas/scratchpad edits.
              if (stale()) {
                authAborted = true;
                break;
              }
              final mergedBody = Map<String, dynamic>.from(e.body as Map)
                ..['force_resolution'] = 'merge'
                ..['client_id'] = InkDoc.clientId;
              await api.request(e.method, e.path, body: mergedBody);
            } else {
              rethrow;
            }
          }
          // Remove right away (from the scope the drain started in, even if the account changed meanwhile) so an
          // abort or a kill never replays an entry the server already accepted.
          final left = await store.completeOutboxEntry(e.id, e.rev, scope: startScope);
          synced++;
          timeouts = 0;
          if (stale()) {
            authAborted = true;
            break;
          }
          outboxCount = left;
        } on ApiException catch (err) {
          if (err.timedOut && ++timeouts < 2 && !stale()) {
            // One slow upload does not hold the others: it waits its turn again, and they go on. Two in a row are the connection.
            await store.recordOutboxFailure(e.id, now: clock());
            blocked..add(e.target)..add('key:${e.dedupeKey}');
            continue;
          }
          if (err.offline || err.status == 401) {
            if (err.status == 401) authAborted = true;
            hitOffline = err.offline;
            continue;
          }
          if (stale()) {
            authAborted = true;
            break;
          }
          if (err.isSuperseded) {
            // A newer version is already saved: kept aside (not retried, not shown as "Couldn't sync").
            outboxCount = await store.setAsideSuperseded(e.id);
            continue;
          }
          if ((err.status == 404 || err.status == 410) && e.method.toUpperCase() == 'DELETE') {
            // Deleting something that is already gone: done.
            outboxCount = await store.removeOutboxById(e.id);
            continue;
          }
          // Any other refusal (a 404 too: it may be a server bug) goes to "Couldn't sync", kept until retried.
          final transient = err.isRetryLater || err.status >= 500 || err.status == 408 || err.status == 429;
          await store.recordOutboxFailure(e.id, permanent: !transient, now: clock());
          blocked..add(e.target)..add('key:${e.dedupeKey}');
        } catch (_) {
          // Not an HTTP answer (unexpected client error): treat like losing the connection, count nothing.
          hitOffline = true;
        }
      }
      if (!authAborted && !stale()) {
        final remaining = await store.readOutbox();
        outboxCount = remaining.length;
        deadLetterCount = (await store.readDeadLetters()).length;
        if (remaining.isEmpty && sync != SyncState.synced) {
          sync = SyncState.synced;
        } else if (hitOffline) {
          sync = SyncState.offline;
        }
        notifyListeners();
      }
    } finally {
      _drainingOutbox = false;
    }
    return synced;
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

  /// The questions of the pack as it was last saved or opened, to know whether opening another one would lose work.
  String get savedPackIds => _savedPackIds;
  set savedPackIds(String v) {
    _savedPackIds = v;
    _prefs?.setString('pp_pack_saved_ids', v);
  }

  String _savedPackIds = '';
  String get packIds => packItems.map((q) => q.id).join(',');
  bool get packUnsaved => packItems.isNotEmpty && packIds != savedPackIds;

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
    if (auth == AuthStatus.signedIn) {
      _packDraftSyncTimer?.cancel();
      final ids = packItems.map((q) => q.id).where((id) => id > 0).toList();
      final uid = user?.id;
      _packDraftSyncTimer = Timer(const Duration(milliseconds: 900), () {
        if (uid != user?.id) return; // somebody else signed in meanwhile
        unawaited(_syncPackDraft(ids, uid));
      });
    }
  }

  Future<void> _syncPackDraft(List<int> ids, int? uid) async {
    if (uid != user?.id) return;
    final body = {'question_ids': ids};
    try {
      await api.put('/api/packs/draft', body);
    } on ApiException catch (e) {
      if (uid != user?.id) return;
      if (e.shouldQueue) {
        await queueOfflineWrite(
          method: 'PUT',
          path: '/api/packs/draft',
          body: body,
          dedupeKey: 'pack_draft',
        );
      }
    } catch (_) {}
  }

  Future<void> _pullServerPackDraft() async {
    final epoch = api.sessionEpoch;
    final uid = user?.id;
    try {
      final r = asMap(await api.get('/api/packs/draft'));
      if (epoch != api.sessionEpoch || uid != user?.id) return; // somebody else signed in meanwhile
      final qs = asList(r['questions']).map((e) => Question(asMap(e))).toList();
      if (qs.isNotEmpty && packItems.isEmpty) {
        packItems.addAll(qs);
        _prefs?.setString('pp_pack_items', jsonEncode(packItems.map((q) => q.raw).toList()));
        notifyListeners();
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    _noteReadTimer?.cancel();
    _lastNoteSyncTimer?.cancel();
    _packDraftSyncTimer?.cancel();
    if (identical(api.onSlow, _onSlowCb)) api.onSlow = null;
    if (identical(api.onUnauthorized, _onUnauthorizedCb)) api.onUnauthorized = null;
    if (identical(api.onMaintenance, _onMaintenanceCb)) api.onMaintenance = null;
    super.dispose();
  }

  // ---------- Local On-Device Pack PDFs ----------
  Future<void> refreshLocalPdfs() async {
    final list = await store.listLocalPdfs();
    if (list.length != localPdfs.length ||
        (list.isNotEmpty && localPdfs.isNotEmpty && list.first.id != localPdfs.first.id)) {
      localPdfs = list;
      notifyListeners();
    }
  }

  void setPdfBuilding(bool v) {
    if (pdfBuilding == v) return;
    pdfBuilding = v;
    notifyListeners();
  }
}
