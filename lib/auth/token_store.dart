import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

/// 로그인 정보를 기기에 보관하는 곳.
abstract class TokenStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> delete();
}

/// 이 기기에 맞는 보관 방법을 고른다.
///
/// Linux에서는 키링 서비스가 없는 환경이 흔하고, 그런 환경에서 보안 저장소
/// 플러그인을 부르면 앱이 강제 종료되기 때문에 파일에 보관한다.
///
/// [name]은 계정마다 다른 값이다.
TokenStore createTokenStore(String name) =>
    Platform.isLinux ? FileTokenStore(name: name) : SecureTokenStore(name);

/// 앱이 켜져 있는 동안만 기억한다.
class MemoryTokenStore implements TokenStore {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async => this.value = value;

  @override
  Future<void> delete() async => value = null;
}

/// 앱 데이터 폴더의 파일에 보관한다. 파일은 소유자만 읽고 쓸 수 있게 만든다.
/// 내용은 암호화하지 않으므로 같은 사용자 계정으로 실행되는 프로그램은 읽을 수 있다.
class FileTokenStore implements TokenStore {
  FileTokenStore({
    this.name = 'google_auth',
    Future<Directory> Function()? directory,
  }) : _directory = directory ?? getApplicationSupportDirectory;

  /// 파일 이름. 메일 주소처럼 파일 이름에 쓸 수 없는 글자가 들어갈 수 있어
  /// 기록할 때 바꿔 쓴다.
  final String name;
  final Future<Directory> Function() _directory;

  Future<File> _file() async =>
      File('${(await _directory()).path}/${Uri.encodeComponent(name)}.json');

  @override
  Future<String?> read() async {
    try {
      final file = await _file();
      return await file.exists() ? await file.readAsString() : null;
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<void> write(String value) async {
    try {
      final file = await _file();
      await file.parent.create(recursive: true);
      // 내용을 쓰기 전에 빈 파일의 권한부터 좁힌다.
      await file.writeAsString('', flush: true);
      if (!Platform.isWindows) {
        await Process.run('chmod', ['600', file.path]);
      }
      await file.writeAsString(value, flush: true);
    } on FileSystemException {
      // 보관에 실패해도 이번 실행에서는 로그인 상태로 쓸 수 있다.
    }
  }

  @override
  Future<void> delete() async {
    try {
      final file = await _file();
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // 지울 것이 없는 경우.
    }
  }
}

/// 운영체제의 보안 저장소(macOS 키체인, Windows 자격 증명 관리자)에 보관한다.
/// 보안 저장소를 쓸 수 없는 환경에서는 보관하지 않고 넘어간다.
/// 이 경우 로그인은 앱을 끌 때까지만 유지된다.
class SecureTokenStore implements TokenStore {
  const SecureTokenStore(this._key);

  final String _key;

  /// 서명 팀 없이 빌드한 macOS 앱은 Keychain Sharing 권한을 쓸 수 없다.
  /// 그런 빌드에서는 `--dart-define=MACOS_LEGACY_KEYCHAIN=true`를 넘겨
  /// 이 권한이 필요 없는 예전 방식의 키체인에 보관한다.
  static const _legacyMacKeychain = bool.fromEnvironment(
    'MACOS_LEGACY_KEYCHAIN',
  );
  static const _storage = FlutterSecureStorage(
    mOptions: MacOsOptions(usesDataProtectionKeychain: !_legacyMacKeychain),
  );

  @override
  Future<String?> read() async {
    try {
      return await _storage.read(key: _key);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String value) async {
    try {
      await _storage.write(key: _key, value: value);
    } catch (_) {
      // 보관에 실패해도 이번 실행에서는 로그인 상태로 쓸 수 있다.
    }
  }

  @override
  Future<void> delete() async {
    try {
      await _storage.delete(key: _key);
    } catch (_) {
      // 지울 것이 없거나 저장소를 쓸 수 없는 경우.
    }
  }
}
