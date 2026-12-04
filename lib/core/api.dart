import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';

/// Error from the server, with the `detail` message the site shows and any JSON body.
class ApiException implements Exception {
  final int status;
  final String message;
  final bool offline;
  final int retryAfter;
  final Map<String, dynamic>? body;

  ApiException(
    this.status,
    this.message, {
    this.offline = false,
    this.retryAfter = 0,
    this.body,
  });

  @override
  String toString() => message;
}

/// Talks to the PaperPilot server the same way the website does:
/// JSON in and out, signed in with the session cookie that login sets.
class Api {
  Api._();
  static final Api instance = Api._();

  static const _kServer = 'pp_server';
  static const _kCookies = 'pp_cookies';

  final http.Client _client = http.Client();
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
    } catch (_) {}
  }

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    final saved = p.getString(_kServer) ?? '';
    baseUrl = kDefaultServer;
    if (saved.isNotEmpty && _origin(saved) != _origin(kDefaultServer)) {
      await p.remove(_kServer);
      await p.remove(_kCookies);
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

  Future<void> clearSession() async {
    _cookies.clear();
    await _cookieSaveChain;
    final p = await SharedPreferences.getInstance();
    await p.remove(_kCookies);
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

  void _storeCookies(http.BaseResponse resp) {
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

  Future<dynamic> post(String path, [Object? body, Duration timeout = const Duration(seconds: 75)]) =>
      _send('POST', path, body: body, timeout: timeout);

  Future<dynamic> put(String path, [Object? body, Duration timeout = const Duration(seconds: 75)]) =>
      _send('PUT', path, body: body, timeout: timeout);

  Future<dynamic> patch(String path, [Object? body, Duration timeout = const Duration(seconds: 75)]) =>
      _send('PATCH', path, body: body, timeout: timeout);

  Future<dynamic> delete(String path, [Object? body, Duration timeout = const Duration(seconds: 75)]) =>
      _send('DELETE', path, body: body, timeout: timeout);

  Future<dynamic> request(String method, String path, {Map<String, String>? query, Object? body}) =>
      _send(method, path, query: query, body: body);

  Future<dynamic> _send(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    Duration timeout = const Duration(seconds: 75),
  }) async {
    if (baseUrl.isEmpty) baseUrl = kDefaultServer;
    final req = http.Request(method, uri(path, query));
    req.headers.addAll(authHeaders);
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    late http.Response resp;
    final attempts = method == 'GET' ? 3 : 1;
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
          // Respect transient 429/503 Retry-After on idempotent GETs (capped at 8s).
          if (method == 'GET' && (resp.statusCode == 429 || resp.statusCode == 503) && i < attempts) {
            final retrySec = int.tryParse(resp.headers['retry-after'] ?? '') ?? 1;
            final waitMs = (retrySec.clamp(1, 8)) * 1000;
            await Future.delayed(Duration(milliseconds: waitMs));
            continue;
          }
          break;
        } catch (e) {
          if (i >= attempts) {
            throw ApiException(
              0,
              e is TimeoutException ? 'The server took too long — please retry' : 'No connection — check your internet',
              offline: true,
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
    _storeCookies(resp);
    dynamic data;
    final ct = resp.headers['content-type'] ?? '';
    if (resp.bodyBytes.isNotEmpty && ct.contains('json')) {
      try {
        data = jsonDecode(utf8.decode(resp.bodyBytes));
      } catch (_) {}
    }
    if (resp.statusCode >= 200 && resp.statusCode < 300) return data ?? <String, dynamic>{};
    final bodyMap = data is Map ? Map<String, dynamic>.from(data) : null;
    final detail = (bodyMap != null && bodyMap['detail'] != null) ? '${bodyMap['detail']}' : 'HTTP ${resp.statusCode}';
    if (resp.statusCode == 401) {
      onUnauthorized?.call();
    }
    if (resp.statusCode == 503 && bodyMap != null && bodyMap['maintenance'] == true) {
      onMaintenance?.call(detail);
    }
    final retry = int.tryParse(resp.headers['retry-after'] ?? '') ?? 0;
    throw ApiException(resp.statusCode, detail, retryAfter: retry, body: bodyMap);
  }

  http.Request _clone(http.Request r) {
    final c = http.Request(r.method, r.url);
    c.headers.addAll(r.headers);
    if (r.bodyBytes.isNotEmpty) c.bodyBytes = r.bodyBytes;
    return c;
  }

  /// Downloads raw bytes (PDFs, images) with optional session cookie.
  Future<Uint8List> bytes(String pathOrUrl, {bool withAuth = true}) async {
    final u = Uri.parse(absolute(pathOrUrl));
    for (var attempt = 1;; attempt++) {
      try {
        final resp = await _client.get(u, headers: withAuth ? authHeaders : null).timeout(const Duration(seconds: 90));
        if (withAuth) _storeCookies(resp);
        if ((resp.statusCode == 429 || resp.statusCode == 503) && attempt < 3) {
          final retrySec = int.tryParse(resp.headers['retry-after'] ?? '') ?? 2;
          await Future.delayed(Duration(seconds: retrySec.clamp(1, 6)));
          continue;
        }
        if (resp.statusCode < 200 || resp.statusCode >= 300) {
          throw ApiException(resp.statusCode, 'Download failed (HTTP ${resp.statusCode})');
        }
        return resp.bodyBytes;
      } catch (e) {
        if (e is ApiException || attempt >= 2) rethrow;
        await Future.delayed(const Duration(milliseconds: 500));
      }
    }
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
