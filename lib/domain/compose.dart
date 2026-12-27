import 'dart:convert';
import 'dart:math';

import 'labels.dart';

/// 이름과 메일 주소.
class MailAddress {
  const MailAddress(this.email, [this.name = '']);

  final String email;
  final String name;

  @override
  String toString() => name.isEmpty || name == email ? email : '$name <$email>';

  @override
  bool operator ==(Object other) =>
      other is MailAddress && other.email.toLowerCase() == email.toLowerCase();

  @override
  int get hashCode => email.toLowerCase().hashCode;
}

final _emailPattern = RegExp(r'^[^\s@<>,;:"\\]+@[^\s@<>,;:"\\]+$');

bool isValidEmail(String value) => _emailPattern.hasMatch(value);

/// 쉼표로 이어 적은 주소 목록을 나눈다. 따옴표 안의 쉼표는 이름의 일부로 본다.
/// 주소 형식이 아닌 항목이 있으면 [FormatException]을 던진다.
List<MailAddress> parseAddressList(String value) {
  final parts = <String>[];
  final buffer = StringBuffer();
  var quoted = false;
  for (var i = 0; i < value.length; i++) {
    final char = value[i];
    if (char == '"' && (i == 0 || value[i - 1] != r'\')) quoted = !quoted;
    if (!quoted && (char == ',' || char == ';')) {
      parts.add(buffer.toString());
      buffer.clear();
    } else {
      buffer.write(char);
    }
  }
  parts.add(buffer.toString());

  final result = <MailAddress>[];
  for (final part in parts) {
    final text = part.trim();
    if (text.isEmpty) continue;
    final open = text.lastIndexOf('<');
    final close = text.lastIndexOf('>');
    final hasName = open >= 0 && close > open;
    final email = (hasName ? text.substring(open + 1, close) : text).trim();
    if (!isValidEmail(email)) throw FormatException('메일 주소가 아닙니다: $text');
    var name = hasName ? text.substring(0, open).trim() : '';
    if (name.length >= 2 && name.startsWith('"') && name.endsWith('"')) {
      name = name.substring(1, name.length - 1).replaceAll(r'\"', '"');
    }
    final address = MailAddress(email, name);
    if (!result.contains(address)) result.add(address);
  }
  return result;
}

/// 답장을 이어 붙이는 데 필요한 원본 메일의 머리글.
class MailHeaders {
  const MailHeaders({
    this.messageId,
    this.references = const [],
    this.replyTo = const [],
    this.to = const [],
    this.cc = const [],
  });

  final String? messageId;
  final List<String> references;
  final List<MailAddress> replyTo;
  final List<MailAddress> to;
  final List<MailAddress> cc;
}

/// 보낼 메일. 본문은 글만 다룬다.
class OutgoingMail {
  const OutgoingMail({
    this.to = const [],
    this.cc = const [],
    this.subject = '',
    this.text = '',
    this.inReplyTo,
    this.references = const [],
    this.threadId,
  });

  final List<MailAddress> to;
  final List<MailAddress> cc;
  final String subject;
  final String text;
  final String? inReplyTo;
  final List<String> references;

  /// 답장할 대화의 id. 메일 서비스가 대화를 묶는 데 쓴다.
  final String? threadId;

  List<MailAddress> get recipients => {...to, ...cc}.toList();
}

/// 답장·전달의 바탕이 되는 원본 메일.
class QuotedMail {
  const QuotedMail({
    required this.from,
    required this.subject,
    required this.text,
    required this.at,
    required this.headers,
    this.threadId,
  });

  final MailAddress from;
  final String subject;
  final String text;
  final DateTime at;
  final MailHeaders headers;
  final String? threadId;
}

String _prefixed(String prefix, RegExp existing, String subject) =>
    existing.hasMatch(subject) ? subject : '$prefix$subject';

String _fullDate(DateTime at) =>
    '${at.year}년 ${at.month}월 ${at.day}일 ${timeLabel(at)}';

/// 답장 초안. [all]이면 원본의 다른 수신자도 참조에 넣는다.
OutgoingMail replyDraft(
  QuotedMail original, {
  required String self,
  bool all = false,
}) {
  final me = MailAddress(self);
  final headers = original.headers;
  final to = headers.replyTo.isNotEmpty ? headers.replyTo : [original.from];
  final cc = !all
      ? const <MailAddress>[]
      : [
          for (final address in {...headers.to, ...headers.cc})
            if (address != me && !to.contains(address)) address,
        ];
  final quoted = original.text
      .trimRight()
      .split('\n')
      .map((line) => line.startsWith('>') ? '>$line' : '> $line')
      .join('\n');
  return OutgoingMail(
    to: to,
    cc: cc,
    subject: _prefixed(
      'Re: ',
      RegExp(r'^\s*re\s*:', caseSensitive: false),
      original.subject,
    ),
    text: '\n\n${_fullDate(original.at)}, ${original.from} 작성:\n$quoted\n',
    inReplyTo: headers.messageId,
    references: [...headers.references, ?headers.messageId],
    threadId: original.threadId,
  );
}

/// 전달 초안. 첨부 파일은 넣지 않는다.
OutgoingMail forwardDraft(QuotedMail original) {
  final headers = original.headers;
  return OutgoingMail(
    subject: _prefixed(
      'Fwd: ',
      RegExp(r'^\s*(fwd?|fw)\s*:', caseSensitive: false),
      original.subject,
    ),
    text: [
      '',
      '',
      '---------- 전달한 메일 ----------',
      '보낸 사람: ${original.from}',
      '날짜: ${_fullDate(original.at)}',
      '제목: ${original.subject}',
      if (headers.to.isNotEmpty) '받는 사람: ${headers.to.join(', ')}',
      if (headers.cc.isNotEmpty) '참조: ${headers.cc.join(', ')}',
      '',
      original.text.trimRight(),
      '',
    ].join('\n'),
  );
}

/// 머리글 값에 줄바꿈이 들어가 다른 머리글을 만들지 못하게 한다.
String _singleLine(String value) =>
    value.replaceAll(RegExp(r'[\x00-\x1f\x7f]+'), ' ').trim();

bool _isAscii(String value) => value.codeUnits.every((c) => c < 128);

/// ASCII가 아닌 글자가 있으면 RFC 2047 형식으로 바꾼다.
String _encodeText(String value) {
  final text = _singleLine(value);
  if (_isAscii(text)) return text;
  final words = <String>[];
  var chunk = <int>[];
  for (final rune in text.runes) {
    final bytes = utf8.encode(String.fromCharCode(rune));
    // 한 단어가 75자를 넘지 않게 글자 경계에서 나눈다.
    if (chunk.length + bytes.length > 42) {
      words.add('=?UTF-8?B?${base64.encode(chunk)}?=');
      chunk = <int>[];
    }
    chunk.addAll(bytes);
  }
  if (chunk.isNotEmpty) words.add('=?UTF-8?B?${base64.encode(chunk)}?=');
  return words.join('\r\n ');
}

String _encodeAddress(MailAddress address) {
  if (!isValidEmail(address.email)) {
    throw FormatException('메일 주소가 아닙니다: ${address.email}');
  }
  final name = _singleLine(address.name);
  if (name.isEmpty || name == address.email) return address.email;
  if (!_isAscii(name)) return '${_encodeText(name)} <${address.email}>';
  final escaped = name.replaceAllMapped(RegExp(r'["\\]'), (m) => '\\${m[0]}');
  return '"$escaped" <${address.email}>';
}

String _encodeDate(DateTime at) {
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  String two(int n) => '$n'.padLeft(2, '0');
  final utc = at.toUtc();
  return '${days[utc.weekday - 1]}, ${utc.day} ${months[utc.month - 1]} '
      '${utc.year} ${two(utc.hour)}:${two(utc.minute)}:${two(utc.second)} +0000';
}

String _encodeBody(String text) {
  final bytes = utf8.encode(
    text.replaceAll('\r\n', '\n').replaceAll('\n', '\r\n'),
  );
  final encoded = base64.encode(bytes);
  final lines = <String>[
    for (var i = 0; i < encoded.length; i += 76)
      encoded.substring(i, min(i + 76, encoded.length)),
  ];
  return lines.join('\r\n');
}

String _newMessageId(String email) {
  final random = Random.secure();
  final id = [
    for (var i = 0; i < 16; i++)
      random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
  return '<$id@${email.substring(email.lastIndexOf('@') + 1)}>';
}

/// 메일을 RFC 5322 형식의 글로 만든다. 결과는 ASCII만 쓴다.
String buildMime(
  OutgoingMail mail, {
  required MailAddress from,
  required DateTime date,
  String? html,
}) {
  final headers = <String>[
    'From: ${_encodeAddress(from)}',
    if (mail.to.isNotEmpty) 'To: ${mail.to.map(_encodeAddress).join(',\r\n ')}',
    if (mail.cc.isNotEmpty) 'Cc: ${mail.cc.map(_encodeAddress).join(',\r\n ')}',
    'Subject: ${_encodeText(mail.subject)}',
    'Date: ${_encodeDate(date)}',
    'Message-ID: ${_newMessageId(from.email)}',
    if (mail.inReplyTo case final id?) 'In-Reply-To: ${_singleLine(id)}',
    if (mail.references.isNotEmpty)
      'References: ${mail.references.map(_singleLine).join('\r\n ')}',
    'MIME-Version: 1.0',
  ];
  String part(String type, String content) =>
      'Content-Type: $type; charset=utf-8\r\n'
      'Content-Transfer-Encoding: base64\r\n\r\n${_encodeBody(content)}\r\n';
  if (html == null) {
    return '${headers.join('\r\n')}\r\n${part('text/plain', mail.text)}';
  }
  const boundary = 'email-groups-alternative';
  return '${headers.join('\r\n')}\r\n'
      'Content-Type: multipart/alternative; boundary="$boundary"\r\n\r\n'
      '--$boundary\r\n${part('text/plain', mail.text)}'
      '--$boundary\r\n${part('text/html', html)}'
      '--$boundary--\r\n';
}
