import 'package:drift/native.dart';
import 'package:email_groups/data/database.dart';
import 'package:email_groups/data/fake_mail_source.dart';
import 'package:email_groups/data/mail_repository.dart';
import 'package:email_groups/data/mail_source.dart';
import 'package:email_groups/domain/mail_message.dart';
import 'package:flutter_test/flutter_test.dart';

/// 정해 둔 메일 목록을 한 페이지로 돌려주는 시험용 소스.
class _ListSource extends FakeMailSource {
  _ListSource(this.items);

  final List<MailMessage> items;

  @override
  Future<MailPage> listMessages({
    required DateTime since,
    String? pageToken,
  }) async => MailPage(messages: items, cursor: 'c1');
}

MailMessage _mail(
  String id,
  String email,
  String name,
  DateTime at, {
  bool unread = false,
  bool inInbox = true,
}) => MailMessage(
  id: id,
  threadId: id,
  senderEmail: email,
  senderName: name,
  subject: '제목 $id',
  snippet: '',
  receivedAt: at,
  isUnread: unread,
  inInbox: inInbox,
  hasAttachment: false,
  category: MailCategory.primary,
);

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('날짜별·발신자별 집계', () async {
    final repository = MailRepository(
      db: db,
      source: _ListSource([
        _mail('1', 'Kim@Mail.example', '김서연', DateTime(2026, 12, 21, 9)),
        _mail(
          '2',
          'kim@mail.example',
          '김서연 (회사)',
          DateTime(2026, 12, 21, 0, 10),
          unread: true,
        ),
        _mail('3', 'shop@store.example', '가게', DateTime(2026, 12, 20, 23, 50)),
        _mail(
          '4',
          'kim@mail.example',
          '김서연',
          DateTime(2026, 12, 19, 8),
          unread: true,
        ),
        _mail(
          '5',
          'shop@store.example',
          '가게',
          DateTime(2026, 12, 21, 10),
          inInbox: false,
        ),
      ]),
    );
    await repository.syncInitial();

    final days = await repository.watchDaySummaries().first;
    expect(days.map((d) => (d.day, d.count, d.unread)), [
      (DateTime(2026, 12, 21), 2, 1),
      (DateTime(2026, 12, 20), 1, 0),
      (DateTime(2026, 12, 19), 1, 1),
    ]);

    final today = await repository
        .watchMessagesOfDay(DateTime(2026, 12, 21))
        .first;
    expect(today.map((m) => m.id), ['1', '2']);

    final byCount = await repository
        .watchSenderSummaries(SenderSort.count)
        .first;
    expect(byCount.map((s) => (s.email, s.count, s.unread)), [
      ('kim@mail.example', 3, 2),
      ('shop@store.example', 1, 0),
    ]);
    // 표시 이름은 가장 최근 메일의 이름.
    expect(byCount.first.name, '김서연');
    expect(byCount.first.lastReceivedAt, DateTime(2026, 12, 21, 9));

    final fromKim = await repository
        .watchMessagesFromSender('kim@mail.example')
        .first;
    expect(fromKim.map((m) => m.id), ['1', '2', '4']);
  });

  test('샘플 소스는 여러 페이지를 끝까지 받고, 다시 받아도 중복되지 않는다', () async {
    final now = DateTime(2026, 12, 21, 15);
    final repository = MailRepository(
      db: db,
      source: FakeMailSource(messageCount: 1200, pageSize: 500, now: now),
    );
    final since = now.subtract(const Duration(days: 400));
    await repository.syncInitial(since: since);
    expect(await db.messageCount('fake'), 1200);

    await repository.syncInitial(since: since);
    expect(await db.messageCount('fake'), 1200);

    final days = await repository.watchDaySummaries().first;
    expect(days.fold<int>(0, (sum, d) => sum + d.count), 1200);
    expect(days.first.day, DateTime(2026, 12, 21));

    await repository.resetAndSync();
    final state = await db.select(db.syncStates).getSingle();
    expect(state.cursor, 'fake-1');
  });
}
