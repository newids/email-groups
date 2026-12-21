import '../data/database.dart';

/// 날짜별 화면의 한 구획. 하루 단위이거나, 오래된 날짜를 접어 둔 한 달 단위다.
sealed class DateSection {
  int get count;
  int get unread;
}

class DaySection extends DateSection {
  DaySection(this.summary);

  final DaySummary summary;

  DateTime get day => summary.day;

  @override
  int get count => summary.count;

  @override
  int get unread => summary.unread;
}

class MonthSection extends DateSection {
  MonthSection(this.year, this.month, this.days);

  final int year;
  final int month;
  final List<DaySection> days;

  @override
  int get count => days.fold(0, (sum, d) => sum + d.count);

  @override
  int get unread => days.fold(0, (sum, d) => sum + d.unread);
}

/// 날짜별로 따로 보여주는 최근 일수(오늘 포함).
const recentDayCount = 7;

/// 날짜별 집계(최신순)를 화면 구획으로 바꾼다.
/// 최근 [recentDayCount]일은 하루씩, 그보다 오래된 날짜는 월 단위로 묶는다.
List<DateSection> buildDateSections(List<DaySummary> days, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final recentStart = DateTime(
    today.year,
    today.month,
    today.day - (recentDayCount - 1),
  );

  final sections = <DateSection>[];
  MonthSection? currentMonth;
  for (final summary in days) {
    final day = summary.day;
    if (!day.isBefore(recentStart)) {
      sections.add(DaySection(summary));
      continue;
    }
    if (currentMonth == null ||
        currentMonth.year != day.year ||
        currentMonth.month != day.month) {
      currentMonth = MonthSection(day.year, day.month, []);
      sections.add(currentMonth);
    }
    currentMonth.days.add(DaySection(summary));
  }
  return sections;
}

/// 같은 발신자가 보낸 메일 묶음.
class SenderGroup {
  SenderGroup(this.senderEmail, this.senderName, this.messages);

  final String senderEmail;
  final String senderName;

  /// 최신순.
  final List<Message> messages;

  int get unread => messages.where((m) => m.isUnread).length;
}

/// 최신순으로 정렬된 메일 목록을 발신자별로 묶는다.
/// 묶음 순서는 각 발신자의 가장 최근 메일 순서를 따른다.
List<SenderGroup> groupBySender(List<Message> messages) {
  final groups = <String, SenderGroup>{};
  for (final message in messages) {
    groups
        .putIfAbsent(
          message.senderEmail,
          () => SenderGroup(message.senderEmail, message.senderName, []),
        )
        .messages
        .add(message);
  }
  return groups.values.toList();
}

/// 현지 날짜가 같은 메일끼리 묶는다. 입력 순서를 유지한다.
List<(DateTime day, List<Message> messages)> groupByDay(
  List<Message> messages,
) {
  final result = <(DateTime, List<Message>)>[];
  for (final message in messages) {
    final at = DateTime.fromMillisecondsSinceEpoch(message.receivedAt);
    final day = DateTime(at.year, at.month, at.day);
    if (result.isEmpty || result.last.$1 != day) {
      result.add((day, [message]));
    } else {
      result.last.$2.add(message);
    }
  }
  return result;
}
