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

/// OAuth 로그인 서비스별 설정.
class OAuthConfig {
  const OAuthConfig({
    required this.serviceName,
    required this.clientId,
    this.clientSecret = '',
    required this.authEndpoint,
    required this.tokenEndpoint,
    this.revokeEndpoint,
    required this.scopes,
    this.extraAuthParameters = const {},
    this.redirectHost = '127.0.0.1',
    required this.loadEmail,
  });

  /// Google 데스크톱 앱 클라이언트. 보안 비밀은 Google이 설치형 앱에서는
  /// 비밀로 취급하지 않지만 토큰 교환 요청에는 함께 보내야 한다.
  factory OAuthConfig.google({
    String? clientId,
    String? clientSecret,
  }) => OAuthConfig(
    serviceName: 'Google',
    clientId:
        clientId ?? const String.fromEnvironment('GOOGLE_DESKTOP_CLIENT_ID'),
    clientSecret:
        clientSecret ??
        const String.fromEnvironment('GOOGLE_DESKTOP_CLIENT_SECRET'),
    authEndpoint: Uri.https('accounts.google.com', '/o/oauth2/v2/auth'),
    tokenEndpoint: Uri.https('oauth2.googleapis.com', '/token'),
    revokeEndpoint: Uri.https('oauth2.googleapis.com', '/revoke'),
    scopes: GoogleAuth.scopes,
    extraAuthParameters: const {'access_type': 'offline', 'prompt': 'consent'},
    loadEmail: _googleEmail,
  );

  /// Microsoft 공개 클라이언트(모바일 및 데스크톱 애플리케이션).
  /// 보안 비밀을 쓰지 않고, 리디렉션 주소는 `http://localhost`로 등록한다.
  factory OAuthConfig.microsoft({String? clientId}) => OAuthConfig(
    serviceName: 'Microsoft',
    clientId: clientId ?? const String.fromEnvironment('MICROSOFT_CLIENT_ID'),
    authEndpoint: Uri.https(
      'login.microsoftonline.com',
      '/common/oauth2/v2.0/authorize',
    ),
    tokenEndpoint: Uri.https(
      'login.microsoftonline.com',
      '/common/oauth2/v2.0/token',
    ),
    scopes: const [
      'openid',
      'email',
      'profile',
      'offline_access',
      'https://outlook.office.com/IMAP.AccessAsUser.All',
      'https://outlook.office.com/SMTP.Send',
    ],
    extraAuthParameters: const {'prompt': 'select_account'},
    redirectHost: 'localhost',
    loadEmail: _emailFromIdToken,
  );

  final String serviceName;
  final String clientId;
  final String clientSecret;
  final Uri authEndpoint;
  final Uri tokenEndpoint;

  /// 권한 회수 주소. 없는 서비스도 있다.
  final Uri? revokeEndpoint;
  final List<String> scopes;
  final Map<String, String> extraAuthParameters;
  final String redirectHost;

  /// 토큰 응답으로 로그인한 계정의 주소를 알아낸다.
  final Future<String> Function(http.Client http, Map<String, dynamic> tokens)
  loadEmail;

  static Future<String> _googleEmail(
    http.Client client,
    Map<String, dynamic> tokens,
  ) async {
    final profile = await client.get(
      Uri.https('gmail.googleapis.com', '/gmail/v1/users/me/profile'),
      headers: {'Authorization': 'Bearer ${tokens['access_token']}'},
    );
    if (profile.statusCode != 200) {
      throw StateError('계정 정보를 받지 못했습니다. (${profile.statusCode})');
    }
    final json =
        jsonDecode(utf8.decode(profile.bodyBytes)) as Map<String, dynamic>;
    return json['emailAddress'] as String;
  }

  /// 토큰 서버에서 TLS로 직접 받은 id_token이므로 서명은 따로 확인하지 않는다.
  static Future<String> _emailFromIdToken(
    http.Client client,
    Map<String, dynamic> tokens,
  ) async {
    final parts = '${tokens['id_token'] ?? ''}'.split('.');
    if (parts.length == 3) {
      final claims = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      ) as Map<String, dynamic>;
      for (final key in const ['email', 'preferred_username']) {
        final value = claims[key];
        if (value is String && value.contains('@')) return value;
      }
    }
    throw StateError('계정의 메일 주소를 알 수 없습니다.');
  }
}

/// 데스크톱용 OAuth 로그인.
///
/// 기본 브라우저에서 로그인하고, 결과를 이 앱이 잠시 열어 둔 로컬 주소로
/// 돌려받는다(OAuth 2.0 인증 코드 + PKCE).
/// 재발급 토큰은 [TokenStore]에 보관해 다음 실행 때 다시 쓴다.
class DesktopOAuth implements AuthProvider {
  DesktopOAuth({
    required this.config,
    required this._store,
    http.Client? httpClient,
    Future<bool> Function(Uri uri)? openBrowser,
    DateTime Function()? now,
    this.signInTimeout = const Duration(minutes: 5),
  }) : _http = httpClient ?? http.Client(),
       _openBrowser = openBrowser ?? _launch,
       _now = now ?? DateTime.now;

  final OAuthConfig config;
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
  bool get isConfigured => config.clientId.isNotEmpty;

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
    final redirectUri = 'http://${config.redirectHost}:${server.port}';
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
      final authUri = config.authEndpoint.replace(
        queryParameters: {
          'client_id': config.clientId,
          'redirect_uri': redirectUri,
          'response_type': 'code',
          'scope': config.scopes.join(' '),
          'code_challenge': challenge,
          'code_challenge_method': 'S256',
          'state': state,
          ...config.extraAuthParameters,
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
        throw StateError('${config.serviceName} 로그인 오류: $error');
      }

      final tokens = await _postToken({
        'grant_type': 'authorization_code',
        'code': result.queryParameters['code']!,
        'code_verifier': verifier,
        'redirect_uri': redirectUri,
      });
      final refreshToken = tokens['refresh_token'] as String?;
      if (refreshToken == null) {
        throw StateError('재발급 토큰을 받지 못했습니다.');
      }
      _refreshToken = refreshToken;
      _remember(tokens);

      final email = await config.loadEmail(_http, tokens);
      _email = email;
      await _save();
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
    // Microsoft처럼 쓸 때마다 재발급 토큰을 바꿔 주는 서비스가 있다.
    final rotated = tokens['refresh_token'] as String?;
    if (rotated != null && rotated != refreshToken) {
      _refreshToken = rotated;
      await _save();
    }
    return _accessToken!;
  }

  @override
  Future<void> signOut() async {
    final token = _refreshToken;
    _clear();
    await _store.delete();
    final revoke = config.revokeEndpoint;
    if (token != null && revoke != null) {
      try {
        // 서비스 쪽에서도 이 앱의 접근 권한을 거둔다. 실패해도 로그아웃은 끝낸다.
        await _http.post(revoke, body: {'token': token});
      } catch (_) {}
    }
  }

  Future<void> _save() => _store.write(
    jsonEncode({'refresh_token': _refreshToken, 'email': _email}),
  );

  Future<Map<String, dynamic>> _postToken(Map<String, String> fields) async {
    final response = await _http.post(
      config.tokenEndpoint,
      body: {
        'client_id': config.clientId,
        if (config.clientSecret.isNotEmpty)
          'client_secret': config.clientSecret,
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
