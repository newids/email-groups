import 'package:flutter/foundation.dart';

import 'desktop_google_auth.dart';
import 'google_auth.dart';

/// 로그인과 접근 토큰 발급을 맡는 쪽이 따르는 인터페이스.
abstract class AuthProvider {
  /// 이 기기에서 로그인을 쓸 수 있는지.
  bool get isSupported;

  /// 빌드에 클라이언트 ID가 들어 있는지.
  bool get isConfigured;

  /// 진행 중인 로그인을 사용자가 취소할 수 있는지.
  bool get canCancelSignIn;

  /// 이전 로그인이 있으면 화면 없이 복원하고 계정 주소를 돌려준다.
  Future<String?> restore();

  /// 로그인 절차를 시작한다. 계정 주소를, 취소하면 null을 돌려준다.
  Future<String?> signIn();

  /// 진행 중인 로그인을 그만둔다.
  void cancelSignIn();

  /// 메일 API 호출에 쓸 접근 토큰.
  Future<String> accessToken({bool forceRefresh = false});

  Future<void> signOut();
}

/// 실행 중인 기기에 맞는 로그인 구현을 고른다.
AuthProvider createAuthProvider() {
  if (!kIsWeb &&
      const {
        TargetPlatform.linux,
        TargetPlatform.macOS,
        TargetPlatform.windows,
      }.contains(defaultTargetPlatform)) {
    return DesktopGoogleAuth();
  }
  return GoogleAuth();
}
