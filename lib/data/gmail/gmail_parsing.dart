import 'dart:convert';

import '../../domain/compose.dart';
import '../../domain/mail_message.dart';
import '../mail_source.dart';

/// From 헤더를 표시 이름과 주소로 나눈다.
/// `"홍길동" <a@b.example>`, `홍길동 <a@b.example>`, `a@b.example` 형식을 다룬다.
({String name, String email}) parseFromHeader(String value) {
  final trimmed = value.trim();
  final open = trimmed.lastIndexOf('<');
  final close = trimmed.lastIndexOf('>');
  if (open >= 0 && close > open) {
    final email = trimmed.substring(open + 1, close).trim();
    var name = trimmed.substring(0, open).trim();
    if (name.length >= 2 && name.startsWith('"') && name.endsWith('"')) {
      name = name.substring(1, name.length - 1).replaceAll(r'\"', '"').trim();
    }
    return (name: name.isEmpty ? email : name, email: normalizeEmail(email));
  }
  return (name: trimmed, email: normalizeEmail(trimmed));
}

/// 목록 화면이 다루지 않는 메일(임시 보관, 채팅 기록)인지 확인한다.
bool isIgnoredMessage(Map<String, dynamic> json) {
  final labels = _labels(json);
  return labels.contains('DRAFT') || labels.contains('CHAT');
}

/// `messages.get(format=metadata)` 응답을 메일 메타데이터로 바꾼다.
MailMessage parseMessageMetadata(Map<String, dynamic> json) {
  final labels = _labels(json);
  final headers = _headers(json);
  final from = parseFromHeader(headers['from'] ?? '');
  final contentType = (headers['content-type'] ?? '').toLowerCase();
  final subject = (headers['subject'] ?? '').trim();

  return MailMessage(
    id: json['id'] as String,
    threadId: json['threadId'] as String? ?? json['id'] as String,
    senderEmail: from.email.isEmpty ? '(알 수 없음)' : from.email,
    senderName: from.name,
    subject: subject.isEmpty ? '(제목 없음)' : subject,
    snippet: _unescapeHtml(json['snippet'] as String? ?? ''),
    receivedAt: DateTime.fromMillisecondsSinceEpoch(
      int.parse(json['internalDate'] as String? ?? '0'),
    ),
    isUnread: labels.contains('UNREAD'),
    inInbox: labels.contains('INBOX') && !labels.contains('TRASH'),
    // metadata 형식에는 첨부 정보가 없어서 본문 형식으로 추정한다.
    hasAttachment: contentType.startsWith('multipart/mixed'),
    category: _category(labels),
  );
}

/// 답장에 쓸 머리글을 꺼낸다. 형식이 잘못된 주소는 건너뛴다.
MailHeaders parseReplyHeaders(Map<String, dynamic> json) {
  final headers = _headers(json);
  List<MailAddress> addresses(String name) {
    try {
      return parseAddressList(headers[name] ?? '');
    } on FormatException {
      return const [];
    }
  }

  final messageId = headers['message-id']?.trim();
  return MailHeaders(
    messageId: messageId == null || messageId.isEmpty ? null : messageId,
    references: [
      for (final id in (headers['references'] ?? '').split(RegExp(r'\s+')))
        if (id.isNotEmpty) id,
    ],
    replyTo: addresses('reply-to'),
    to: addresses('to'),
    cc: addresses('cc'),
  );
}

/// `messages.get(format=full)` 응답에서 본문을 꺼낸다.
/// 글은 text/plain을 우선하고, 없으면 text/html에서 태그를 걷어 낸다.
MailBody extractBody(Map<String, dynamic> json) {
  final payload = json['payload'];
  if (payload is! Map<String, dynamic>) return const MailBody(text: '');
  final plain = _findPart(payload, 'text/plain')?.trim();
  final html = _findPart(payload, 'text/html');
  final text = plain != null && plain.isNotEmpty
      ? plain
      : html != null
      ? htmlToText(html)
      : _unescapeHtml(json['snippet'] as String? ?? '');
  return MailBody(text: text, html: html);
}

/// HTML에서 태그를 걷어 내고 읽을 수 있는 글만 남긴다.
String htmlToText(String html) {
  var text = html
      .replaceAll(
        RegExp(
          r'<(style|script|head)[^>]*>.*?</\1>',
          caseSensitive: false,
          dotAll: true,
        ),
        '',
      )
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(
        RegExp(r'</(p|div|tr|li|h[1-6])>', caseSensitive: false),
        '\n',
      )
      .replaceAll(RegExp(r'<[^>]+>', dotAll: true), '');
  text = _unescapeHtml(text);
  return text
      .split('\n')
      .map((line) => line.replaceAll(RegExp(r'[ \t\u00a0]+'), ' ').trim())
      .join('\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}

Set<String> _labels(Map<String, dynamic> json) => {
  ...(json['labelIds'] as List? ?? const []).cast<String>(),
};

/// 헤더 이름을 소문자로 바꾼 맵. 같은 이름이 여럿이면 첫 값을 쓴다.
Map<String, String> _headers(Map<String, dynamic> json) {
  final result = <String, String>{};
  final payload = json['payload'];
  if (payload is! Map) return result;
  for (final header in payload['headers'] as List? ?? const []) {
    if (header is Map) {
      result.putIfAbsent(
        (header['name'] as String).toLowerCase(),
        () => header['value'] as String? ?? '',
      );
    }
  }
  return result;
}

MailCategory _category(Set<String> labels) {
  if (labels.contains('CATEGORY_PROMOTIONS')) return MailCategory.promotions;
  if (labels.contains('CATEGORY_SOCIAL')) return MailCategory.social;
  if (labels.contains('CATEGORY_UPDATES') ||
      labels.contains('CATEGORY_FORUMS')) {
    return MailCategory.updates;
  }
  return MailCategory.primary;
}

String? _findPart(Map<String, dynamic> part, String mimeType) {
  if (part['mimeType'] == mimeType) {
    final body = part['body'];
    final data = body is Map ? body['data'] as String? : null;
    if (data != null && data.isNotEmpty) {
      return utf8.decode(
        base64Url.decode(base64Url.normalize(data)),
        allowMalformed: true,
      );
    }
  }
  for (final child in part['parts'] as List? ?? const []) {
    if (child is Map<String, dynamic>) {
      final found = _findPart(child, mimeType);
      if (found != null) return found;
    }
  }
  return null;
}

const _entities = {
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'nbsp': ' ',
};

String _unescapeHtml(String text) {
  return text.replaceAllMapped(RegExp(r'&(#x?[0-9a-fA-F]+|[a-zA-Z]+);'), (
    match,
  ) {
    final body = match.group(1)!;
    if (body.startsWith('#')) {
      final hex = body.startsWith('#x') || body.startsWith('#X');
      final code = int.tryParse(
        body.substring(hex ? 2 : 1),
        radix: hex ? 16 : 10,
      );
      if (code == null || code <= 0 || code > 0x10ffff) return match.group(0)!;
      return String.fromCharCode(code);
    }
    return _entities[body.toLowerCase()] ?? match.group(0)!;
  });
}
