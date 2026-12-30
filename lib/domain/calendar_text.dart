import 'compose.dart';

/// 일정 앱에 붙여 넣을 글을 만든다. "내일" 같은 표현을 받은 날 기준으로 읽을 수
/// 있도록 받은 시각을 함께 적는다.
///
/// 첫 줄의 `[메일]`과 `받은 시각:` 줄은 AI Copy to Calendar와 맞추려는 형식이다.
String calendarText({
  required String subject,
  required MailAddress from,
  required DateTime at,
  required String text,
}) {
  String two(int n) => '$n'.padLeft(2, '0');
  final offset = at.timeZoneOffset;
  final minutes = offset.inMinutes.abs();
  final zone =
      'UTC${offset.isNegative ? '-' : '+'}'
      '${two(minutes ~/ 60)}:${two(minutes % 60)}';
  final body = [
    for (final line in text.split('\n'))
      if (!line.trimLeft().startsWith('>')) line.trimRight(),
  ].join('\n').trim();
  return '[메일] ${subject.replaceAll(RegExp(r'\s+'), ' ').trim()}\n'
      '보낸 사람: $from\n'
      '받은 시각: ${at.year}-${two(at.month)}-${two(at.day)} '
      '${two(at.hour)}:${two(at.minute)} ($zone)\n\n'
      '$body\n';
}
