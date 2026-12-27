import 'dart:typed_data';

import '../domain/compose.dart';
import '../domain/mail_message.dart';

/// 메일 목록 한 페이지.
class MailPage {
  const MailPage({required this.messages, this.nextPageToken, this.cursor});

  final List<MailMessage> messages;

  /// 다음 페이지가 있으면 그 토큰, 마지막 페이지면 null.
  final String? nextPageToken;

  /// 마지막 페이지에서 돌려주는 증분 동기화 시작점(Gmail의 historyId에 해당).
  final String? cursor;
}

/// 증분 동기화 결과.
class MailDelta {
  const MailDelta({
    required this.upserted,
    required this.removedIds,
    required this.cursor,
  });

  final List<MailMessage> upserted;
  final List<String> removedIds;
  final String cursor;
}

/// 메일 본문. [html]은 HTML 본문이 있을 때만 채운다.
class MailBody {
  const MailBody({required this.text, this.html});

  final String text;
  final String? html;
}

/// 증분 동기화 시작점이 너무 오래되어 쓸 수 없을 때 던진다.
/// 이 경우 처음부터 다시 받아야 한다.
class CursorExpiredException implements Exception {
  const CursorExpiredException();

  @override
  String toString() => '동기화 기록이 만료되었습니다.';
}

/// 로그인이 풀렸거나 권한이 없어 다시 로그인해야 할 때 던진다.
class AuthRequiredException implements Exception {
  const AuthRequiredException([this.detail]);

  final String? detail;

  @override
  String toString() =>
      detail == null ? '다시 로그인해야 합니다.' : '다시 로그인해야 합니다. ($detail)';
}

/// 메일 서비스별 구현이 따르는 인터페이스.
/// 화면과 묶기 로직은 이 인터페이스와 로컬 DB만 사용한다.
abstract class MailSource {
  /// 로컬 DB에서 계정을 구분하는 값.
  String get accountId;

  /// 화면에 표시할 계정 이름.
  String get accountLabel;

  /// [since] 이후에 받은 메일의 메타데이터를 페이지 단위로 가져온다.
  Future<MailPage> listMessages({required DateTime since, String? pageToken});

  /// [cursor] 이후에 바뀐 내용만 가져온다.
  Future<MailDelta> listChanges(String cursor);

  Future<MailBody> fetchBody(String messageId);

  /// 이 메일을 메일 서비스의 웹 화면에서 여는 주소. 없으면 null.
  Uri? webUri(String threadId);

  Future<void> applyAction(List<String> messageIds, MailAction action);

  Future<void> undoAction(List<String> messageIds, MailAction action);

  /// 답장에 필요한 머리글(받는 사람, 참조, 메시지 id).
  Future<MailHeaders> fetchHeaders(String messageId);

  /// 메일 원문(.eml).
  Future<Uint8List> fetchRaw(String messageId);

  /// 이 계정으로 메일을 보낼 수 있는지.
  bool get canSend;

  Future<void> send(OutgoingMail mail);

  /// 열어 둔 연결을 닫는다. 이후 다시 쓰면 새로 연결한다.
  Future<void> close();
}
