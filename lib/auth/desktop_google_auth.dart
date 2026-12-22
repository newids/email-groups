import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../data/mail_source.dart';
import 'auth_provider.dart';
import 'google_auth.dart';
import 'token_store.dart';

/// 데스크톱용 Google 로그인.
///
/// 기본 브라우저에서 로그인하고, 결과를 이 앱이 잠시 열어 둔 로컬 주소
/// (`http://127.0.0.1:<포트>`)로 돌려받는다(OAuth 2.0 인증 코드 + PKCE).
/// 재발급 토큰은 [TokenStore]에 보관해 다음 실행 때 다시 쓴다.
class DesktopGoogleAuth implements AuthProvider {
  DesktopGoogleAuth({
    String? clientId,
    String? clientSecret,
    http.Client? httpClient,
    TokenStore? store,
    Future<bool> Function(Uri uri)? openBrowser,
    DateTime Function()? now,
    this.signInTimeout = const Duration(minutes: 5),
  }) : clientId = clientId ?? _envClientId,
       clientSecret = clientSecret ?? _envClientSecret,
       _http = httpClient ?? http.Client(),
       _store = store ?? createTokenStore(),
       _openBrowser = openBrowser ?? _launch,
       _now = now ?? DateTime.now;

  /// "데스크톱 앱" 유형의 OAuth 클라이언트 ID.
  static const _envClientId = String.fromEnvironment(
    'GOOGLE_DESKTOP_CLIENT_ID',
  );

  /// 데스크톱 앱 클라이언트의 보안 비밀. Google은 설치형 앱의 이 값을
  /// 비밀로 취급하지 않지만 토큰 교환 요청에는 함께 보내야 한다.
  static const _envClientSecret = String.fromEnvironment(
    'GOOGLE_DESKTOP_CLIENT_SECRET',
  );

  static final _authEndpoint = Uri.https(
    'accounts.google.com',
    '/o/oauth2/v2/auth',
  );
  static final _tokenEndpoint = Uri.https('oauth2.googleapis.com', '/token');
  static final _revokeEndpoint = Uri.https('oauth2.googleapis.com', '/revoke');
  static final _profileEndpoint = Uri.https(
    'gmail.googleapis.com',
    '/gmail/v1/users/me/profile',
  );

  final String clientId;
  final String clientSecret;
  final Duration signInTimeout;
  final http.Client _http;
  final TokenStore _store;
  final Future<bool> Function(Uri uri) _openBrowser;
  final DateTime Function() _now;

  String? _email;
  String? _refreshToken;
  String? _accessToken;
  DateTime? _accessTokenExpiry;
  Completer<Uri?>? _pendingCallback;

  static Future<bool> _launch(Uri uri) =>
      launchUrl(uri, mode: LaunchMode.externalApplication);

  @override
  bool get isSupported => true;

  @override
  bool get isConfigured => clientId.isNotEmpty;

  @override
  bool get canCancelSignIn => true;

  @override
  Future<String?> restore() async {
    if (!isConfigured) return null;
    final saved = await _store.read();
    if (saved == null) return null;
    try {
      final json = jsonDecode(saved) as Map<String, dynamic>;
      _refreshToken = json['refresh_token'] as String;
      _email = json['email'] as String;
      return _email;
    } catch (_) {
      await _store.delete();
      return null;
    }
  }

  @override
  Future<String?> signIn() async {
    final verifier = _randomString(64);
    final state = _randomString(32);
    final challenge = base64Url
        .encode(sha256.convert(ascii.encode(verifier)).bytes)
        .replaceAll('=', '');

    // 포트 0을 주면 운영체제가 비어 있는 포트를 골라 준다.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final redirectUri = 'http://127.0.0.1:${server.port}';
    final callback = Completer<Uri?>();
    _pendingCallback = callback;

    server.listen((request) async {
      final uri = request.uri;
      final isCallback =
          uri.path == '/' &&
          (uri.queryParameters.containsKey('code') ||
              uri.queryParameters.containsKey('error'));
      // 브라우저가 함께 요청하는 파비콘 같은 것은 무시한다.
      if (!isCallback || uri.queryParameters['state'] != state) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }
      final ok = uri.queryParameters.containsKey('code');
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.html
        ..write(_resultPage(ok));
      await request.response.close();
      if (!callback.isCompleted) callback.complete(uri);
    });

    try {
      final authUri = _authEndpoint.replace(
        queryParameters: {
          'client_id': clientId,
          'redirect_uri': redirectUri,
          'response_type': 'code',
          'scope': GoogleAuth.scopes.join(' '),
          'code_challenge': challenge,
          'code_challenge_method': 'S256',
          'state': state,
          'access_type': 'offline',
          'prompt': 'consent',
        },
      );
      if (!await _openBrowser(authUri)) {
        throw StateError('브라우저를 열지 못했습니다.');
      }

      final result = await callback.future.timeout(
        signInTimeout,
        onTimeout: () => null,
      );
      // 취소했거나 시간 안에 로그인을 끝내지 않은 경우.
      if (result == null) return null;
      if (result.queryParameters['error'] case final error?) {
        if (error == 'access_denied') return null;
        throw StateError('Google 로그인 오류: $error');
      }

      final tokens = await _postToken({
        'grant_type': 'authorization_code',
        'code': result.queryParameters['code']!,
        'code_verifier': verifier,
        'redirect_uri': redirectUri,
      });
      final refreshToken = tokens['refresh_token'] as String?;
      if (refreshToken == null) {
        throw StateError('Google이 재발급 토큰을 주지 않았습니다.');
      }
      _refreshToken = refreshToken;
      _remember(tokens);

      final profile = await _http.get(
        _profileEndpoint,
        headers: {'Authorization': 'Bearer $_accessToken'},
      );
      if (profile.statusCode != 200) {
        throw StateError('계정 정보를 받지 못했습니다. (${profile.statusCode})');
      }
      final email =
          (jsonDecode(utf8.decode(profile.bodyBytes))
                  as Map<String, dynamic>)['emailAddress']
              as String;
      _email = email;
      await _store.write(
        jsonEncode({'refresh_token': refreshToken, 'email': email}),
      );
      return email;
    } catch (_) {
      _clear();
      rethrow;
    } finally {
      _pendingCallback = null;
      await server.close(force: true);
    }
  }

  @override
  void cancelSignIn() {
    final pending = _pendingCallback;
    if (pending != null && !pending.isCompleted) pending.complete(null);
  }

  @override
  Future<String> accessToken({bool forceRefresh = false}) async {
    final refreshToken = _refreshToken;
    if (refreshToken == null) throw const AuthRequiredException();

    final expiry = _accessTokenExpiry;
    final cached = _accessToken;
    if (!forceRefresh &&
        cached != null &&
        expiry != null &&
        _now().isBefore(expiry)) {
      return cached;
    }
    final tokens = await _postToken({
      'grant_type': 'refresh_token',
      'refresh_token': refreshToken,
    });
    _remember(tokens);
    return _accessToken!;
  }

  @override
  Future<void> signOut() async {
    final token = _refreshToken;
    _clear();
    await _store.delete();
    if (token != null) {
      try {
        // Google 쪽에서도 이 앱의 접근 권한을 거둔다. 실패해도 로그아웃은 끝낸다.
        await _http.post(_revokeEndpoint, body: {'token': token});
      } catch (_) {}
    }
  }

  Future<Map<String, dynamic>> _postToken(Map<String, String> fields) async {
    final response = await _http.post(
      _tokenEndpoint,
      body: {
        'client_id': clientId,
        if (clientSecret.isNotEmpty) 'client_secret': clientSecret,
        ...fields,
      },
    );
    Map<String, dynamic> body;
    try {
      body =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    } on FormatException {
      body = const {};
    }
    if (response.statusCode == 200) return body;
    if (body['error'] == 'invalid_grant') {
      // 재발급 토큰이 만료됐거나 사용자가 권한을 거둔 경우.
      _clear();
      await _store.delete();
      throw const AuthRequiredException();
    }
    throw StateError(
      '토큰을 받지 못했습니다. (${response.statusCode} ${body['error'] ?? ''})',
    );
  }

  void _remember(Map<String, dynamic> tokens) {
    _accessToken = tokens['access_token'] as String;
    final seconds = (tokens['expires_in'] as num?)?.toInt() ?? 3600;
    // 만료 직전에 쓰다가 실패하지 않도록 1분 일찍 새로 받는다.
    _accessTokenExpiry = _now().add(Duration(seconds: seconds - 60));
  }

  void _clear() {
    _email = null;
    _refreshToken = null;
    _accessToken = null;
    _accessTokenExpiry = null;
  }

  static String _randomString(int length) {
    const chars =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';
    final random = Random.secure();
    return String.fromCharCodes([
      for (var i = 0; i < length; i++)
        chars.codeUnitAt(random.nextInt(chars.length)),
    ]);
  }

  static String _resultPage(bool ok) {
    final text = ok
        ? '로그인이 끝났습니다. 이 창을 닫고 앱으로 돌아가세요.'
        : '로그인이 취소되었습니다. 이 창을 닫고 앱에서 다시 시도해 주세요.';
    return '<!DOCTYPE html><html lang="ko"><head><meta charset="utf-8">'
        '<title>메일 묶어보기</title></head>'
        '<body style="font-family: sans-serif; padding: 48px;">'
        '<p>$text</p></body></html>';
  }
}
