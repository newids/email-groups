const _weekdays = ['월', '화', '수', '목', '금', '토', '일'];

/// 날짜 묶음의 제목. 오늘·어제는 그 말로, 그 외에는 날짜와 요일로 적는다.
String dayLabel(DateTime day, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final target = DateTime(day.year, day.month, day.day);
  final yesterday = DateTime(today.year, today.month, today.day - 1);
  if (target == today) return '오늘';
  if (target == yesterday) return '어제';
  final weekday = _weekdays[target.weekday - 1];
  final base = '${target.month}월 ${target.day}일 ($weekday)';
  return target.year == today.year ? base : '${target.year}년 $base';
}

String monthLabel(int year, int month) => '$year년 $month월';

/// "오후 3:05" 형식의 시각.
String timeLabel(DateTime at) {
  final period = at.hour < 12 ? '오전' : '오후';
  final hour = at.hour % 12 == 0 ? 12 : at.hour % 12;
  final minute = at.minute.toString().padLeft(2, '0');
  return '$period $hour:$minute';
}

/// 목록에서 쓰는 짧은 수신 시각. 오늘이면 시각, 아니면 날짜.
String shortDateLabel(DateTime at, DateTime now) {
  if (at.year == now.year && at.month == now.month && at.day == now.day) {
    return timeLabel(at);
  }
  if (at.year == now.year) return '${at.month}월 ${at.day}일';
  return '${at.year}. ${at.month}. ${at.day}.';
}

/// "12통 · 안 읽음 5" 형식의 묶음 요약.
String countLabel(int count, int unread) =>
    unread > 0 ? '$count통 · 안 읽음 $unread' : '$count통';
