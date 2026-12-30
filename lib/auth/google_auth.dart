import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../data/mail_source.dart';
import 'auth_provider.dart';

/// Android와 iOS용 Google 로그인. Gmail 접근 토큰 발급을 맡는다.
///
/// 클라이언트 ID는 빌드할 때 `--dart-define`으로 넣는다(docs/GMAIL_SETUP.md).
class GoogleAuth implements AuthProvider {
  /// 기기의 로그인 상태가 하나뿐이라 앱 전체에서 함께 쓴다.
  static final shared = GoogleAuth();

  /// 메일을 읽고 라벨을 바꾸는 데 필요한 권한. 영구 삭제 권한은 포함하지 않는다.
  static const scopes = ['https://www.googleapis.com/auth/gmail.modify'];

  /// iOS용 OAuth 클라이언트 ID.
  static const iosClientId = String.fromEnvironment('GOOGLE_IOS_CLIENT_ID');

  /// 웹 애플리케이션 유형의 OAuth 클라이언트 ID. Android 로그인에 필요하다.
  static const serverClientId = String.fromEnvironment(
    'GOOGLE_SERVER_CLIENT_ID',
  );

  static const _tokenLifetime = Duration(minutes: 45);

  GoogleSignInAccount? _account;
  String? _token;
  DateTime? _tokenFetchedAt;
  Future<void>? _initialized;

  /// 이 기기에서 Google 로그인을 쓸 수 있는지.
  @override
  bool get isSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// 빌드에 클라이언트 ID가 들어 있는지.
  @override
  bool get isConfigured => switch (defaultTargetPlatform) {
    TargetPlatform.android => serverClientId.isNotEmpty,
    TargetPlatform.iOS => iosClientId.isNotEmpty,
    _ => false,
  };

  @override
  bool get canCancelSignIn => false;

  @override
  void cancelSignIn() {}

  Future<void> _ensureInitialized() {
    return _initialized ??= GoogleSignIn.instance.initialize(
      clientId: iosClientId.isEmpty ? null : iosClientId,
      serverClientId: serverClientId.isEmpty ? null : serverClientId,
    );
  }

  /// 이전에 로그인한 계정이 있으면 화면 없이 복원한다.
  /// 로그인돼 있고 Gmail 권한도 있으면 계정 주소를, 아니면 null을 돌려준다.
  @override
  Future<String?> restore() async {
    if (!isSupported || !isConfigured) return null;
    try {
      await _ensureInitialized();
      final account = await GoogleSignIn.instance
          .attemptLightweightAuthentication();
      if (account == null) return null;
      final authorization = await account.authorizationClient
          .authorizationForScopes(scopes);
      if (authorization == null) return null;
      _account = account;
      _remember(authorization.accessToken);
      return account.email;
    } on GoogleSignInException {
      return null;
    }
  }

  /// 로그인 화면을 띄우고 Gmail 권한을 요청한다. 계정 주소를 돌려준다.
  /// 사용자가 취소하면 null을 돌려준다.
  @override
  Future<String?> signIn() async {
    await _ensureInitialized();
    try {
      final account = await GoogleSignIn.instance.authenticate(
        scopeHint: scopes,
      );
      final client = account.authorizationClient;
      final authorization =
          await client.authorizationForScopes(scopes) ??
          await client.authorizeScopes(scopes);
      _account = account;
      _remember(authorization.accessToken);
      return account.email;
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) return null;
      rethrow;
    }
  }

  /// Gmail API 호출에 쓸 접근 토큰.
  @override
  Future<String> accessToken({bool forceRefresh = false}) async {
    final account = _account;
    if (account == null) throw const AuthRequiredException();

    final fetchedAt = _tokenFetchedAt;
    final cached = _token;
    if (!forceRefresh &&
        cached != null &&
        fetchedAt != null &&
        DateTime.now().difference(fetchedAt) < _tokenLifetime) {
      return cached;
    }
    if (cached != null) {
      // 만료된 토큰을 기기 캐시에서 지워야 새 토큰을 받을 수 있다.
      await account.authorizationClient.clearAuthorizationToken(
        accessToken: cached,
      );
    }
    final authorization = await account.authorizationClient
        .authorizationForScopes(scopes);
    if (authorization == null) throw const AuthRequiredException();
    _remember(authorization.accessToken);
    return authorization.accessToken;
  }

  @override
  Future<void> signOut() async {
    _account = null;
    _token = null;
    _tokenFetchedAt = null;
    if (_initialized != null) await GoogleSignIn.instance.signOut();
  }

  void _remember(String token) {
    _token = token;
    _tokenFetchedAt = DateTime.now();
  }
}
