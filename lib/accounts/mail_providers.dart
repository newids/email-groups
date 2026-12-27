import 'mail_account.dart';

/// 계정을 추가할 때 고를 수 있는 메일 서비스.
///
/// 비밀번호로 연결하는 IMAP 서비스는 [mailProviders]에 항목을 더하면
/// 계정 추가 화면에 나타난다. 다른 방식의 서비스는 [AccountKind]와
/// `MailSource` 구현이 함께 필요하다.
class MailProvider {
  const MailProvider({
    required this.id,
    required this.name,
    required this.kind,
    this.badge = '',
    this.domains = const [],
    this.imap,
    this.smtp,
    this.passwordLabel = '비밀번호',
    this.help,
    this.savesSentMail = false,
  });

  final String id;
  final String name;
  final AccountKind kind;

  /// 계정 표시에 붙이는 한 글자.
  final String badge;

  /// 이 서비스의 메일 주소 도메인. 주소를 적을 때 예시로 보여준다.
  final List<String> domains;
  final ServerConfig? imap;
  final ServerConfig? smtp;
  final String passwordLabel;

  /// 연결하기 전에 서비스 쪽에서 해 두어야 하는 일.
  final String? help;

  /// SMTP로 보낸 메일을 서버가 보낸편지함에 직접 넣는지.
  /// 아니면 앱이 보낸편지함에 사본을 넣는다.
  final bool savesSentMail;
}

const mailProviders = <MailProvider>[
  MailProvider(
    id: 'gmail',
    name: 'Gmail',
    kind: AccountKind.google,
    badge: 'G',
    domains: ['gmail.com'],
  ),
  MailProvider(
    id: 'icloud',
    name: 'iCloud 메일',
    kind: AccountKind.imap,
    badge: 'i',
    domains: ['icloud.com', 'me.com', 'mac.com'],
    imap: ServerConfig('imap.mail.me.com', 993),
    smtp: ServerConfig('smtp.mail.me.com', 587, ConnectionSecurity.startTls),
    passwordLabel: '앱 암호',
    help:
        'Apple 계정 비밀번호로는 연결할 수 없습니다. account.apple.com의 '
        '로그인 및 보안에서 앱 암호를 만들어 입력하세요.',
  ),
  MailProvider(
    id: 'outlook',
    name: 'Outlook',
    kind: AccountKind.microsoft,
    badge: 'O',
    domains: ['outlook.com', 'hotmail.com', 'live.com'],
    imap: ServerConfig('outlook.office365.com', 993),
    smtp: ServerConfig('smtp.office365.com', 587, ConnectionSecurity.startTls),
    help: 'Outlook.com 계정은 설정 > 메일 > 전달 및 IMAP에서 IMAP 사용을 켜야 합니다',
    savesSentMail: true,
  ),
  MailProvider(
    id: 'naver',
    name: '네이버 메일',
    kind: AccountKind.imap,
    badge: 'N',
    domains: ['naver.com'],
    imap: ServerConfig('imap.naver.com', 993),
    smtp: ServerConfig('smtp.naver.com', 465),
    passwordLabel: '애플리케이션 비밀번호',
    help:
        '네이버 메일의 환경설정에서 IMAP/SMTP 사용을 켜고, 네이버 계정의 '
        '2단계 인증 관리에서 애플리케이션 비밀번호를 만들어 입력하세요.',
  ),
  MailProvider(
    id: 'daum',
    name: 'Daum 메일',
    kind: AccountKind.imap,
    badge: 'D',
    domains: ['daum.net', 'hanmail.net'],
    imap: ServerConfig('imap.daum.net', 993),
    smtp: ServerConfig('smtp.daum.net', 465),
    passwordLabel: '앱 비밀번호',
    help:
        'Daum 메일의 환경설정에서 IMAP/SMTP 사용을 켜고, '
        '카카오 계정에서 앱 비밀번호를 만들어 입력하세요.',
  ),
  MailProvider(
    id: 'yahoo',
    name: 'Yahoo 메일',
    kind: AccountKind.imap,
    badge: 'Y',
    domains: ['yahoo.com'],
    imap: ServerConfig('imap.mail.yahoo.com', 993),
    smtp: ServerConfig('smtp.mail.yahoo.com', 465),
    passwordLabel: '앱 비밀번호',
    help: 'Yahoo 계정 보안 메뉴에서 앱 비밀번호를 만들어 입력하세요.',
    savesSentMail: true,
  ),
  MailProvider(
    id: 'custom',
    name: '다른 메일 서버 (IMAP)',
    kind: AccountKind.imap,
    badge: '@',
  ),
];

const sampleProvider = MailProvider(
  id: 'sample',
  name: '샘플',
  kind: AccountKind.sample,
  badge: 'S',
);

/// [email] 계정이 쓰는 보내기 서버. Outlook.com 개인 계정은 회사·학교 계정과
/// 주소가 다르다.
ServerConfig? smtpFor(MailProvider provider, String email) =>
    provider.id == 'outlook' &&
        provider.domains.contains(email.toLowerCase().split('@').last)
    ? const ServerConfig(
        'smtp-mail.outlook.com',
        587,
        ConnectionSecurity.startTls,
      )
    : provider.smtp;

MailProvider providerById(String id) => mailProviders.firstWhere(
  (p) => p.id == id,
  orElse: () => id == sampleProvider.id ? sampleProvider : mailProviders.last,
);
