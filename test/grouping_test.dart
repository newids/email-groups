import 'package:email_groups/data/database.dart';
import 'package:email_groups/domain/grouping.dart';
import 'package:email_groups/domain/labels.dart';
import 'package:flutter_test/flutter_test.dart';

DaySummary _day(int y, int m, int d, {int count = 1, int unread = 0}) =>
    DaySummary(day: DateTime(y, m, d), count: count, unread: unread);

Message _message(String id, String sender, DateTime at) => Message(
  id: id,
  accountId: 'a',
  threadId: id,
  senderEmail: sender,
  senderName: sender,
  senderDomain: 'mail.example',
  subject: 's',
  snippet: '',
  receivedAt: at.millisecondsSinceEpoch,
  isUnread: false,
  inInbox: true,
  hasAttachment: false,
  category: 'primary',
);

void main() {
  final now = DateTime(2026, 12, 21, 15);

  test('최근 7일은 하루씩, 그 이전은 월 단위로 묶는다', () {
    final sections = buildDateSections([
      _day(2026, 12, 21, count: 3, unread: 1),
      _day(2026, 12, 20),
      _day(2026, 12, 15),
      _day(2026, 12, 14, count: 2),
      _day(2026, 12, 1, count: 4, unread: 2),
      _day(2026, 11, 30),
      _day(2025, 12, 25),
    ], now);

    expect(sections, hasLength(6));
    expect(sections.take(3), everyElement(isA<DaySection>()));
    expect((sections[2] as DaySection).day, DateTime(2026, 12, 15));

    final december = sections[3] as MonthSection;
    expect((december.year, december.month), (2026, 12));
    expect(december.days, hasLength(2));
    expect(december.count, 6);
    expect(december.unread, 2);

    expect((sections[4] as MonthSection).month, 11);
    expect((sections[5] as MonthSection).year, 2025);
  });

  test('발신자별 묶음은 가장 최근 메일 순서를 따른다', () {
    final groups = groupBySender([
      _message('1', 'b@mail.example', DateTime(2026, 12, 21, 12)),
      _message('2', 'a@mail.example', DateTime(2026, 12, 21, 11)),
      _message('3', 'b@mail.example', DateTime(2026, 12, 21, 10)),
    ]);
    expect(groups.map((g) => g.senderEmail), [
      'b@mail.example',
      'a@mail.example',
    ]);
    expect(groups.first.messages.map((m) => m.id), ['1', '3']);
  });

  test('현지 날짜가 같은 메일끼리 묶는다', () {
    final days = groupByDay([
      _message('1', 'a@mail.example', DateTime(2026, 12, 21, 0, 5)),
      _message('2', 'a@mail.example', DateTime(2026, 12, 20, 23, 55)),
      _message('3', 'a@mail.example', DateTime(2026, 12, 20, 9)),
    ]);
    expect(days.map((d) => d.$1), [
      DateTime(2026, 12, 21),
      DateTime(2026, 12, 20),
    ]);
    expect(days.last.$2, hasLength(2));
  });

  test('날짜와 시각 표기', () {
    expect(dayLabel(DateTime(2026, 12, 21, 1), now), '오늘');
    expect(dayLabel(DateTime(2026, 12, 20, 23), now), '어제');
    expect(dayLabel(DateTime(2026, 12, 19), now), '12월 19일 (토)');
    expect(dayLabel(DateTime(2025, 12, 31), now), '2025년 12월 31일 (수)');
    expect(dayLabel(DateTime(2026, 12, 31), DateTime(2027, 1, 1)), '어제');
    expect(timeLabel(DateTime(2026, 1, 1, 0, 5)), '오전 12:05');
    expect(timeLabel(DateTime(2026, 1, 1, 15, 30)), '오후 3:30');
    expect(countLabel(12, 5), '12통 · 안 읽음 5');
    expect(countLabel(3, 0), '3통');
  });
}
