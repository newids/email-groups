import 'dart:convert';
import 'dart:io';

import 'package:email_groups/data/one_time_page.dart';
import 'package:email_groups/domain/compose.dart';
import 'package:email_groups/domain/message_export.dart';
import 'package:enough_mail/mime.dart' show MimeMessage;
import 'package:flutter_test/flutter_test.dart';

QuotedMail _original({List<MailAddress> replyTo = const []}) => QuotedMail(
  from: const MailAddress('kim@corp.example', '김하늘'),
  subject: '회의 안내',
  text: '첫 줄\n> 이전 인용',
  at: DateTime(2026, 12, 21, 14, 5),
  threadId: 't1',
  headers: MailHeaders(
    messageId: '<2@corp.example>',
    references: const ['<1@corp.example>'],
    replyTo: replyTo,
    to: const [
      MailAddress('Me@mail.example'),
      MailAddress('lee@corp.example', '이바다'),
    ],
    cc: const [
      MailAddress('park@corp.example'),
      MailAddress('kim@corp.example'),
    ],
  ),
);

void main() {
  test('주소 목록을 나누고 잘못된 주소를 거른다', () {
    final list = parseAddressList(
      '"Kim, Haneul" <a@x.example>, b@x.example; 이바다 <c@x.example>, a@x.example',
    );
    expect(list.map((a) => a.email), [
      'a@x.example',
      'b@x.example',
      'c@x.example',
    ]);
    expect(list.first.name, 'Kim, Haneul');
    expect(list.last.name, '이바다');
    expect(parseAddressList(' , '), isEmpty);
    expect(() => parseAddressList('a@x.example, 홍길동'), throwsFormatException);
  });

  test('답장은 원본 발신자에게, 전체 답장은 나를 뺀 모두에게 보낸다', () {
    final reply = replyDraft(_original(), self: 'me@mail.example');
    expect(reply.to.map((a) => a.email), ['kim@corp.example']);
    expect(reply.cc, isEmpty);
    expect(reply.subject, 'Re: 회의 안내');
    expect(reply.inReplyTo, '<2@corp.example>');
    expect(reply.references, ['<1@corp.example>', '<2@corp.example>']);
    expect(reply.threadId, 't1');
    expect(reply.text, contains('> 첫 줄\n>> 이전 인용'));

    final all = replyDraft(_original(), self: 'me@mail.example', all: true);
    expect(all.cc.map((a) => a.email), [
      'lee@corp.example',
      'park@corp.example',
    ]);

    final redirected = replyDraft(
      _original(replyTo: const [MailAddress('desk@corp.example')]),
      self: 'me@mail.example',
    );
    expect(redirected.to.single.email, 'desk@corp.example');
  });

  test('전달은 받는 사람을 비워 두고 원본 정보를 본문에 넣는다', () {
    final draft = forwardDraft(_original());
    expect(draft.to, isEmpty);
    expect(draft.subject, 'Fwd: 회의 안내');
    expect(draft.inReplyTo, isNull);
    expect(draft.threadId, isNull);
    expect(draft.text, contains('보낸 사람: 김하늘 <kim@corp.example>'));
    expect(draft.text, contains('첫 줄'));
  });

  test('만든 메일을 다시 읽으면 같은 내용이고 머리글을 끼워 넣을 수 없다', () {
    final longSubject = '긴 제목입니다 ' * 12;
    final mime = buildMime(
      OutgoingMail(
        to: const [MailAddress('lee@corp.example', '이바다')],
        subject: '$longSubject\r\nBcc: victim@x.example',
        text: '안녕하세요.\n.\n마지막 줄 😀',
        inReplyTo: '<2@corp.example>',
        references: const ['<1@corp.example>', '<2@corp.example>'],
      ),
      from: const MailAddress('me@mail.example', 'Me "M"'),
      date: DateTime.utc(2026, 12, 21, 5, 4, 3),
    );
    expect(mime.codeUnits.every((c) => c < 128), isTrue);
    expect(mime.split('\r\n').every((line) => line.length <= 78), isTrue);
    expect(mime, isNot(contains('\r\nBcc:')));
    expect(mime, contains('Date: Mon, 21 Dec 2026 05:04:03 +0000'));

    final parsed = MimeMessage.parseFromText(mime);
    expect(parsed.decodeSubject(), '$longSubject Bcc: victim@x.example');
    expect(parsed.to!.single.personalName, '이바다');
    expect(parsed.from!.single.email, 'me@mail.example');
    expect(
      parsed.decodeTextPlainPart()!.replaceAll('\r\n', '\n').trimRight(),
      '안녕하세요.\n.\n마지막 줄 😀',
    );
    expect(
      () => buildMime(
        const OutgoingMail(
          to: [MailAddress('a@b.example>\r\nBcc: c@d.example')],
        ),
        from: const MailAddress('me@mail.example'),
        date: DateTime.now(),
      ),
      throwsFormatException,
    );
  });

  test('출력용 문서에서 스크립트와 자동 이동을 지운다', () {
    final document = MessageDocument(
      subject: '<b>제목</b>',
      from: const MailAddress('a@x.example', '보낸이'),
      at: DateTime(2026, 12, 21, 9),
      text: '',
      html:
          '<html><head><style>p{color:red}</style>'
          '<meta http-equiv="refresh" content="0;url=https://evil.example">'
          '<base href="https://evil.example/"></head><body onload="x()">'
          '<script>alert(1)</script><p onclick="x()">본문</p>'
          '<a href="java\nscript:alert(1)">링크</a>'
          '<img src="https://track.example/a.png"></body></html>',
    );
    final html = document.toHtml(printNonce: 'NONCE');
    expect(html, contains('&lt;b&gt;제목&lt;'));
    expect(html, contains('p{color:red}'));
    expect(html, contains('본문'));
    expect(html, isNot(contains('alert(1)')));
    expect(html, isNot(contains('evil.example')));
    expect(html, isNot(contains('onclick')));
    expect(html, contains("img-src data:;"));
    expect('<script'.allMatches(html), hasLength(1));
    expect(document.toHtml(), isNot(contains('<script')));
    expect(document.toHtml(remoteImages: true), contains('data: https: http:'));
  });

  test('파일 이름에 쓸 수 없는 글자를 뺀다', () {
    final at = DateTime(2026, 1, 2);
    expect(
      exportFileName('Re: 견적/수정 "최종"?', at, ExportFormat.eml),
      '2026-01-02 Re 견적 수정 최종.eml',
    );
    expect(exportFileName('../..', at, ExportFormat.text), '2026-01-02 메일.txt');
    expect(
      exportFileName('가' * 200, at, ExportFormat.html).length,
      lessThan(80),
    );
  });

  test('출력용 주소는 맞는 경로로 한 번만 열린다', () async {
    final uri = await serveOnce('<p>내용</p>');
    final client = HttpClient();
    Future<(int, String)> get(Uri uri) async {
      final response = await (await client.getUrl(uri)).close();
      return (response.statusCode, await utf8.decodeStream(response));
    }

    expect((await get(uri.replace(path: '/favicon.ico'))).$1, 404);
    expect(await get(uri), (200, '<p>내용</p>'));
    client.close(force: true);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final second = HttpClient();
    await expectLater(second.getUrl(uri), throwsA(isA<SocketException>()));
    second.close();
  });
}
