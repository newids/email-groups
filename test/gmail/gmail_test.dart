import 'dart:convert';

import 'package:drift/native.dart';
import 'package:email_groups/data/database.dart';
import 'package:email_groups/data/gmail/gmail_api.dart';
import 'package:email_groups/data/gmail/gmail_parsing.dart';
import 'package:email_groups/data/gmail/gmail_source.dart';
import 'package:email_groups/data/mail_repository.dart';
import 'package:email_groups/data/mail_source.dart';
import 'package:email_groups/domain/mail_message.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

http.Response _error(int status, String reason) => _json({
  'error': {
    'code': status,
    'message': reason,
    'errors': [
      {'reason': reason},
    ],
  },
}, status);

Map<String, dynamic> _metadata(
  String id, {
  String from = '"김서연" <Seoyeon@Mail.example>',
  String subject = '제목',
  List<String> labels = const ['INBOX', 'UNREAD'],
  int internalDate = 1797814800000,
  String contentType = 'text/plain',
}) => {
  'id': id,
  'threadId': 't-$id',
  'labelIds': labels,
  'snippet': 'A &amp; B &#39;인용&#39;',
  'internalDate': '$internalDate',
  'payload': {
    'headers': [
      {'name': 'From', 'value': from},
      {'name': 'Subject', 'value': subject},
      {'name': 'Content-Type', 'value': contentType},
    ],
  },
};

/// 요청 경로별로 응답을 정해 두는 가짜 Gmail 서버.
class _FakeGmail {
  final Map<String, Map<String, dynamic>> messages = {};
  final List<http.Request> requests = [];
  http.Response Function(http.Request request)? history;
  List<List<String>> listPages = [];
  String historyId = '1000';

  late final client = MockClient((request) async {
    requests.add(request);
    final path = request.url.path.replaceFirst('/gmail/v1/users/me', '');
    if (path == '/profile') {
      return _json({'emailAddress': 'me@mail.example', 'historyId': historyId});
    }
    if (path == '/messages' && request.method == 'GET') {
      final token = request.url.queryParameters['pageToken'];
      final index = token == null ? 0 : int.parse(token);
      return _json({
        'messages': [
          for (final id in listPages[index]) {'id': id, 'threadId': 't-$id'},
        ],
        if (index + 1 < listPages.length) 'nextPageToken': '${index + 1}',
      });
    }
    if (path == '/messages/batchModify') return http.Response('', 204);
    if (path.startsWith('/messages/')) {
      final message = messages[path.substring('/messages/'.length)];
      return message == null ? _error(404, 'notFound') : _json(message);
    }
    if (path == '/history') return history!(request);
    return _error(400, 'unexpected');
  });

  GmailApi api() => GmailApi(
    client: client,
    accessToken: ({bool forceRefresh = false}) async => 'token',
    delay: (_) async {},
  );
}

void main() {
  group('응답 해석', () {
    test('From 헤더', () {
      expect(parseFromHeader('"김서연" <Seoyeon@Mail.example>'), (
        name: '김서연',
        email: 'seoyeon@mail.example',
      ));
      expect(parseFromHeader('Alex Morgan <alex@partner.example>'), (
        name: 'Alex Morgan',
        email: 'alex@partner.example',
      ));
      expect(parseFromHeader('<only@mail.example>'), (
        name: 'only@mail.example',
        email: 'only@mail.example',
      ));
      expect(parseFromHeader('Plain@Mail.example'), (
        name: 'Plain@Mail.example',
        email: 'plain@mail.example',
      ));
    });

    test('메타데이터', () {
      final message = parseMessageMetadata(
        _metadata(
          'm1',
          labels: ['INBOX', 'UNREAD', 'CATEGORY_PROMOTIONS'],
          contentType: 'multipart/mixed; boundary="x"',
        ),
      );
      expect(message.id, 'm1');
      expect(message.senderEmail, 'seoyeon@mail.example');
      expect(message.senderName, '김서연');
      expect(message.snippet, "A & B '인용'");
      expect(
        message.receivedAt,
        DateTime.fromMillisecondsSinceEpoch(1797814800000),
      );
      expect(message.isUnread, isTrue);
      expect(message.inInbox, isTrue);
      expect(message.hasAttachment, isTrue);
      expect(message.category, MailCategory.promotions);

      final trashed = parseMessageMetadata(
        _metadata('m2', labels: ['INBOX', 'TRASH'], subject: ''),
      );
      expect(trashed.inInbox, isFalse);
      expect(trashed.isUnread, isFalse);
      expect(trashed.subject, '(제목 없음)');
    });

    test('본문은 text/plain을 우선하고 없으면 HTML에서 글만 꺼낸다', () {
      String encode(String text) =>
          base64Url.encode(utf8.encode(text)).replaceAll('=', '');
      final html = {
        'mimeType': 'text/html',
        'body': {
          'data': encode(
            '<html><head><style>p{color:red}</style></head>'
            '<body><p>첫 줄 &amp; 둘째</p><div>다음<br>줄</div></body></html>',
          ),
        },
      };
      final both = extractBody({
        'payload': {
          'mimeType': 'multipart/alternative',
          'parts': [
            {
              'mimeType': 'text/plain',
              'body': {'data': encode('안녕하세요\n본문입니다\n')},
            },
            html,
          ],
        },
      });
      expect(both.text, '안녕하세요\n본문입니다');
      expect(both.html, contains('<p>첫 줄'));

      final htmlOnly = extractBody({'payload': html});
      expect(htmlOnly.text, '첫 줄 & 둘째\n다음\n줄');
      expect(htmlOnly.html, isNotNull);
    });
  });

  group('API 호출', () {
    test('할당량 초과와 서버 오류는 기다렸다가 다시 시도한다', () async {
      var calls = 0;
      final delays = <Duration>[];
      final api = GmailApi(
        client: MockClient((request) async {
          calls++;
          if (calls == 1) return _error(429, 'rateLimitExceeded');
          if (calls == 2) return _error(403, 'userRateLimitExceeded');
          if (calls == 3) return _error(503, 'backendError');
          return _json({'historyId': '7'});
        }),
        accessToken: ({bool forceRefresh = false}) async => 'token',
        delay: (d) async => delays.add(d),
      );
      expect((await api.getProfile())['historyId'], '7');
      expect(calls, 4);
      expect(delays, hasLength(3));
      expect(delays[1], greaterThan(delays[0]));
    });

    test('401이면 토큰을 새로 받아 한 번 더 시도하고, 또 401이면 로그인을 요구한다', () async {
      final tokens = <bool>[];
      var valid = 'new';
      final api = GmailApi(
        client: MockClient(
          (request) async => request.headers['Authorization'] == 'Bearer $valid'
              ? _json({'ok': true})
              : _error(401, 'authError'),
        ),
        accessToken: ({bool forceRefresh = false}) async {
          tokens.add(forceRefresh);
          return forceRefresh ? 'new' : 'old';
        },
      );
      expect(await api.getProfile(), {'ok': true});
      expect(tokens, [false, true]);

      valid = 'none';
      await expectLater(
        api.getProfile(),
        throwsA(isA<AuthRequiredException>()),
      );
    });

    test('다시 시도할 수 없는 오류는 바로 던진다', () async {
      final api = GmailApi(
        client: MockClient((_) async => _error(400, 'invalidArgument')),
        accessToken: ({bool forceRefresh = false}) async => 'token',
      );
      await expectLater(
        api.getProfile(),
        throwsA(
          isA<GmailApiException>().having((e) => e.statusCode, 'status', 400),
        ),
      );
    });
  });

  group('Gmail 메일 소스', () {
    late AppDatabase db;
    late _FakeGmail gmail;
    late MailRepository repository;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      gmail = _FakeGmail();
      repository = MailRepository(
        db: db,
        source: GmailSource(api: gmail.api(), email: 'me@mail.example'),
      );
    });
    tearDown(() => db.close());

    test('첫 동기화 뒤 증분 동기화', () async {
      gmail.messages.addAll({
        'a': _metadata('a', internalDate: 3000),
        'b': _metadata('b', internalDate: 2000, labels: ['INBOX']),
        'c': _metadata('c', internalDate: 1000),
        'draft': _metadata('draft', labels: ['INBOX', 'DRAFT']),
      });
      gmail.listPages = [
        ['a', 'b'],
        ['c', 'draft', 'gone'],
      ];

      await repository.sync();
      expect(repository.status.value.error, isNull);

      final list = gmail.requests.firstWhere(
        (r) => r.url.path.endsWith('/messages'),
      );
      expect(list.url.queryParameters['labelIds'], 'INBOX');
      expect(list.url.queryParameters['q'], startsWith('after:'));
      expect(list.headers['Authorization'], 'Bearer token');

      var stored = await db.select(db.messages).get();
      expect(stored.map((m) => m.id).toSet(), {'a', 'b', 'c'});
      expect(stored.first.accountId, 'gmail:me@mail.example');
      expect(await db.syncCursor('gmail:me@mail.example'), '1000');

      // b는 보관되고, c는 지워지고, a는 읽음 처리되고, d가 새로 왔다.
      gmail.messages['a'] = _metadata(
        'a',
        internalDate: 3000,
        labels: ['INBOX'],
      );
      gmail.messages['b'] = _metadata('b', internalDate: 2000, labels: []);
      gmail.messages.remove('c');
      gmail.messages['d'] = _metadata('d', internalDate: 4000);
      gmail.history = (request) {
        expect(request.url.queryParameters['startHistoryId'], '1000');
        return _json({
          'history': [
            {
              'messagesAdded': [
                {
                  'message': {'id': 'd'},
                },
              ],
            },
            {
              'labelsRemoved': [
                {
                  'message': {'id': 'a'},
                },
                {
                  'message': {'id': 'b'},
                },
              ],
            },
            {
              'messagesDeleted': [
                {
                  'message': {'id': 'c'},
                },
              ],
            },
          ],
          'historyId': '1005',
        });
      };

      await repository.sync();
      expect(repository.status.value.error, isNull);

      stored = await db.select(db.messages).get();
      final byId = {for (final m in stored) m.id: m};
      expect(byId.keys.toSet(), {'a', 'b', 'd'});
      expect(byId['a']!.isUnread, isFalse);
      expect(byId['b']!.inInbox, isFalse);
      expect(byId['d']!.inInbox, isTrue);
      expect(await db.syncCursor('gmail:me@mail.example'), '1005');
    });

    test('기록이 만료되면 처음부터 다시 받는다', () async {
      gmail.messages['a'] = _metadata('a');
      gmail.listPages = [
        ['a'],
      ];
      await repository.sync();

      gmail.messages
        ..clear()
        ..['z'] = _metadata('z');
      gmail.listPages = [
        ['z'],
      ];
      gmail.historyId = '2000';
      gmail.history = (_) => _error(404, 'notFound');

      await repository.sync();
      expect(repository.status.value.error, isNull);
      final stored = await db.select(db.messages).get();
      expect(stored.map((m) => m.id), ['z']);
      expect(await db.syncCursor('gmail:me@mail.example'), '2000');
    });

    test('동기화 실패는 상태에 남는다', () async {
      gmail.listPages = [
        ['a'],
      ];
      gmail.messages['a'] = _metadata('a');
      final failing = MailRepository(
        db: db,
        source: GmailSource(
          api: GmailApi(
            client: MockClient((_) async => _error(400, 'invalidArgument')),
            accessToken: ({bool forceRefresh = false}) async => 'token',
          ),
          email: 'me@mail.example',
        ),
      );
      await failing.sync();
      expect(failing.status.value.syncing, isFalse);
      expect(failing.status.value.error, isA<GmailApiException>());
    });

    test('묶음 동작은 1,000통씩 나눠 보낸다', () async {
      final source = repository.source;
      final ids = [for (var i = 0; i < 1500; i++) 'm$i'];
      await source.applyAction(ids, MailAction.archive);
      await source.undoAction(['m1'], MailAction.trash);

      final bodies = [
        for (final r in gmail.requests)
          if (r.url.path.endsWith('/batchModify'))
            jsonDecode(r.body) as Map<String, dynamic>,
      ];
      expect(bodies, hasLength(3));
      expect((bodies[0]['ids'] as List).length, 1000);
      expect((bodies[1]['ids'] as List).length, 500);
      expect(bodies[0]['removeLabelIds'], ['INBOX']);
      expect(bodies[2], {
        'ids': ['m1'],
        'addLabelIds': ['INBOX'],
        'removeLabelIds': ['TRASH'],
      });
    });
  });
}
