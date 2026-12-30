/// 메일 소스가 돌려주는 메일 한 통의 메타데이터. 본문은 포함하지 않는다.
class MailMessage {
  const MailMessage({
    required this.id,
    required this.threadId,
    required this.senderEmail,
    required this.senderName,
    required this.subject,
    required this.snippet,
    required this.receivedAt,
    required this.isUnread,
    required this.inInbox,
    required this.hasAttachment,
    required this.category,
  });

  final String id;
  final String threadId;
  final String senderEmail;
  final String senderName;
  final String subject;
  final String snippet;
  final DateTime receivedAt;
  final bool isUnread;
  final bool inInbox;
  final bool hasAttachment;
  final MailCategory category;
}

enum MailCategory { primary, promotions, social, updates }

/// 묶음 단위로 실행하는 동작.
enum MailAction { markRead, markUnread, archive, trash }

/// 발신자 주소를 묶기 기준으로 쓸 수 있게 정리한다.
String normalizeEmail(String email) => email.trim().toLowerCase();

String domainOf(String email) {
  final at = email.lastIndexOf('@');
  return at < 0 ? '' : email.substring(at + 1).toLowerCase();
}

/// 누구나 주소를 만들 수 있는 메일 서비스의 도메인.
/// 도메인으로 묶을 때 이 도메인의 발신자는 주소별로 따로 둔다.
const publicMailDomains = [
  'gmail.com',
  'googlemail.com',
  'naver.com',
  'daum.net',
  'hanmail.net',
  'kakao.com',
  'nate.com',
  'outlook.com',
  'hotmail.com',
  'live.com',
  'msn.com',
  'yahoo.com',
  'yahoo.co.kr',
  'icloud.com',
  'me.com',
  'proton.me',
  'protonmail.com',
];

/// 목록에 적용하는 조건.
class MailFilter {
  const MailFilter({
    this.unreadOnly = false,
    this.attachmentOnly = false,
    this.category,
    this.withinDays,
    this.query = '',
  });

  final bool unreadOnly;
  final bool attachmentOnly;

  /// null이면 모든 분류.
  final MailCategory? category;

  /// 최근 며칠 안에 받은 메일만 볼지. null이면 전체 기간.
  final int? withinDays;

  /// 발신자 이름·주소와 제목에서 찾을 말.
  final String query;

  /// 검색어를 뺀 조건 가운데 켜진 것의 수.
  int get optionCount =>
      (unreadOnly ? 1 : 0) +
      (attachmentOnly ? 1 : 0) +
      (category != null ? 1 : 0) +
      (withinDays != null ? 1 : 0);

  bool get isActive => optionCount > 0 || query.trim().isNotEmpty;

  /// [category]와 [withinDays]는 null로 되돌릴 수 있도록 함수로 받는다.
  MailFilter copyWith({
    bool? unreadOnly,
    bool? attachmentOnly,
    MailCategory? Function()? category,
    int? Function()? withinDays,
    String? query,
  }) => MailFilter(
    unreadOnly: unreadOnly ?? this.unreadOnly,
    attachmentOnly: attachmentOnly ?? this.attachmentOnly,
    category: category == null ? this.category : category(),
    withinDays: withinDays == null ? this.withinDays : withinDays(),
    query: query ?? this.query,
  );

  @override
  bool operator ==(Object other) =>
      other is MailFilter &&
      other.unreadOnly == unreadOnly &&
      other.attachmentOnly == attachmentOnly &&
      other.category == category &&
      other.withinDays == withinDays &&
      other.query == query;

  @override
  int get hashCode =>
      Object.hash(unreadOnly, attachmentOnly, category, withinDays, query);
}
