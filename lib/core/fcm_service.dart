import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'api.dart';
import 'notification_service.dart';

/// Top-level background isolate entrypoint for silent/data FCM messages on Android.
@pragma('vm:entry-point')
Future<void> paperPilotFcmBackgroundHandler(RemoteMessage message) async {
  if (kIsWeb || !Platform.isAndroid) return;
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp();
    }
  } catch (_) {}
  try {
    await NotificationService.instance.handleRemotePushData(message.data, background: true);
  } catch (_) {}
}

/// Thin, optional Android FCM push transport for instant cross-device streak-lock sync.
///
/// Safe when `google-services.json` is absent (local dev / fork PRs) and in headless Linux tests:
/// every Firebase call is guarded by `!kIsWeb && Platform.isAndroid && _ready && Firebase.apps.isNotEmpty`.
class FcmService {
  FcmService._();
  static final FcmService instance = FcmService._();

  bool _ready = false;
  bool _initAttempted = false;
  String? _currentToken;
  String? _lastRegisteredKey;
  StreamSubscription<String>? _tokenSub;
  StreamSubscription<RemoteMessage>? _msgSub;

  String? get currentToken => _currentToken;
  bool get isReady => _ready;

  Future<void> init() async {
    if (_initAttempted) return;
    _initAttempted = true;
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      if (Firebase.apps.isEmpty) return;
      _ready = true;
      FirebaseMessaging.onBackgroundMessage(paperPilotFcmBackgroundHandler);
      _msgSub ??= FirebaseMessaging.onMessage.listen((msg) {
        unawaited(NotificationService.instance.handleRemotePushData(msg.data, background: false));
      });
      _tokenSub ??= FirebaseMessaging.instance.onTokenRefresh.listen((tok) {
        final clean = tok.trim();
        if (clean.isEmpty) return;
        _currentToken = clean;
        _lastRegisteredKey = null;
        if (Api.instance.hasSession) {
          unawaited(registerWithServer(Api.instance));
        }
      });
      final tok = await FirebaseMessaging.instance.getToken();
      if (tok != null && tok.trim().isNotEmpty) {
        _currentToken = tok.trim();
        if (Api.instance.hasSession) {
          unawaited(registerWithServer(Api.instance));
        }
      }
    } catch (_) {
      // Missing google-services.json or unavailable Play Services: degrade silently to local reminders.
      _ready = false;
    }
  }

  /// Registers the current device token with the PaperPilot backend (idempotent & deduped).
  Future<void> registerWithServer(Api api) async {
    if (kIsWeb || !Platform.isAndroid || !_ready || Firebase.apps.isEmpty || !api.hasSession) return;
    try {
      var tok = _currentToken;
      if (tok == null || tok.isEmpty) {
        tok = (await FirebaseMessaging.instance.getToken())?.trim();
        if (tok != null && tok.isNotEmpty) _currentToken = tok;
      }
      if (tok == null || tok.length < 20) return;
      final tzOffset = DateTime.now().timeZoneOffset.inMinutes.clamp(-720, 840);
      final key = '$tok|$tzOffset';
      if (_lastRegisteredKey == key) return;
      await api.post('/api/notifications/push-token', {
        'token': tok,
        'platform': 'android',
        'tz_offset': tzOffset,
      });
      _lastRegisteredKey = key;
    } catch (_) {}
  }

  /// Unregisters the device token BEFORE `/api/auth/logout` clears the session cookie.
  /// Emits zero network calls if no token was ever registered (e.g. headless tests or non-FCM builds).
  Future<void> unregisterFromServer(Api api) async {
    final tok = _currentToken;
    _lastRegisteredKey = null;
    if (tok == null || tok.isEmpty || !api.hasSession) return;
    try {
      await api.post('/api/notifications/push-token/unregister', {'token': tok});
    } catch (_) {}
  }

  /// Clears only the in-memory registration cache (used on 401 session expiry where HTTP calls would fail).
  void clearRegistrationCache() {
    _lastRegisteredKey = null;
  }
}
