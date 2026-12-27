// 실제 IMAP/SMTP 서버로 확인하는 시험. 서버 주소를 환경 변수로 줄 때만 돈다.
//
//   MAIL_TEST_IMAP_PORT=11143 MAIL_TEST_SMTP_PORT=11025 \
//     flutter test test/imap_live_test.dart
//
// 127.0.0.1에서 비밀번호 `secret`으로 아무 아이디나 받는 시험용 서버가 필요하다.
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:email_groups/accounts/mail_account.dart';
import 'package:email_groups/data/database.dart';
import 'package:email_groups/data/imap/imap_connection.dart';
import 'package:email_groups/data/imap/imap_source.dart';
import 'package:email_groups/data/mail_repository.dart';
import 'package:email_groups/data/mail_source.dart';
import 'package:email_groups/domain/compose.dart';
import 'package:email_groups/domain/mail_message.dart';
import 'package:enough_mail/imap.dart' show ImapClient, MessageSequence;
import 'package:flutter_test/flutter_test.dart';

final _imapPort = int.tryParse(
  Platform.environment['MAIL_TEST_IMAP_PORT'] ?? '',
);
final _smtpPort = int.tryParse(
  Platform.environment['MAIL_TEST_SMTP_PORT'] ?? '',
);

MessageSequence _seq(int uid) => MessageSequence.fromIds([uid], isUid: true);

void main() {
  if (_imapPort == null || _smtpPort == null) {
    test('실제 메일 서버 시험', () {}, skip: 'MAIL_TEST_IMAP_PORT가 없어 건너뜀');
    return;
  }

  late AppDatabase db;
  late ImapSource source;
  late MailRepository repository;
  late MailAccount account;
  var user = 0;

  Future<ImapClient> raw() =>
      openImap(account.imap!, account.email, MailCredential.password('secret'));

  Future<void> deliver(String mime, {DateTime? at, List<String>? flags}) async {
    final client = await raw();
    await client.appendMessageText(
      mime,
      targetMailboxPath: 'INBOX',
      internalDate: at,
      flags: flags,
    );
    await client.disconnect();
  }

  Future<List<Message>> inbox() => repository.messagesBetween(
    DateTime.now().subtract(const Duration(days: 90)),
    DateTime.now().add(const Duration(days: 1)),
  );

  setUp(() {
    user++;
    final email = 'u${DateTime.now().microsecondsSinceEpoch}$user@mail.example';
    account = MailAccount(
      id: 'imap:$email',
      kind: AccountKind.imap,
      providerId: 'custom',
      email: email,
      imap: ServerConfig('127.0.0.1', _imapPort!, ConnectionSecurity.none),
      smtp: ServerConfig('127.0.0.1', _smtpPort!, ConnectionSecurity.none),
    );
    db = AppDatabase(NativeDatabase.memory());
    source = ImapSource(
      account: account,
      credential: MailCredential.password('secret'),
      pageSize: 2,
    );
    repository = MailRepository(db: db, source: source);
  });

  tearDown(() async {
    await source.close();
    await db.close();
  });

  String mail(int n) => buildMime(
    OutgoingMail(
      to: [MailAddress(account.email)],
      subject: '회의 안내 $n',
      text: '안녕하세요. $n번째 메일입니다.',
    ),
    from: MailAddress('sender$n@corp.example', '보낸이 $n'),
    date: DateTime.now(),
  );

  test('목록, 본문, 원문, 머리글을 받는다', () async {
    final at = DateTime.now().subtract(const Duration(days: 2));
    for (var i = 0; i < 5; i++) {
      await deliver(mail(i), at: at, flags: i == 0 ? [r'\Seen'] : null);
    }
    // 한국 메일에 많은 EUC-KR 본문과 첨부 파일.
    final eucKr = base64.encode([0xBE, 0xC8, 0xB3, 0xE7]); // 안녕
    await deliver(
      'From: =?EUC-KR?B?$eucKr?= <kr@corp.example>\r\n'
      'To: ${account.email}\r\n'
      'Subject: =?EUC-KR?B?$eucKr?=\r\n'
      'Message-ID: <kr1@corp.example>\r\n'
      'References: <root@corp.example>\r\n'
      'MIME-Version: 1.0\r\n'
      'Content-Type: multipart/mixed; boundary="b"\r\n\r\n'
      '--b\r\nContent-Type: text/html; charset=euc-kr\r\n'
      'Content-Transfer-Encoding: base64\r\n\r\n'
      '${base64.encode([...ascii.encode('<p>'), 0xBE, 0xC8, 0xB3, 0xE7, ...ascii.encode('</p>')])}\r\n'
      '--b\r\nContent-Type: application/pdf; name="a.pdf"\r\n'
      'Content-Disposition: attachment; filename="a.pdf"\r\n'
      'Content-Transfer-Encoding: base64\r\n\r\n${'A' * 60}\r\n--b--\r\n',
    );

    await repository.syncInitial();
    final messages = await inbox();
    expect(messages, hasLength(6));
    final first = messages.firstWhere((m) => m.subject == '회의 안내 0');
    expect(first.senderName, '보낸이 0');
    expect(first.senderEmail, 'sender0@corp.example');
    expect(first.snippet, '안녕하세요. 0번째 메일입니다.');
    expect(first.isUnread, isFalse);
    expect(
      DateTime.fromMillisecondsSinceEpoch(first.receivedAt)
          .difference(at)
          .inSeconds
          .abs(),
      lessThan(2),
    );

    final korean = messages.firstWhere(
      (m) => m.senderEmail == 'kr@corp.example',
    );
    expect(korean.subject, '안녕');
    expect(korean.senderName, '안녕');
    expect(korean.snippet, '안녕');
    expect(korean.hasAttachment, isTrue);
    expect(first.hasAttachment, isFalse);
    final body = await source.fetchBody(korean.id);
    expect(body.text, '안녕');
    expect(body.html, contains('<p>안녕</p>'));
    final headers = await source.fetchHeaders(korean.id);
    expect(headers.messageId, '<kr1@corp.example>');
    expect(headers.references, ['<root@corp.example>']);
    expect(headers.to.single.email, account.email);
    final eml = await source.fetchRaw(korean.id);
    expect(latin1.decode(eml), startsWith('From: =?EUC-KR?B?'));
    expect(latin1.decode(eml).trimRight(), endsWith('--b--'));
  });

  test('새 메일, 다른 곳에서 읽은 메일, 지운 메일을 반영한다', () async {
    for (var i = 0; i < 3; i++) {
      await deliver(mail(i));
    }
    await repository.syncInitial();
    final client = await raw();
    await client.selectMailboxByPath('INBOX');
    final all = await client.uidSearchMessages(searchCriteria: 'ALL');
    final uids = all.matchingSequence!.toList();
    await client.uidStore(_seq(uids[0]), [r'\Seen']);
    await client.uidStore(_seq(uids[1]), [r'\Deleted']);
    await client.expunge();
    await client.disconnect();
    await deliver(mail(9));

    await repository.sync();
    final messages = await inbox();
    expect(messages.map((m) => m.subject).toSet(), {
      '회의 안내 0',
      '회의 안내 2',
      '회의 안내 9',
    });
    expect(
      messages.firstWhere((m) => m.subject == '회의 안내 0').isUnread,
      isFalse,
    );
  });

  test('읽음, 안 읽음, 보관, 삭제와 실행 취소가 서버에 반영된다', () async {
    for (var i = 0; i < 3; i++) {
      await deliver(mail(i));
    }
    await repository.syncInitial();
    final messages = await inbox();

    final read = await repository.applyAction(messages, MailAction.markRead);
    await repository.sync();
    expect((await inbox()).every((m) => !m.isUnread), isTrue);
    await repository.undoAction(read!);
    await repository.sync();
    expect((await inbox()).every((m) => m.isUnread), isTrue);

    for (final action in [MailAction.archive, MailAction.trash]) {
      final applied = await repository.applyAction(
        messages.take(2).toList(),
        action,
      );
      await repository.sync();
      expect(await inbox(), hasLength(1), reason: action.name);
      await repository.undoAction(applied!);
      // 되돌린 메일은 번호가 바뀌어도 바로 다룰 수 있다.
      expect((await source.fetchBody(messages.first.id)).text, isNotEmpty);
      await repository.sync();
      final restored = await inbox();
      expect(
        restored.map((m) => m.subject).toSet(),
        hasLength(3),
        reason: action.name,
      );
      expect(restored, hasLength(3), reason: action.name);
      messages
        ..clear()
        ..addAll(restored);
    }
  });

  test('답장을 보내고 보낸편지함에 사본을 남긴다', () async {
    await deliver(mail(1));
    await repository.syncInitial();
    final quoted = await repository.loadForQuote((await inbox()).single);
    final draft = replyDraft(quoted, self: account.email);
    expect(draft.to.single.email, 'sender1@corp.example');
    await source.send(draft);

    final client = await raw();
    final box = await client.selectMailboxByPath('보낸편지함');
    expect(box.messagesExists, 1);
    final sent = await client.fetchMessage(1, 'BODY.PEEK[]');
    final message = sent.messages.single;
    expect(message.decodeSubject(), 'Re: 회의 안내 1');
    expect(message.decodeTextPlainPart(), contains('> 안녕하세요. 1번째 메일입니다.'));
    expect(message.getHeaderValue('in-reply-to'), quoted.headers.messageId);
    await client.disconnect();
  });

  test('비밀번호가 틀리거나 서버가 없으면 구분되는 오류를 낸다', () async {
    await expectLater(
      verifyImapAccount(account, MailCredential.password('wrong')),
      throwsA(isA<AuthRequiredException>()),
    );
    final verified = await verifyImapAccount(
      account,
      MailCredential.password('secret'),
    );
    expect(verified.imapUser, account.email);
    await expectLater(
      openImap(
        const ServerConfig('127.0.0.1', 1),
        'a',
        MailCredential.password('b'),
      ),
      throwsA(isA<MailConnectionException>()),
    );
    // 암호화되지 않는 서버에 TLS로는 연결하지 않는다.
    await expectLater(
      openImap(
        ServerConfig('127.0.0.1', _imapPort!, ConnectionSecurity.startTls),
        account.email,
        MailCredential.password('secret'),
      ),
      throwsA(isA<MailConnectionException>()),
    );
  });

  test('서버가 연결을 끊어도 다시 연결해 이어서 쓴다', () async {
    await deliver(mail(1));
    await repository.syncInitial();
    await Process.run('doveadm', [
      '-c',
      Platform.environment['MAIL_TEST_DOVECOT_CONF'] ?? '',
      'kick',
      account.email,
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await deliver(mail(2));
    await repository.sync();
    expect(await inbox(), hasLength(2));
  });
}
