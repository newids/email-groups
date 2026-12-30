import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'compose.dart';
import 'labels.dart';

/// 메일을 파일로 저장하는 형식.
enum ExportFormat {
  eml('원본 메일 (.eml)', 'eml', 'message/rfc822', '첨부 파일까지 들어 있습니다'),
  html('웹 문서 (.html)', 'html', 'text/html', '첨부 파일은 빠집니다'),
  text('글만 (.txt)', 'txt', 'text/plain', '첨부 파일과 서식은 빠집니다');

  const ExportFormat(this.label, this.extension, this.mimeType, this.note);

  final String label;
  final String extension;
  final String mimeType;
  final String note;
}

/// 출력하거나 저장할 메일의 내용.
class MessageDocument {
  const MessageDocument({
    required this.subject,
    required this.from,
    required this.at,
    required this.text,
    this.html,
  });

  final String subject;
  final MailAddress from;
  final DateTime at;
  final String text;
  final String? html;

  String get _date => '${at.year}년 ${at.month}월 ${at.day}일 ${timeLabel(at)}';

  String toText() =>
      '제목: $subject\n보낸 사람: $from\n날짜: $_date\n\n${text.trimRight()}\n';

  /// 브라우저에서 여는 문서로 만든다.
  ///
  /// 메일에 든 스크립트는 지우고, 남더라도 실행되지 않게 CSP로 막는다.
  /// [remoteImages]가 false면 인터넷의 이미지도 불러오지 않는다.
  /// [printNonce]를 주면 문서가 열린 뒤 인쇄 창을 띄운다.
  String toHtml({bool remoteImages = false, String? printNonce}) {
    const escape = HtmlEscape();
    final content = html == null
        ? '<pre>${escape.convert(text)}</pre>'
        : sanitizeMailHtml(html!);
    final policy = [
      "default-src 'none'",
      "style-src 'unsafe-inline'",
      'img-src data:${remoteImages ? ' https: http:' : ''}',
      if (printNonce != null) "script-src 'nonce-$printNonce'",
      "base-uri 'none'",
      "form-action 'none'",
    ].join('; ');
    return '<!DOCTYPE html>\n<html lang="ko"><head><meta charset="utf-8">'
        '<meta http-equiv="Content-Security-Policy" content="$policy">'
        '<meta name="referrer" content="no-referrer">'
        '<title>${escape.convert(subject)}</title>'
        '<style>body{font-family:sans-serif;margin:24px;line-height:1.5}'
        'pre{white-space:pre-wrap;font:inherit}'
        'img,table{max-width:100%}'
        '.mail-head{border-bottom:1px solid #ccc;margin-bottom:16px;'
        'padding-bottom:12px}'
        '.mail-head h1{font-size:20px;margin:0 0 8px}'
        '.mail-head p{margin:0;font-size:13px;color:#444}</style></head><body>'
        '<div class="mail-head"><h1>${escape.convert(subject)}</h1>'
        '<p>보낸 사람: ${escape.convert('$from')}</p><p>날짜: $_date</p></div>'
        '$content'
        '${printNonce == null ? '' : '<script nonce="$printNonce">'
                  "addEventListener('load',()=>print())</script>"}'
        '</body></html>\n';
  }
}

/// 메일 HTML에서 실행되거나 다른 곳으로 이동시킬 수 있는 요소를 지운다.
String sanitizeMailHtml(String source) {
  final document = html_parser.parse(source);
  for (final element in document.querySelectorAll(
    'script, meta, base, link, iframe, frame, object, embed, title, '
    'input, button, textarea, select',
  )) {
    element.remove();
  }
  for (final element in document.querySelectorAll('*')) {
    element.attributes.removeWhere((key, value) {
      final name = '$key'.toLowerCase();
      if (name.startsWith('on')) return true;
      if (!const {'href', 'src', 'action', 'xlink:href'}.contains(name)) {
        return false;
      }
      final target = value.replaceAll(RegExp(r'[\s\x00-\x1f]'), '');
      return RegExp(
        r'^(javascript|vbscript|file):',
        caseSensitive: false,
      ).hasMatch(target);
    });
  }
  final styles = [
    for (final dom.Element style in document.querySelectorAll('head style'))
      style.outerHtml,
  ].join();
  return '$styles${document.body?.innerHtml ?? ''}';
}

/// 운영체제에서 파일 이름으로 쓸 수 있는 이름을 만든다.
String exportFileName(String subject, DateTime at, ExportFormat format) {
  String two(int n) => '$n'.padLeft(2, '0');
  var name = subject
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f\x7f]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (name.runes.length > 60) {
    name = String.fromCharCodes(name.runes.take(60)).trim();
  }
  name = name.replaceAll(RegExp(r'[. ]+$'), '');
  if (name.isEmpty) name = '메일';
  return '${at.year}-${two(at.month)}-${two(at.day)} $name.${format.extension}';
}
