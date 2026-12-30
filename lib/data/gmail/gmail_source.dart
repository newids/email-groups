import 'dart:convert';
import 'dart:typed_data';

import '../../domain/compose.dart';
import '../../domain/mail_message.dart';
import '../mail_source.dart';
import 'gmail_api.dart';
import 'gmail_parsing.dart';

/// Gmail 계정을 메일 소스로 쓴다.
class GmailSource implements MailSource {
  GmailSource({
    required this.api,
    required this.email,
    this.pageSize = 100,
    this.concurrency = 6,
  });

  final GmailApi api;

  /// 로그인한 계정의 주소.
  final String email;
  final int pageSize;

  /// 메일 메타데이터를 동시에 몇 통씩 받을지. 사용자당 초당 할당량에 맞춘 값이다.
  final int concurrency;

  static const _metadataHeaders = ['From', 'Subject', 'Content-Type'];
  static const _batchModifyLimit = 1000;

  /// 첫 동기화를 시작한 시점의 historyId. 마지막 페이지에서 커서로 돌려준다.
  String? _initialHistoryId;

  @override
  String get accountId => 'gmail:$email';

  @override
  String get accountLabel => email;

  @override
  Future<MailPage> listMessages({
    required DateTime since,
    String? pageToken,
  }) async {
    if (pageToken == null) {
      // 목록을 받는 동안 생긴 변경을 놓치지 않도록 시작 전에 기록 위치를 받아 둔다.
      final profile = await api.getProfile();
      _initialHistoryId = '${profile['historyId']}';
    }
    final response = await api.listMessages(
      query: 'after:${since.millisecondsSinceEpoch ~/ 1000}',
      labelIds: const ['INBOX'],
      pageToken: pageToken,
      maxResults: pageSize,
    );
    final ids = [
      for (final item in response['messages'] as List? ?? const [])
        (item as Map)['id'] as String,
    ];
    final fetched = await _fetchMetadata(ids);
    final next = response['nextPageToken'] as String?;
    return MailPage(
      messages: fetched.found,
      nextPageToken: next,
      cursor: next == null ? _initialHistoryId : null,
    );
  }

  @override
  Future<MailDelta> listChanges(String cursor) async {
    final changed = <String>{};
    final deleted = <String>{};
    var latest = cursor;
    String? pageToken;
    do {
      final Map<String, dynamic> response;
      try {
        response = await api.listHistory(
          startHistoryId: cursor,
          pageToken: pageToken,
        );
      } on GmailApiException catch (e) {
        // 기록이 만료되면 404를 돌려준다.
        if (e.statusCode == 404) throw const CursorExpiredException();
        rethrow;
      }
      for (final record in response['history'] as List? ?? const []) {
        if (record is! Map) continue;
        for (final key in const [
          'messagesAdded',
          'labelsAdded',
          'labelsRemoved',
        ]) {
          for (final entry in record[key] as List? ?? const []) {
            changed.add(((entry as Map)['message'] as Map)['id'] as String);
          }
        }
        for (final entry in record['messagesDeleted'] as List? ?? const []) {
          deleted.add(((entry as Map)['message'] as Map)['id'] as String);
        }
      }
      if (response['historyId'] != null) latest = '${response['historyId']}';
      pageToken = response['nextPageToken'] as String?;
    } while (pageToken != null);

    changed.removeAll(deleted);
    final fetched = await _fetchMetadata(changed.toList());
    return MailDelta(
      upserted: fetched.found,
      removedIds: [...deleted, ...fetched.missing],
      cursor: latest,
    );
  }

  @override
  Future<MailBody> fetchBody(String messageId) async {
    final message = await api.getMessage(messageId, format: 'full');
    return extractBody(message);
  }

  @override
  Uri? webUri(String threadId) => Uri.https('mail.google.com', '/mail/', {
    'authuser': email,
  }).replace(fragment: 'all/$threadId');

  @override
  Future<void> applyAction(List<String> messageIds, MailAction action) {
    return switch (action) {
      MailAction.markRead => _modify(messageIds, remove: const ['UNREAD']),
      MailAction.markUnread => _modify(messageIds, add: const ['UNREAD']),
      MailAction.archive => _modify(messageIds, remove: const ['INBOX']),
      MailAction.trash => _modify(
        messageIds,
        add: const ['TRASH'],
        remove: const ['INBOX'],
      ),
    };
  }

  @override
  Future<void> undoAction(List<String> messageIds, MailAction action) {
    return switch (action) {
      MailAction.markRead => _modify(messageIds, add: const ['UNREAD']),
      MailAction.markUnread => _modify(messageIds, remove: const ['UNREAD']),
      MailAction.archive => _modify(messageIds, add: const ['INBOX']),
      MailAction.trash => _modify(
        messageIds,
        add: const ['INBOX'],
        remove: const ['TRASH'],
      ),
    };
  }

  @override
  Future<MailHeaders> fetchHeaders(String messageId) async => parseReplyHeaders(
    await api.getMessage(
      messageId,
      format: 'metadata',
      metadataHeaders: const [
        'Message-ID',
        'References',
        'Reply-To',
        'To',
        'Cc',
      ],
    ),
  );

  @override
  Future<Uint8List> fetchRaw(String messageId) async {
    final json = await api.getMessage(messageId, format: 'raw');
    return base64Url.decode(base64Url.normalize(json['raw'] as String));
  }

  @override
  bool get canSend => true;

  @override
  Future<void> send(OutgoingMail mail) => api.sendMessage(
    raw: base64Url.encode(
      ascii.encode(
        buildMime(mail, from: MailAddress(email), date: DateTime.now()),
      ),
    ),
    threadId: mail.threadId,
  );

  @override
  Future<void> close() async {}

  Future<void> _modify(
    List<String> ids, {
    List<String> add = const [],
    List<String> remove = const [],
  }) async {
    for (var i = 0; i < ids.length; i += _batchModifyLimit) {
      final end = i + _batchModifyLimit;
      await api.batchModify(
        ids: ids.sublist(i, end > ids.length ? ids.length : end),
        addLabelIds: add,
        removeLabelIds: remove,
      );
    }
  }

  /// 메일 메타데이터를 [concurrency]통씩 동시에 받는다.
  /// 그사이 지워져서 없는 메일은 missing으로 돌려준다.
  Future<({List<MailMessage> found, List<String> missing})> _fetchMetadata(
    List<String> ids,
  ) async {
    final results = List<MailMessage?>.filled(ids.length, null);
    final missing = <String>[];
    var next = 0;

    Future<void> worker() async {
      while (next < ids.length) {
        final index = next++;
        try {
          final json = await api.getMessage(
            ids[index],
            format: 'metadata',
            metadataHeaders: _metadataHeaders,
          );
          if (!isIgnoredMessage(json)) {
            results[index] = parseMessageMetadata(json);
          }
        } on GmailApiException catch (e) {
          if (e.statusCode != 404) rethrow;
          missing.add(ids[index]);
        }
      }
    }

    await Future.wait([for (var i = 0; i < concurrency; i++) worker()]);
    return (found: results.nonNulls.toList(), missing: missing);
  }
}
