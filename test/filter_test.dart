import 'package:drift/native.dart';
import 'package:email_groups/data/database.dart';
import 'package:email_groups/data/fake_mail_source.dart';
import 'package:email_groups/data/mail_repository.dart';
import 'package:email_groups/data/mail_source.dart';
import 'package:email_groups/domain/mail_message.dart';
import 'package:flutter_test/flutter_test.dart';

class _ListSource extends FakeMailSource {
  _ListSource(this.items);

  final List<MailMessage> items;
  int bodyFetches = 0;

  @override
  Future<MailPage> listMessages({
    required DateTime since,
    String? pageToken,
  }) async => MailPage(messages: items, cursor: 'c1');

  @override
  Future<MailBody> fetchBody(String messageId) async {
    bodyFetches++;
    return MailBody(text: '본문 $messageId', html: '<p>본문 $messageId</p>');
  }
}

MailMessage _mail(
  String id,
  String email,
  String name, {
  String subject = '제목',
  int daysAgo = 0,
  bool unread = false,
  bool attachment = false,
  MailCategory category = MailCategory.primary,
}) => MailMessage(
  id: id,
  threadId: id,
  senderEmail: email,
  senderName: name,
  subject: subject,
  snippet: '',
  receivedAt: DateTime.now().subtract(Duration(days: daysAgo, minutes: 5)),
  isUnread: unread,
  inInbox: true,
  hasAttachment: attachment,
  category: category,
);

void main() {
  late AppDatabase db;
  late _ListSource source;
  late MailRepository repository;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    source = _ListSource([
      _mail('1', 'kim@work.example', '김서연', subject: '회의 자료', unread: true),
      _mail(
        '2',
        'park@work.example',
        '박준호',
        subject: '견적서 100%_확정',
        attachment: true,
        daysAgo: 10,
      ),
      _mail(
        '3',
        'deals@shop.example',
        '가게',
        subject: '할인 안내',
        category: MailCategory.promotions,
        daysAgo: 40,
      ),
      _mail('4', 'friend@gmail.com', '친구', subject: '주말 약속', unread: true),
      _mail('5', 'other@gmail.com', '다른 친구', subject: '사진', daysAgo: 2),
    ]);
    repository = MailRepository(db: db, source: source);
    await repository.syncInitial();
  });
  tearDown(() => db.close());

  Future<List<String>> ids(MailFilter filter) async {
    final days = await repository.watchDaySummaries(filter).first;
    final result = <String>[];
    for (final day in days) {
      final messages = await repository
          .watchMessagesOfDay(day.day, filter)
          .first;
      expect(messages, hasLength(day.count));
      result.addAll(messages.map((m) => m.id));
    }
    return result..sort();
  }

  test('조건별로 메일을 고른다', () async {
    expect(await ids(const MailFilter()), ['1', '2', '3', '4', '5']);
    expect(await ids(const MailFilter(unreadOnly: true)), ['1', '4']);
    expect(await ids(const MailFilter(attachmentOnly: true)), ['2']);
    expect(await ids(const MailFilter(category: MailCategory.promotions)), [
      '3',
    ]);
    expect(await ids(const MailFilter(withinDays: 7)), ['1', '4', '5']);
    expect(await ids(const MailFilter(withinDays: 30)), ['1', '2', '4', '5']);
    expect(await ids(const MailFilter(unreadOnly: true, query: '서연')), ['1']);
  });

  test('검색은 발신자 이름·주소와 제목에서 찾고, 특수 문자를 글자 그대로 다룬다', () async {
    expect(await ids(const MailFilter(query: '박준호')), ['2']);
    expect(await ids(const MailFilter(query: 'GMAIL.com')), ['4', '5']);
    expect(await ids(const MailFilter(query: ' 약속 ')), ['4']);
    expect(await ids(const MailFilter(query: '100%_확정')), ['2']);
    expect(await ids(const MailFilter(query: '%')), ['2']);
    expect(await ids(const MailFilter(query: '_')), ['2']);
    expect(await ids(const MailFilter(query: '없는 말')), isEmpty);
  });

  test('도메인으로 묶으면 공용 메일 도메인은 주소별로 남는다', () async {
    final groups = await repository
        .watchSenderSummaries(SenderSort.name, byDomain: true)
        .first;
    expect(
      groups.map((g) => (g.email, g.isDomain, g.count, g.senderCount)),
      unorderedEquals([
        ('work.example', true, 2, 2),
        ('shop.example', true, 1, 1),
        ('friend@gmail.com', false, 1, 1),
        ('other@gmail.com', false, 1, 1),
      ]),
    );
    final work = groups.firstWhere((g) => g.email == 'work.example');
    expect(work.name, 'work.example');
    expect(work.addressLabel, '@work.example · 발신자 2명');
    final shop = groups.firstWhere((g) => g.email == 'shop.example');
    expect(shop.name, '가게');
    expect(shop.addressLabel, '@shop.example');
    expect(work.unread, 1);

    final messages = await repository
        .watchMessagesFromSender('work.example', byDomain: true)
        .first;
    expect(messages.map((m) => m.id), ['1', '2']);

    final unreadOnly = await repository
        .watchSenderSummaries(
          SenderSort.count,
          filter: const MailFilter(unreadOnly: true),
          byDomain: true,
        )
        .first;
    expect(unreadOnly.map((g) => g.email).toSet(), {
      'work.example',
      'friend@gmail.com',
    });
  });

  test('본문은 한 번만 받아 오고, 메일이 지워지면 함께 지운다', () async {
    final first = await repository.loadBody('1');
    final second = await repository.loadBody('1');
    expect(first.html, '<p>본문 1</p>');
    expect(second.text, '본문 1');
    expect(source.bodyFetches, 1);

    await db.deleteMessages(repository.accountId, ['1']);
    expect(await db.cachedBody(repository.accountId, '1'), isNull);
  });
}
