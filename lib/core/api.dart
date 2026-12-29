import 'dart:async';
import 'dart:convert';
import 'dart:io' show HandshakeException, SocketException, TlsException;
import 'dart:math' show Random;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute, visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';

const int _kLargeJsonBytes = 32768;
dynamic _decodeUtf8Json(Uint8List bytes) => jsonDecode(utf8.decode(bytes));

/// Error from the server, with the `detail` message the site shows and any JSON body.
class ApiException implements Exception {
  final int status;
  final String message;
  final bool offline;

  /// No answer in time. The connection may be fine and only this request slow.
  final bool timedOut;
  final int retryAfter;
  final Map<String, dynamic>? body;

  /// 409 `{"retry": true}`: the same Idempotency-Key is still being processed. Not a success and not a
  /// failure: keep the action queued and send it again later.
  /// 409 `{"superseded": true}`: a newer version of this change is already saved (from another device). Retrying
  /// cannot change that; the change is set aside, not deleted.
  bool get isSuperseded => status == 409 && body?['superseded'] == true;

  bool get isRetryLater {
    if (status != 409) return false;
    final b = body;
    if (b == null) return false;
    final d = b['detail'];
    return b['retry'] == true || (d is Map && d['retry'] == true);
  }

  /// True when the server definitively refused the request (4xx other than timeout/rate-limit/expired
  /// session), so optimistic local state for it must be rolled back. Offline, 401, 408, 429 and 5xx are
  /// transient or ambiguous: a 401 means the session ran out, not that the data was wrong.
  /// A write that failed like this may still succeed later: queue it instead of dropping it (no connection, the
  /// server busy or broken for a moment, the same request still running, or the sign-in ended).
  bool get shouldQueue => offline || status == 401 || isRetryLater || status >= 500 || status == 408 || status == 429;

  bool get isDefinitiveRejection =>
      !offline &&
      !isRetryLater && status >= 400 && status < 500 && status != 401 && status != 408 && status != 429;

  ApiException(
    this.status,
    this.message, {
    this.offline = false,
    this.timedOut = false,
    this.retryAfter = 0,
    this.body,
  });

  /// The server refuses an ink/scratchpad save over its stroke cap with 413 ("page is full").
  bool get isPageFull => !offline && status == 413;

  @override
  String toString() => message;
}

/// Shown when a stroke/ink save is refused for size. Local strokes are kept; erasing some lets the save go through.
const String kPageFullMessage = 'This page is full. Erase some strokes, then try again.';

/// Talks to the PaperPilot server the same way the website does:
/// JSON in and out, signed in with the session cookie that login sets.
class Api {
  Api._();
  static final Api instance = Api._();

  /// Creates an isolated [Api] instance (useful for dependency injection and tests).
  factory Api.create({http.Client? client, String? baseUrl}) {
    final a = Api._();
    if (client != null) a._client = client;
    if (baseUrl != null) a.baseUrl = baseUrl;
    return a;
  }

  static const _kServer = 'pp_server';
  static const _kCookies = 'pp_cookies';

  /// Equivalent Studylantern origins served by the exact same Render backend & session cookie jar.
  static Set<String> get _sameServiceOrigins => {
        _origin(kDefaultServer),
        _origin(kFallbackServer),
        'https://paperpilot.page',
        'https://www.paperpilot.page',
        'https://studylantern.net',
        'https://www.studylantern.net',
      };

  /// True only for failures that happen before any request byte is sent: a TLS handshake/certificate failure or a
  /// DNS host-lookup failure. Offline, refused and reset connections are NOT included (the host may be fine and a
  /// write may already have reached it), so they never switch hosts.
  static bool isDnsOrTlsError(Object error) {
    if (error is HandshakeException || error is TlsException) return true;
    if (error is SocketException) {
      return _isHostLookupMessage('${error.message} ${error.osError?.message ?? ''}'.toLowerCase());
    }
    if (error is http.ClientException) {
      final msg = error.message.toLowerCase();
      return _isHostLookupMessage(msg) ||
          msg.contains('handshakeexception') ||
          msg.contains('handshake error') ||
          msg.contains('certificate') ||
          msg.contains('tlsexception') ||
          msg.contains('ssl');
    }
    return false;
  }

  static bool _isHostLookupMessage(String m) =>
      m.contains('failed host lookup') ||
      m.contains('no address associated') ||
      m.contains('name or service not known') ||
      m.contains('nodename nor servname') ||
      m.contains('temporary failure in name resolution');

  /// The legacy host is only a fallback for the shipped default server. A `--dart-define=PP_SERVER` build or a
  /// user-set custom server must never send cookies or logins to production.
  bool get _canFallbackToLegacy {
    final current = _origin(baseUrl.isEmpty ? kDefaultServer : baseUrl);
    final primary = _origin(kDefaultServer);
    final fallback = _origin(kFallbackServer);
    return primary == _origin(kShippedDefaultServer) &&
        current == primary &&
        fallback.isNotEmpty &&
        fallback != primary;
  }

  bool _activateFallbackIfEligible(Object error) {
    if (!_canFallbackToLegacy || !isDnsOrTlsError(error)) return false;
    baseUrl = kFallbackServer;
    return true;
  }

  Uri _rewriteUriToBase(Uri target) {
    final origin = Uri.parse(_origin(baseUrl.isEmpty ? kDefaultServer : baseUrl));
    return target.replace(
      scheme: origin.scheme,
      host: origin.host,
      port: origin.hasPort ? origin.port : null,
    );
  }

  http.Client _client = http.Client();

  /// Swaps the HTTP client (tests render screens against canned responses).
  @visibleForTesting
  set testClient(http.Client c) => _client = c;
  String baseUrl = '';
  final Map<String, String> _cookies = {};
  Future<void> _cookieSaveChain = Future.value();

  /// Called when the server says the session is gone (401).
  void Function()? onUnauthorized;

  /// Called on 503 maintenance responses.
  void Function(String reason)? onMaintenance;

  /// Called with true while a request is slow (the free Render server can take
  /// up to a minute to wake up), and with false when it finishes.
  void Function(bool slow)? onSlow;
  int _slowCount = 0;

  /// Wakes the server early so the first real request is fast.
  Future<void> warmUp() async {
    if (baseUrl.isEmpty) baseUrl = kDefaultServer;
    try {
      await _client.get(uri('/api/auth/me'), headers: authHeaders).timeout(const Duration(seconds: 70));
    } catch (e) {
      if (_activateFallbackIfEligible(e)) {
        try {
          await _client.get(uri('/api/auth/me'), headers: authHeaders).timeout(const Duration(seconds: 70));
        } catch (_) {}
      }
    }
  }

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    final saved = p.getString(_kServer) ?? '';
    baseUrl = kDefaultServer;
    final defaultOrigin = _origin(kDefaultServer);
    if (saved.isNotEmpty) {
      final savedOrigin = _origin(saved);
      if (savedOrigin == defaultOrigin) {
        // Already on primary host.
      } else if (_sameServiceOrigins.contains(savedOrigin)) {
        // Seamless migration from legacy Render host (ibpaperpilot.onrender.com) -> www.paperpilot.page:
        // preserve session cookies so no student is signed out.
        await p.setString(_kServer, kDefaultServer);
      } else {
        await p.remove(_kServer);
        await p.remove(_kCookies);
      }
    }
    final raw = p.getString(_kCookies);
    if (raw != null && raw.isNotEmpty) {
      try {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        _cookies.clear();
        m.forEach((k, v) => _cookies[k] = '$v');
      } catch (_) {}
    }
  }

  Future<void> setServer(String url) async {
    final u = url.trim().isEmpty ? kDefaultServer : _origin(url);
    baseUrl = u;
    final p = await SharedPreferences.getInstance();
    await p.setString(_kServer, u);
  }

  int _sessionEpoch = 0;
  int get sessionEpoch => _sessionEpoch;

  Future<void> clearSession() async {
    _sessionEpoch++;
    _cookies.clear();
    await _cookieSaveChain;
    final p = await SharedPreferences.getInstance();
    await p.remove(_kCookies);
  }

  /// A sign-in starts a new session: answers to requests of the one before no longer concern it.
  void sessionStarted() => _sessionEpoch++;

  /// A 401 ends the session it belongs to. One that arrives after that session was left (sign-out, another
  /// sign-in) says nothing about the current one.
  void _sessionEnded(int reqEpoch) {
    if (reqEpoch == _sessionEpoch) onUnauthorized?.call();
  }

  bool get hasSession => _cookies.isNotEmpty;

  /// scheme://host[:port] only — any path, query or #fragment is ignored.
  static String _origin(String url) {
    var u = url.trim();
    if (!u.startsWith('http://') && !u.startsWith('https://')) u = 'https://$u';
    final p = Uri.tryParse(u);
    if (p == null || p.host.isEmpty) return u;
    return p.hasPort && p.port != 443 && p.port != 80
        ? '${p.scheme}://${p.host.toLowerCase()}:${p.port}'
        : '${p.scheme}://${p.host.toLowerCase()}';
  }

  Uri uri(String path, [Map<String, String>? query]) {
    final u = Uri.parse('${_origin(baseUrl.isEmpty ? kDefaultServer : baseUrl)}$path');
    if (query == null || query.isEmpty) return u;
    final q = Map<String, String>.from(u.queryParameters)..addAll(query);
    return u.replace(queryParameters: q);
  }

  /// Absolute URL for an image or file path the server returns.
  String absolute(String url) {
    if (url.startsWith('http://') || url.startsWith('https://') || url.startsWith('data:')) return url;
    final origin = _origin(baseUrl.isEmpty ? kDefaultServer : baseUrl);
    if (url.startsWith('/')) return '$origin$url';
    return '$origin/$url';
  }

  Map<String, String> get authHeaders {
    final h = <String, String>{'Accept': 'application/json', 'X-Requested-With': 'PaperPilotApp'};
    if (_cookies.isNotEmpty) {
      h['Cookie'] = _cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');
    }
    return h;
  }

  void _storeCookies(http.BaseResponse resp, {int? epoch}) {
    if (epoch != null && epoch != _sessionEpoch) return;
    final raw = resp.headers['set-cookie'];
    if (raw == null || raw.isEmpty) return;
    final parts = raw.split(RegExp(r',(?=\s*[^;,=\s]+=[^;,]*)'));
    var changed = false;
    for (final part in parts) {
      final first = part.split(';').first.trim();
      final eq = first.indexOf('=');
      if (eq <= 0) continue;
      final name = first.substring(0, eq).trim();
      final value = first.substring(eq + 1).trim();
      final lower = part.toLowerCase();
      final expired = lower.contains('max-age=0') || lower.contains('expires=thu, 01 jan 1970');
      if (value.isEmpty || expired) {
        if (_cookies.remove(name) != null) changed = true;
      } else if (_cookies[name] != value) {
        _cookies[name] = value;
        changed = true;
      }
    }
    if (changed) {
      final snapshot = jsonEncode(_cookies);
      _cookieSaveChain = _cookieSaveChain.then((_) async {
        try {
          final p = await SharedPreferences.getInstance();
          await p.setString(_kCookies, snapshot);
        } catch (_) {}
      });
    }
  }

  Future<dynamic> get(String path, {Map<String, String>? query, Duration timeout = const Duration(seconds: 65)}) =>
      _send('GET', path, query: query, timeout: timeout);

  Future<dynamic> post(String path, [Object? body, Duration timeout = const Duration(seconds: 75), String? idempotencyKey]) =>
      _send('POST', path, body: body, timeout: timeout, idempotencyKey: idempotencyKey);

  static final Random _idemRng = Random.secure();

  /// One per user action (answer, logged session, card review): 32 hex chars, well under the server's 128 limit.
  /// Send it as `Idempotency-Key` and keep it in the outbox entry so a replay reuses it.
  static String newIdempotencyKey() => List.generate(16, (_) => _idemRng.nextInt(256).toRadixString(16).padLeft(2, '0')).join();

  /// Secret API paths whose responses must never be logged or persisted in plain form on disk
  /// (mirrors iOS `API.swift:269`).
  static bool isSecretPath(String path) =>
      path.startsWith('/api/auth/zk') ||
      path.startsWith('/api/auth/recovery') ||
      path.startsWith('/api/coursework');

  Future<dynamic> put(String path, [Object? body, Duration timeout = const Duration(seconds: 75)]) =>
      _send('PUT', path, body: body, timeout: timeout);

  Future<dynamic> patch(String path, [Object? body, Duration timeout = const Duration(seconds: 75)]) =>
      _send('PATCH', path, body: body, timeout: timeout);

  Future<dynamic> delete(String path, [Object? body, Duration timeout = const Duration(seconds: 75)]) =>
      _send('DELETE', path, body: body, timeout: timeout);

  /// [actionAge]: for a replayed queued change, how long ago the student made it. Sent as X-PP-Action-Age so the
  /// server never lets a late change overwrite newer work (relative, so a wrong device clock cannot mislead).
  Future<dynamic> request(String method, String path,
          {Map<String, String>? query, Object? body, String? idempotencyKey, Duration? actionAge}) =>
      _send(method, path, query: query, body: body, idempotencyKey: idempotencyKey, actionAge: actionAge);

  /// When true (Interactive App Tour sandbox), all mutating HTTP requests return a synthetic
  /// 200 OK without touching the server or user account.
  static bool tourSandboxActive = false;

  Future<dynamic> _send(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    Duration timeout = const Duration(seconds: 75),
    String? idempotencyKey,
    Duration? actionAge,
  }) async {
    if (tourSandboxActive && method.toUpperCase() != 'GET') {
      return <String, dynamic>{
        'ok': true,
        'sandbox': true,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
        'objects': const <dynamic>[],
        'annotations': const <dynamic>[],
      };
    }
    if (baseUrl.isEmpty) baseUrl = kDefaultServer;
    final reqEpoch = _sessionEpoch;
    http.Request buildReq() {
      final r = http.Request(method, uri(path, query));
      r.headers.addAll(authHeaders);
      if (idempotencyKey != null && idempotencyKey.isNotEmpty) r.headers['Idempotency-Key'] = idempotencyKey;
      if (actionAge != null && !actionAge.isNegative) r.headers['X-PP-Action-Age'] = '${actionAge.inMilliseconds}';
      if (body != null) {
        r.headers['Content-Type'] = 'application/json';
        r.body = jsonEncode(body);
      }
      return r;
    }

    var req = buildReq();
    late http.Response resp;
    final attempts = method == 'GET' ? 3 : 1;
    var usedFallback = false;
    var slowShown = false;
    final slowTimer = Timer(const Duration(seconds: 4), () {
      slowShown = true;
      _slowCount++;
      if (_slowCount == 1) onSlow?.call(true);
    });
    try {
      for (var i = 1;; i++) {
        try {
          final streamed = await _client.send(_clone(req)).timeout(timeout);
          resp = await http.Response.fromStream(streamed).timeout(timeout);
          // Respect transient 429/502/503/504 Retry-After on idempotent GETs (capped at 8s).
          if (method == 'GET' &&
              (resp.statusCode == 429 || resp.statusCode == 502 || resp.statusCode == 503 || resp.statusCode == 504) &&
              i < attempts) {
            final retrySec = int.tryParse(resp.headers['retry-after'] ?? '') ?? (i == 1 ? 1 : 2);
            final waitMs = (retrySec.clamp(1, 8)) * 1000;
            await Future.delayed(Duration(milliseconds: waitMs));
            continue;
          }
          break;
        } catch (e) {
          if (!usedFallback && _activateFallbackIfEligible(e)) {
            usedFallback = true;
            req = buildReq();
            i = 0; // retry against the fallback host; writes too, because only DNS/TLS failures (nothing sent yet) trigger it
            continue;
          }
          if (i >= attempts) {
            throw ApiException(
              0,
              e is TimeoutException ? 'The server took too long. Try again.' : 'No connection. Check your internet.',
              offline: true,
              timedOut: e is TimeoutException,
            );
          }
          await Future.delayed(Duration(milliseconds: i == 1 ? 350 : 900));
        }
      }
    } finally {
      slowTimer.cancel();
      if (slowShown) {
        _slowCount--;
        if (_slowCount == 0) onSlow?.call(false);
      }
    }
    _storeCookies(resp, epoch: reqEpoch);
    dynamic data;
    final ct = resp.headers['content-type'] ?? '';
    if (resp.bodyBytes.isNotEmpty && ct.contains('json')) {
      try {
        data = resp.bodyBytes.length >= _kLargeJsonBytes
            ? await compute(_decodeUtf8Json, resp.bodyBytes)
            : jsonDecode(utf8.decode(resp.bodyBytes));
      } catch (_) {}
    }
    if (resp.statusCode >= 200 && resp.statusCode < 300) {
      // A page from a proxy or a cut-off answer is not a "saved": treated like a server error, so it is tried again.
      if (data == null && resp.bodyBytes.isNotEmpty && utf8.decode(resp.bodyBytes, allowMalformed: true).trim() != 'null') {
        throw ApiException(502, 'The server sent an answer the app could not read. Please try again.');
      }
      return data ?? <String, dynamic>{};
    }
    final bodyMap = data is Map ? Map<String, dynamic>.from(data) : null;
    final detail = (bodyMap != null && bodyMap['detail'] != null) ? '${bodyMap['detail']}' : 'HTTP ${resp.statusCode}';
    if (resp.statusCode == 401) _sessionEnded(reqEpoch);
    if (resp.statusCode == 503 && bodyMap != null && bodyMap['maintenance'] == true) {
      onMaintenance?.call(detail);
    }
    final retry = int.tryParse(resp.headers['retry-after'] ?? '') ?? 0;
    throw ApiException(resp.statusCode, detail, retryAfter: retry, body: bodyMap);
  }

  /// Sends one file as a form, for the few places that take one. Tried once: the person presses again.
  Future<dynamic> upload(String path, {required String filename, required Uint8List bytes, Duration timeout = const Duration(minutes: 3)}) async {
    if (tourSandboxActive) return <String, dynamic>{};
    final epoch = _sessionEpoch;
    final http.Response resp;
    try {
      final r = http.MultipartRequest('POST', uri(path))
        ..headers.addAll(authHeaders)
        ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: filename));
      resp = await http.Response.fromStream(await _client.send(r).timeout(timeout)).timeout(timeout);
    } catch (e) {
      throw ApiException(0, e is TimeoutException ? 'The server took too long. Try again.' : 'No connection. Check your internet.', offline: true, timedOut: e is TimeoutException);
    }
    _storeCookies(resp, epoch: epoch);
    dynamic data;
    try {
      data = jsonDecode(utf8.decode(resp.bodyBytes));
    } catch (_) {}
    if (resp.statusCode >= 200 && resp.statusCode < 300 && data != null) return data;
    if (resp.statusCode == 401) _sessionEnded(epoch);
    throw ApiException(resp.statusCode, data is Map && data['detail'] is String ? data['detail'] as String : 'The file could not be sent. Try again.');
  }

  http.Request _clone(http.Request r) {
    final c = http.Request(r.method, r.url);
    c.headers.addAll(r.headers);
    if (r.bodyBytes.isNotEmpty) c.bodyBytes = r.bodyBytes;
    return c;
  }

  /// True when [url] targets the same scheme+host+port as our PaperPilot server (including
  /// the primary/fallback host pair that fronts the same Render backend).
  /// Never send session cookies or custom CSRF headers to external CDNs (B2/R2/S3).
  bool isSameOrigin(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return false;
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) return true;
    final serverOrigin = _origin(baseUrl.isEmpty ? kDefaultServer : baseUrl);
    final targetOrigin = _origin(trimmed);
    if (targetOrigin == serverOrigin) return true;
    return _sameServiceOrigins.contains(serverOrigin) && _sameServiceOrigins.contains(targetOrigin);
  }

  /// Checks `%PDF-` magic header within the first 1024 bytes so HTML/JSON error pages
  /// are never mistakenly cached or opened as PDF files.
  static bool isValidPdfBytes(Uint8List data) {
    if (data.length < 16) return false;
    final scan = data.length < 1024 ? data.length : 1024;
    for (var i = 0; i <= scan - 5; i++) {
      if (data[i] == 0x25 && // %
          data[i + 1] == 0x50 && // P
          data[i + 2] == 0x44 && // D
          data[i + 3] == 0x46 && // F
          data[i + 4] == 0x2D) { // -
        return true;
      }
    }
    return false;
  }

  /// Binary download headers (no `Accept: application/json`, and Cookie only on same-origin).
  Map<String, String> _binaryHeadersFor(Uri u, bool allowAuth) {
    if (!allowAuth || !isSameOrigin(u.toString())) {
      return const {'Accept': '*/*'};
    }
    final h = <String, String>{'Accept': '*/*', 'X-Requested-With': 'PaperPilotApp'};
    if (_cookies.isNotEmpty) {
      h['Cookie'] = _cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');
    }
    return h;
  }

  /// Downloads raw bytes (PDFs, images) safely across redirects:
  /// - Never leaks cookies or JSON headers to external B2/R2/S3 URLs
  /// - Invokes `onSlow` and `onUnauthorized`
  /// - Retries transient 429/503/network errors and always throws `ApiException`
  /// - Validates `%PDF-` magic bytes when `expectPdf` is true
  static int _imgInFlight = 0;
  static const int _maxImgConcurrent = 4;
  static final List<Completer<void>> _imgWaiters = <Completer<void>>[];

  Future<void> _acquireImgSlot() async {
    if (_imgInFlight < _maxImgConcurrent) {
      _imgInFlight++;
      return;
    }
    final c = Completer<void>();
    _imgWaiters.add(c);
    await c.future;
  }

  void _releaseImgSlot() {
    if (_imgWaiters.isNotEmpty) {
      _imgWaiters.removeAt(0).complete();
    } else if (_imgInFlight > 0) {
      _imgInFlight--;
    }
  }

  Future<Uint8List> bytes(
    String pathOrUrl, {
    bool? withAuth,
    bool expectPdf = false,
    void Function(int chunkBytes, int? contentLength)? onProgress,
  }) async {
    final rawTarget = pathOrUrl.trim();
    if (rawTarget.isEmpty || rawTarget.startsWith('data:')) {
      throw ApiException(400, 'Invalid download URL');
    }
    final initialUri = Uri.parse(absolute(rawTarget));
    final allowAuth = withAuth ?? isSameOrigin(initialUri.toString());

    await _acquireImgSlot();
    var slowShown = false;
    final slowTimer = Timer(const Duration(seconds: 4), () {
      slowShown = true;
      _slowCount++;
      if (_slowCount == 1) onSlow?.call(true);
    });

    final reqEpoch = _sessionEpoch;
    var activeInitialUri = initialUri;
    var usedFallback = false;
    try {
      const maxAttempts = 4;
      for (var attempt = 1;; attempt++) {
        // a retry must not go on with the next session's sign-in
        if (allowAuth && reqEpoch != _sessionEpoch) throw ApiException(401, 'You signed in again. Please try once more.');
        try {
          var currentUri = activeInitialUri;
          http.StreamedResponse? streamed;
          for (var hop = 0; hop < 6; hop++) {
            final req = http.Request('GET', currentUri)
              ..followRedirects = false
              ..headers.addAll(_binaryHeadersFor(currentUri, allowAuth));
            final sResp = await _client.send(req).timeout(const Duration(seconds: 60));
            if (sResp.isRedirect ||
                (sResp.statusCode >= 300 && sResp.statusCode < 400 && sResp.headers['location'] != null)) {
              final loc = sResp.headers['location'] ?? '';
              await sResp.stream.drain<void>();
              if (loc.isEmpty) throw ApiException(sResp.statusCode, 'Broken redirect');
              currentUri = currentUri.resolve(loc);
              continue;
            }
            streamed = sResp;
            break;
          }
          if (streamed == null) {
            throw ApiException(310, 'Too many redirects while downloading file');
          }

          if (allowAuth && isSameOrigin(currentUri.toString())) {
            _storeCookies(streamed, epoch: reqEpoch);
          }
          if ((streamed.statusCode == 429 || streamed.statusCode == 502 || streamed.statusCode == 503 || streamed.statusCode == 504) &&
              attempt < maxAttempts) {
            await streamed.stream.drain<void>();
            final retrySec = int.tryParse(streamed.headers['retry-after'] ?? '') ?? (attempt * 2);
            await Future.delayed(Duration(seconds: retrySec.clamp(1, 8)));
            continue;
          }
          if (streamed.statusCode == 401) {
            await streamed.stream.drain<void>();
            // Only our own server's 401 means the session ended; an expired
            // signed link on external storage (B2/R2/S3) must not sign us out.
            if (isSameOrigin(currentUri.toString())) {
              _sessionEnded(reqEpoch);
              throw ApiException(401, 'Session expired. Please sign in again.');
            }
            throw ApiException(403, 'This download link has expired. Please try again.');
          }
          if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
            await streamed.stream.drain<void>();
            throw ApiException(streamed.statusCode, 'Download failed (HTTP ${streamed.statusCode})');
          }
          final ct = (streamed.headers['content-type'] ?? '').toLowerCase();
          if (ct.contains('text/html')) {
            await streamed.stream.drain<void>();
            throw ApiException(502, 'Server returned an HTML page instead of file data');
          }

          final expectedLen = streamed.contentLength;
          final builder = BytesBuilder(copy: false);
          await for (final chunk in streamed.stream.timeout(const Duration(seconds: 45))) {
            builder.add(chunk);
            if (onProgress != null && chunk.isNotEmpty) {
              onProgress(chunk.length, expectedLen);
            }
          }
          final body = builder.takeBytes();
          if (body.isEmpty) {
            throw ApiException(502, 'Server returned an empty file');
          }
          if (expectPdf && !isValidPdfBytes(body)) {
            throw ApiException(502, 'Downloaded file is not a valid PDF');
          }
          return body;
        } catch (e) {
          if (e is ApiException) {
            if ((e.status == 429 || e.status >= 500) && attempt < maxAttempts) {
              await Future.delayed(Duration(milliseconds: 550 * attempt * attempt));
              continue;
            }
            rethrow;
          }
          if (!usedFallback && isSameOrigin(activeInitialUri.toString()) && _activateFallbackIfEligible(e)) {
            usedFallback = true;
            activeInitialUri = _rewriteUriToBase(activeInitialUri);
            attempt = 0;
            continue;
          }
          if (attempt >= maxAttempts) {
            throw ApiException(
              0,
              e is TimeoutException ? 'Download timed out. Try again.' : 'No connection. Check your internet.',
              offline: true,
              timedOut: e is TimeoutException,
            );
          }
          await Future.delayed(Duration(milliseconds: 500 * attempt * attempt));
        }
      }
    } finally {
      _releaseImgSlot();
      slowTimer.cancel();
      if (slowShown) {
        _slowCount--;
        if (_slowCount == 0) onSlow?.call(false);
      }
    }
  }

  /// Downloads a revision note PDF in a single pass:
  /// handles JSON `{url, external}` responses, direct binary PDF streams, and B2/R2 302 redirects
  /// without ever double-downloading or leaking cookies to external storage hosts.
  /// With [print] (note.book.v) the note's book print instead of its first one.
  Future<Uint8List> downloadNotePdf(
    int noteId, {
    String print = '',
    void Function(int chunkBytes, int? contentLength)? onProgress,
  }) async {
    final resolveUri = uri('/api/notes/$noteId/pdf', {'resolve': '1', if (print.isNotEmpty) 'v': print});
    final reqEpoch = _sessionEpoch;
    try {
      final req = http.Request('GET', resolveUri)
        ..followRedirects = false
        ..headers.addAll(authHeaders);
      final streamed = await _client.send(req).timeout(const Duration(seconds: 60));
      if (streamed.isRedirect ||
          (streamed.statusCode >= 300 && streamed.statusCode < 400 && streamed.headers['location'] != null)) {
        final loc = streamed.headers['location'] ?? '';
        await streamed.stream.drain<void>();
        if (loc.isNotEmpty) {
          final target = resolveUri.resolve(loc).toString();
          return await bytes(target, withAuth: isSameOrigin(target), expectPdf: true, onProgress: onProgress);
        }
      }
      final resp = await http.Response.fromStream(streamed).timeout(const Duration(seconds: 75));
      _storeCookies(resp, epoch: reqEpoch);
      if (resp.statusCode == 401) {
        _sessionEnded(reqEpoch);
        throw ApiException(401, 'Session expired. Please sign in again.');
      }
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        final ct = (resp.headers['content-type'] ?? '').toLowerCase();
        if (isValidPdfBytes(resp.bodyBytes)) {
          onProgress?.call(resp.bodyBytes.length, resp.bodyBytes.length);
          return resp.bodyBytes;
        }
        if (ct.contains('json') && resp.bodyBytes.isNotEmpty) {
          final meta = asMap(jsonDecode(utf8.decode(resp.bodyBytes)));
          final url = asStr(meta['url']).trim();
          if (url.isNotEmpty) {
            return await bytes(url, withAuth: isSameOrigin(url), expectPdf: true, onProgress: onProgress);
          }
        }
      }
      if (resp.statusCode == 404) {
        throw ApiException(404, 'PDF is not available for this note yet');
      }
    } on ApiException catch (e) {
      if (e.status == 401 || e.status == 404) rethrow;
    } catch (_) {}
    // Direct fallback
    return bytes('/api/notes/$noteId/pdf', withAuth: true, expectPdf: true, onProgress: onProgress);
  }
}

/// Small helpers for reading loosely-typed JSON safely.
Map<String, dynamic> asMap(dynamic v) => v is Map<String, dynamic> ? v : (v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{});
List<dynamic> asList(dynamic v) => v is List ? v : const [];
String asStr(dynamic v, [String d = '']) => v == null ? d : '$v';
int asInt(dynamic v, [int d = 0]) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('$v') ?? d;
}

double? asDoubleOrNull(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toDouble();
  return double.tryParse('$v');
}

bool asBool(dynamic v) => v == true || v == 1 || v == 'true' || v == '1';
