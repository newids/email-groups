import 'dart:async';
import 'dart:io';

import 'package:enough_mail/imap.dart';
import 'package:enough_mail/smtp.dart';

import '../../accounts/mail_account.dart';
import '../mail_source.dart';

/// 서버 로그인에 쓰는 비밀 값. 비밀번호 또는 OAuth 접근 토큰이다.
class MailCredential {
  /// 비밀번호로 로그인한다.
  MailCredential.password(String password)
    : isOAuth = false,
      _load = (({bool forceRefresh = false}) async => password);

  /// 기기에 보관한 비밀번호로 로그인한다. 보관한 값이 없으면
  /// [AuthRequiredException]을 던진다.
  MailCredential.stored(Future<String?> Function() read)
    : isOAuth = false,
      _load = (({bool forceRefresh = false}) async =>
          await read() ?? (throw const AuthRequiredException()));

  /// 접근 토큰으로 로그인한다(XOAUTH2).
  MailCredential.oauth(this._load) : isOAuth = true;

  final bool isOAuth;
  final Future<String> Function({bool forceRefresh}) _load;

  Future<String> secret({bool forceRefresh = false}) =>
      _load(forceRefresh: forceRefresh);
}

/// 서버에 연결하지 못했을 때 던진다.
class MailConnectionException implements Exception {
  const MailConnectionException(this.host, [this.detail]);

  final String host;
  final Object? detail;

  @override
  String toString() =>
      '$host 서버에 연결하지 못했습니다.${detail == null ? '' : ' ($detail)'}';
}

const _connectTimeout = Duration(seconds: 20);

/// IMAP 서버에 연결하고 로그인한다.
/// 로그인이 거절되면 [AuthRequiredException]을 던진다.
Future<ImapClient> openImap(
  ServerConfig server,
  String user,
  MailCredential credential,
) async {
  Future<ImapClient> attempt({required bool forceRefresh}) async {
    final secret = await credential.secret(forceRefresh: forceRefresh);
    final client = ImapClient(
      defaultWriteTimeout: const Duration(seconds: 30),
      defaultResponseTimeout: const Duration(seconds: 60),
    );
    try {
      await client.connectToServer(
        server.host,
        server.port,
        isSecure: server.security == ConnectionSecurity.tls,
        timeout: _connectTimeout,
      );
      if (server.security == ConnectionSecurity.startTls) {
        await client.startTls();
      }
    } catch (error) {
      await _quietly(client.disconnect);
      throw MailConnectionException(server.host, error);
    }
    try {
      if (credential.isOAuth) {
        await client.authenticateWithOAuth2(user, secret);
      } else {
        await client.login(user, secret);
      }
      return client;
    } on ImapException catch (error) {
      await _quietly(client.disconnect);
      throw AuthRequiredException(error.message);
    } catch (error) {
      await _quietly(client.disconnect);
      throw MailConnectionException(server.host, error);
    }
  }

  try {
    return await attempt(forceRefresh: false);
  } on AuthRequiredException {
    // 접근 토큰은 만료됐을 수 있으므로 한 번만 새로 받아 다시 시도한다.
    if (!credential.isOAuth) rethrow;
    return attempt(forceRefresh: true);
  }
}

/// SMTP 서버에 연결하고 로그인한다.
Future<SmtpClient> openSmtp(
  ServerConfig server,
  String user,
  MailCredential credential,
) async {
  final secret = await credential.secret();
  // 기기 이름이 서버에 전달되지 않도록 고정한 값을 쓴다.
  final client = SmtpClient('localhost');
  try {
    await client.connectToServer(
      server.host,
      server.port,
      isSecure: server.security == ConnectionSecurity.tls,
      timeout: _connectTimeout,
    );
    await client.ehlo().timeout(_connectTimeout);
    if (server.security == ConnectionSecurity.startTls) {
      await client.startTls().timeout(_connectTimeout);
    }
  } catch (error) {
    await _quietly(client.disconnect);
    throw MailConnectionException(server.host, error);
  }
  try {
    await client
        .authenticate(
          user,
          secret,
          credential.isOAuth
              ? AuthMechanism.xoauth2
              : client.serverInfo.supportsAuth(AuthMechanism.plain)
              ? AuthMechanism.plain
              : AuthMechanism.login,
        )
        .timeout(_connectTimeout);
    return client;
  } on SmtpException catch (error) {
    await _quietly(client.disconnect);
    throw AuthRequiredException(error.message);
  } catch (error) {
    await _quietly(client.disconnect);
    throw MailConnectionException(server.host, error);
  }
}

/// 연결이 끊겨서 생긴 오류인지.
bool isConnectionError(Object error) =>
    error is SocketException ||
    error is TimeoutException ||
    error is TlsException ||
    error is StateError;

Future<void> _quietly(Future<void> Function() action) async {
  try {
    await action();
  } catch (_) {
    // 닫는 도중의 오류는 결과에 영향이 없다.
  }
}

/// 입력한 정보로 받기 서버와 보내기 서버에 모두 로그인되는지 확인하고,
/// 로그인에 성공한 아이디를 채운 계정을 돌려준다.
///
/// 서비스에 따라 아이디가 메일 주소 전체이거나 @ 앞부분이라서 차례로 시도한다.
Future<MailAccount> verifyImapAccount(
  MailAccount account,
  MailCredential credential,
) async {
  final local = account.email.split('@').first;

  Future<String> firstWorking(
    String? fixed,
    Future<void> Function(String user) connect,
  ) async {
    final candidates = fixed != null ? [fixed] : [account.email, local];
    for (final user in candidates) {
      try {
        await connect(user);
        return user;
      } on AuthRequiredException {
        if (user == candidates.last) rethrow;
      }
    }
    throw StateError('unreachable');
  }

  final imapUser = await firstWorking(account.imapUser, (user) async {
    final client = await openImap(account.imap!, user, credential);
    await _quietly(client.logout);
    await _quietly(client.disconnect);
  });
  final smtpUser = await firstWorking(account.smtpUser ?? account.imapUser, (
    user,
  ) async {
    final client = await openSmtp(account.smtp!, user, credential);
    await _quietly(client.quit);
  });
  return MailAccount(
    id: account.id,
    kind: account.kind,
    providerId: account.providerId,
    email: account.email,
    imap: account.imap,
    smtp: account.smtp,
    imapUser: imapUser,
    smtpUser: smtpUser,
  );
}
