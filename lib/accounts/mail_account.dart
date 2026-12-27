import 'dart:convert';

import '../data/database.dart';

/// 계정에 연결하는 방식.
enum AccountKind {
  sample,

  /// Google 로그인과 Gmail API.
  google,

  /// Microsoft 로그인과 IMAP/SMTP.
  microsoft,

  /// 비밀번호로 연결하는 IMAP/SMTP.
  imap;

  bool get usesOAuth => this == google || this == microsoft;
}

/// 서버와 주고받는 내용을 암호화하는 방식.
enum ConnectionSecurity {
  /// 처음부터 TLS로 연결한다.
  tls,

  /// 연결한 뒤 TLS로 바꾼다. 서버가 지원하지 않으면 연결하지 않는다.
  startTls,

  /// 암호화하지 않는다. 시험에서만 쓰며 화면에서는 고를 수 없다.
  none,
}

class ServerConfig {
  const ServerConfig(
    this.host,
    this.port, [
    this.security = ConnectionSecurity.tls,
  ]);

  factory ServerConfig.fromJson(Map<String, dynamic> json) => ServerConfig(
    json['host'] as String,
    json['port'] as int,
    ConnectionSecurity.values.byName(json['security'] as String),
  );

  final String host;
  final int port;
  final ConnectionSecurity security;

  Map<String, dynamic> toJson() => {
    'host': host,
    'port': port,
    'security': security.name,
  };
}

/// 이 앱에 연결한 메일 계정 하나. 비밀번호와 토큰은 포함하지 않는다.
class MailAccount {
  const MailAccount({
    required this.id,
    required this.kind,
    required this.providerId,
    required this.email,
    this.imap,
    this.smtp,
    this.imapUser,
    this.smtpUser,
  });

  factory MailAccount.fromRow(AccountRow row) {
    final settings = jsonDecode(row.settings) as Map<String, dynamic>;
    ServerConfig? server(String key) => settings[key] == null
        ? null
        : ServerConfig.fromJson(settings[key] as Map<String, dynamic>);
    return MailAccount(
      id: row.id,
      kind: AccountKind.values.byName(row.kind),
      providerId: row.providerId,
      email: row.email,
      imap: server('imap'),
      smtp: server('smtp'),
      imapUser: settings['imapUser'] as String?,
      smtpUser: settings['smtpUser'] as String?,
    );
  }

  static const sample = MailAccount(
    id: 'fake',
    kind: AccountKind.sample,
    providerId: 'sample',
    email: '샘플 데이터',
  );

  /// 로컬 DB에서 계정을 구분하는 값. 메일 소스의 accountId와 같다.
  final String id;
  final AccountKind kind;

  /// `mailProviders`의 id.
  final String providerId;
  final String email;
  final ServerConfig? imap;
  final ServerConfig? smtp;

  /// 서버에 로그인할 때 쓰는 아이디. 없으면 메일 주소를 쓴다.
  final String? imapUser;
  final String? smtpUser;

  AccountRow toRow(DateTime now) => AccountRow(
    id: id,
    kind: kind.name,
    providerId: providerId,
    email: email,
    settings: jsonEncode({
      'imap': ?imap?.toJson(),
      'smtp': ?smtp?.toJson(),
      'imapUser': ?imapUser,
      'smtpUser': ?smtpUser,
    }),
    addedAt: now.millisecondsSinceEpoch,
    lastUsedAt: now.millisecondsSinceEpoch,
  );
}
