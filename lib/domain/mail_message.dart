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
enum MailAction { markRead, archive, trash }

/// 발신자 주소를 묶기 기준으로 쓸 수 있게 정리한다.
String normalizeEmail(String email) => email.trim().toLowerCase();

String domainOf(String email) {
  final at = email.lastIndexOf('@');
  return at < 0 ? '' : email.substring(at + 1).toLowerCase();
}
