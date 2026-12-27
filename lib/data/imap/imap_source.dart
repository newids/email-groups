import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:enough_mail/imap.dart' as em;

import '../../accounts/mail_account.dart';
import '../../domain/compose.dart';
import '../../domain/mail_message.dart';
import '../gmail/gmail_parsing.dart' show htmlToText;
import '../mail_source.dart';
import 'imap_connection.dart';

/// IMAP으로 받고 SMTP로 보내는 메일 계정.
///
/// 받은편지함만 다룬다. 메일 id는 `UIDVALIDITY-UID` 형식이다.
class ImapSource implements MailSource {
  ImapSource({
    required this.account,
    required this.credential,
    this.savesSentMail = false,
    this.pageSize = 100,
    this.idleTimeout = const Duration(minutes: 2),
  });

  final MailAccount account;
  final MailCredential credential;

  /// 보낸 메일을 서버가 보낸편지함에 직접 넣는지.
  final bool savesSentMail;
  final int pageSize;

  /// 이 시간 동안 쓰지 않으면 연결을 닫는다.
  final Duration idleTimeout;

  em.ImapClient? _client;
  Timer? _idleTimer;
  String? _selected;
  Map<_Folder, String>? _folders;
  _Snapshot? _snapshot;

  /// 옮긴 메일의 현재 위치. 실행 취소에 쓴다.
  final Map<String, ({String path, int uid})> _moved = {};

  /// 실행 취소로 되돌아온 메일은 UID가 바뀐다. 이전 id로도 찾을 수 있게 한다.
  final Map<String, int> _renumbered = {};

  Future<void> _tail = Future.value();

  @override
  String get accountId => account.id;

  @override
  String get accountLabel => account.email;

  @override
  Uri? webUri(String threadId) => null;

  // ---- 연결 ----

  /// 한 번에 하나씩 실행한다. IMAP은 고른 편지함이 연결 상태에 묶여 있어서
  /// 여러 작업이 섞이면 안 된다. [retry]면 끊긴 연결을 다시 잇고 한 번 더 한다.
  Future<T> _run<T>(
    Future<T> Function(em.ImapClient client) action, {
    bool retry = true,
  }) {
    final result = _tail.then((_) async {
      _idleTimer?.cancel();
      try {
        final reused = _client != null;
        try {
          return await action(await _connected());
        } catch (error) {
          if (!isConnectionError(error)) rethrow;
          await _drop();
          if (!retry || !reused) {
            throw MailConnectionException(account.imap!.host, error);
          }
          return await action(await _connected());
        }
      } finally {
        if (_client != null) _idleTimer = Timer(idleTimeout, close);
      }
    });
    _tail = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<em.ImapClient> _connected() async {
    final current = _client;
    if (current != null && current.isConnected) return current;
    _selected = null;
    return _client = await openImap(
      account.imap!,
      account.imapUser ?? account.email,
      credential,
    );
  }

  Future<void> _drop() async {
    final client = _client;
    _client = null;
    _selected = null;
    try {
      await client?.disconnect();
    } catch (_) {}
  }

  @override
  Future<void> close() {
    _idleTimer?.cancel();
    final result = _tail.then((_) => _drop());
    _tail = result;
    return result;
  }

  Future<em.Mailbox> _select(em.ImapClient client, String path) async {
    final box = await client.selectMailboxByPath(path);
    _selected = path;
    return box;
  }

  /// 받은편지함을 고르고 UIDVALIDITY를 돌려준다.
  Future<int> _selectInbox(em.ImapClient client) async =>
      (await _select(client, 'INBOX')).uidValidity ?? 0;

  // ---- 목록 ----

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  Future<_Snapshot> _takeSnapshot(em.ImapClient client, DateTime since) async {
    final validity = await _selectInbox(client);
    final day = '${since.day}-${_months[since.month - 1]}-${since.year}';
    final all = await client.uidSearchMessages(
      searchCriteria: 'UNDELETED SINCE $day',
    );
    final unseen = await client.uidSearchMessages(
      searchCriteria: 'UNDELETED UNSEEN SINCE $day',
    );
    return _Snapshot(
      validity: validity,
      since: since,
      uids: {...?all.matchingSequence?.toList()},
      unseen: {...?unseen.matchingSequence?.toList()},
    );
  }

  @override
  Future<MailPage> listMessages({required DateTime since, String? pageToken}) =>
      _run((client) async {
        var snapshot = _snapshot;
        if (pageToken == null || snapshot == null) {
          snapshot = _snapshot = await _takeSnapshot(client, since);
        } else if (await _selectInbox(client) != snapshot.validity) {
          throw const CursorExpiredException();
        }
        // 최근 메일부터 받는다.
        final uids = snapshot.uids.toList()..sort((a, b) => b.compareTo(a));
        final start = pageToken == null ? 0 : int.parse(pageToken);
        final end = min(start + pageSize, uids.length);
        final messages = await _fetch(
          client,
          snapshot.validity,
          uids.sublist(min(start, end), end),
        );
        final isLast = end >= uids.length;
        return MailPage(
          messages: messages,
          nextPageToken: isLast ? null : '$end',
          cursor: isLast ? snapshot.encode() : null,
        );
      });

  /// 이전에 본 UID 목록과 지금의 목록을 비교해 바뀐 메일을 찾는다.
  /// 변경 기록 기능(CONDSTORE)이 없는 서버에서도 쓸 수 있는 방법이다.
  @override
  Future<MailDelta> listChanges(String cursor) => _run((client) async {
    final before = _Snapshot.decode(cursor);
    final now = await _takeSnapshot(client, before.since);
    if (now.validity != before.validity) throw const CursorExpiredException();
    final changed = [
      for (final uid in now.uids)
        if (!before.uids.contains(uid) ||
            before.unseen.contains(uid) != now.unseen.contains(uid))
          uid,
    ]..sort((a, b) => b.compareTo(a));
    final upserted = <MailMessage>[];
    for (var i = 0; i < changed.length; i += pageSize) {
      upserted.addAll(
        await _fetch(
          client,
          now.validity,
          changed.sublist(i, min(i + pageSize, changed.length)),
        ),
      );
    }
    return MailDelta(
      upserted: upserted,
      removedIds: [
        for (final uid in before.uids.difference(now.uids))
          _id(now.validity, uid),
      ],
      cursor: now.encode(),
    );
  });

  static String _id(int validity, int uid) => '$validity-$uid';

  /// 미리보기 글까지 만들 수 있도록 메일 앞부분만 함께 받는다.
  static const _previewBytes = 6144;

  Future<List<MailMessage>> _fetch(
    em.ImapClient client,
    int validity,
    List<int> uids,
  ) async {
    if (uids.isEmpty) return const [];
    final result = await client.uidFetchMessages(
      em.MessageSequence.fromIds(uids, isUid: true),
      '(UID FLAGS INTERNALDATE BODYSTRUCTURE BODY.PEEK[]<0.$_previewBytes>)',
      responseTimeout: const Duration(minutes: 2),
    );
    return [
      for (final message in result.messages)
        if (message.uid case final uid?)
          _toMessage(message, _id(validity, uid)),
    ];
  }

  static MailMessage _toMessage(em.MimeMessage message, String id) {
    em.MailAddress? from;
    try {
      from = (message.from?.isNotEmpty ?? false)
          ? message.from!.first
          : message.sender;
    } catch (_) {
      // 형식이 잘못된 주소는 알 수 없는 발신자로 둔다.
    }
    final email = normalizeEmail(from?.email ?? '');
    final name = from?.personalName?.trim() ?? '';
    final subject = message.decodeSubject()?.trim() ?? '';
    final references = _messageIds(
      '${message.getHeaderValue('references') ?? ''} '
      '${message.getHeaderValue('in-reply-to') ?? ''} '
      '${message.getHeaderValue('message-id') ?? ''}',
    );
    return MailMessage(
      id: id,
      // 대화의 첫 메일 id를 대화 id로 쓴다.
      threadId: references.isEmpty ? id : references.first,
      senderEmail: email.isEmpty ? '(알 수 없음)' : email,
      senderName: name.isEmpty ? email : name,
      subject: subject.isEmpty ? '(제목 없음)' : subject,
      snippet: _snippet(message),
      receivedAt: _receivedAt(message),
      isUnread: !message.isSeen,
      inInbox: true,
      hasAttachment: message.hasAttachments(),
      category: MailCategory.primary,
    );
  }

  static List<String> _messageIds(String value) => [
    for (final match in RegExp(r'<[^<>\s]+>').allMatches(value)) match[0]!,
  ];

  /// INTERNALDATE(서버가 받은 시각)를 쓰고, 없으면 Date 머리글을 쓴다.
  static DateTime _receivedAt(em.MimeMessage message) {
    final match = RegExp(
      r'(\d{1,2})-(\w{3})-(\d{4}) (\d{2}):(\d{2}):(\d{2}) ([+-])(\d{2})(\d{2})',
    ).firstMatch(message.internalDate ?? '');
    if (match != null) {
      final month = _months.indexOf(match[2]!) + 1;
      if (month > 0) {
        final offset = Duration(
          hours: int.parse(match[8]!),
          minutes: int.parse(match[9]!),
        );
        final local = DateTime.utc(
          int.parse(match[3]!),
          month,
          int.parse(match[1]!),
          int.parse(match[4]!),
          int.parse(match[5]!),
          int.parse(match[6]!),
        );
        return match[7] == '-' ? local.add(offset) : local.subtract(offset);
      }
    }
    try {
      return message.decodeDate() ?? DateTime.fromMillisecondsSinceEpoch(0);
    } catch (_) {
      return DateTime.fromMillisecondsSinceEpoch(0);
    }
  }

  /// 앞부분만 받아 잘린 메일이라 해석에 실패할 수 있다. 그때는 비워 둔다.
  static String _snippet(em.MimeMessage message) {
    String? text;
    try {
      text = message.decodeTextPlainPart();
    } catch (_) {}
    if (text == null || text.trim().isEmpty) {
      try {
        final html = message.decodeTextHtmlPart();
        // 잘려서 닫히지 않은 style과 태그까지 걷어 낸다.
        text = html == null
            ? null
            : htmlToText(html)
                  .replaceAll(
                    RegExp(r'<(style|script|head)\b.*', dotAll: true),
                    '',
                  )
                  .replaceAll(RegExp(r'<[^>]*$'), '');
      } catch (_) {}
    }
    final line = (text ?? '')
        .replaceAll('\uFFFD', '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return line.characters(200);
  }

  // ---- 본문 ----

  Future<em.MimeMessage> _download(String messageId) => _run((client) async {
    final uid = await _openUid(client, messageId);
    final result = await client.uidFetchMessage(
      uid,
      'BODY.PEEK[]',
      responseTimeout: const Duration(minutes: 2),
    );
    if (result.messages.isEmpty) {
      throw StateError('서버에서 메일을 찾지 못했습니다.');
    }
    return result.messages.first;
  });

  /// 받은편지함을 고르고 [messageId]의 UID를 돌려준다.
  Future<int> _openUid(em.ImapClient client, String messageId) async {
    final validity = await _selectInbox(client);
    final uid = _uidOf(messageId, validity);
    if (uid == null) throw StateError('서버에서 메일을 찾지 못했습니다.');
    return uid;
  }

  int? _uidOf(String messageId, int validity) {
    final parts = messageId.split('-');
    if (parts.length != 2 || int.tryParse(parts[0]) != validity) return null;
    return _renumbered[messageId] ?? int.tryParse(parts[1]);
  }

  @override
  Future<MailBody> fetchBody(String messageId) async {
    final message = await _download(messageId);
    final plain = message.decodeTextPlainPart()?.trim() ?? '';
    final html = message.decodeTextHtmlPart();
    return MailBody(
      text: plain.isNotEmpty
          ? plain
          : html != null
          ? htmlToText(html)
          : '',
      html: html,
    );
  }

  @override
  Future<Uint8List> fetchRaw(String messageId) async {
    final data = (await _download(messageId)).mimeData;
    return data is em.BinaryMimeData
        ? data.data
        : utf8.encode('$data'.replaceAll(RegExp(r'\r?\n'), '\r\n'));
  }

  @override
  Future<MailHeaders> fetchHeaders(String messageId) async {
    final message = await _run((client) async {
      final uid = await _openUid(client, messageId);
      final result = await client.uidFetchMessage(uid, 'BODY.PEEK[HEADER]');
      if (result.messages.isEmpty) {
        throw StateError('서버에서 메일을 찾지 못했습니다.');
      }
      return result.messages.first;
    });
    List<MailAddress> addresses(List<em.MailAddress>? Function() read) {
      try {
        return [
          for (final a in read() ?? const <em.MailAddress>[])
            if (isValidEmail(a.email))
              MailAddress(a.email, a.personalName ?? ''),
        ];
      } catch (_) {
        return const [];
      }
    }

    return MailHeaders(
      messageId: _messageIds(message.getHeaderValue('message-id') ?? '')
          .firstOrNull,
      references: _messageIds(message.getHeaderValue('references') ?? ''),
      replyTo: addresses(() => message.replyTo),
      to: addresses(() => message.to),
      cc: addresses(() => message.cc),
    );
  }

  // ---- 정리 ----

  @override
  Future<void> applyAction(List<String> messageIds, MailAction action) =>
      _run((client) async {
        final validity = await _selectInbox(client);
        final byUid = <int, String>{
          for (final id in messageIds) ?_uidOf(id, validity): id,
        };
        if (byUid.isEmpty) return;
        final uids = byUid.keys.toList()..sort();
        switch (action) {
          case MailAction.markRead:
            await client.uidMarkSeen(_sequence(uids), silent: true);
          case MailAction.markUnread:
            await client.uidMarkUnseen(_sequence(uids), silent: true);
          case MailAction.archive:
            final target = await _folder(client, _Folder.archive);
            _remember(byUid, target, await _move(client, uids, target));
          case MailAction.trash:
            final target = await _folder(client, _Folder.trash);
            _remember(byUid, target, await _move(client, uids, target));
        }
      });

  @override
  Future<void> undoAction(List<String> messageIds, MailAction action) =>
      switch (action) {
        MailAction.markRead => applyAction(messageIds, MailAction.markUnread),
        MailAction.markUnread => applyAction(messageIds, MailAction.markRead),
        MailAction.archive || MailAction.trash => _moveBack(messageIds),
      };

  Future<void> _moveBack(List<String> messageIds) => _run((client) async {
    final byPath = <String, Map<int, String>>{};
    for (final id in messageIds) {
      final moved = _moved[id];
      if (moved == null) {
        throw StateError('서버가 옮긴 위치를 알려 주지 않아 되돌릴 수 없습니다.');
      }
      (byPath[moved.path] ??= {})[moved.uid] = id;
    }
    for (final MapEntry(key: path, value: byUid) in byPath.entries) {
      await _select(client, path);
      final uids = byUid.keys.toList()..sort();
      final targets = await _move(client, uids, 'INBOX');
      for (final MapEntry(key: uid, value: id) in byUid.entries) {
        _moved.remove(id);
        if (targets[uid] case final newUid?) _renumbered[id] = newUid;
      }
    }
  });

  static em.MessageSequence _sequence(List<int> uids) =>
      em.MessageSequence.fromIds(uids, isUid: true);

  void _remember(Map<int, String> byUid, String path, Map<int, int> targets) {
    for (final MapEntry(key: uid, value: id) in byUid.entries) {
      _renumbered.remove(id);
      if (targets[uid] case final target?) {
        _moved[id] = (path: path, uid: target);
      }
    }
  }

  /// 고른 편지함의 메일을 옮기고, 이전 UID별 새 UID를 돌려준다.
  /// 서버가 새 UID를 알려 주지 않으면 비어 있다.
  Future<Map<int, int>> _move(
    em.ImapClient client,
    List<int> uids,
    String target,
  ) async {
    final sequence = _sequence(uids);
    final em.GenericImapResult result;
    if (client.serverInfo.supportsMove) {
      result = await client.uidMove(sequence, targetMailboxPath: target);
    } else {
      result = await client.uidCopy(sequence, targetMailboxPath: target);
      await client.uidMarkDeleted(sequence, silent: true);
      // UIDPLUS가 없으면 다른 앱이 지우려고 표시한 메일까지 지워질 수 있어
      // 삭제 표시만 해 둔다. 목록에서는 삭제 표시된 메일을 뺀다.
      if (client.serverInfo.supportsUidPlus) await client.uidExpunge(sequence);
    }
    final code = result.responseCodeCopyUid;
    final from = code?.originalSequence?.toList() ?? const <int>[];
    final to = code?.targetSequence.toList() ?? const <int>[];
    if (from.length != to.length) return const {};
    return {for (var i = 0; i < from.length; i++) from[i]: to[i]};
  }

  /// 용도에 맞는 편지함의 경로. 서버가 용도를 알려 주지 않으면 이름으로 찾는다.
  Future<String> _folder(em.ImapClient client, _Folder folder) async {
    final folders = _folders ??= await _findFolders(client);
    final path = folders[folder];
    if (path != null) return path;
    if (folder != _Folder.archive) {
      throw StateError('서버에서 ${folder.label}을 찾지 못했습니다.');
    }
    // 보관함이 없는 서버에는 새로 만든다.
    await client.createMailbox('Archive');
    return folders[_Folder.archive] = 'Archive';
  }

  Future<Map<_Folder, String>> _findFolders(em.ImapClient client) async {
    final boxes = await client.listMailboxes(recursive: true);
    final result = <_Folder, String>{};
    for (final folder in _Folder.values) {
      final byFlag = boxes.where(
        (box) => switch (folder) {
          _Folder.archive => box.isArchive,
          _Folder.trash => box.isTrash,
          _Folder.sent => box.isSent,
        },
      );
      final match =
          byFlag.firstOrNull ??
          boxes
              .where((box) => folder.names.contains(box.name.toLowerCase()))
              .firstOrNull;
      if (match != null) result[folder] = match.path;
    }
    return result;
  }

  // ---- 보내기 ----

  @override
  bool get canSend => account.smtp != null;

  @override
  Future<void> send(OutgoingMail mail) async {
    final from = MailAddress(account.email);
    final text = buildMime(mail, from: from, date: DateTime.now());
    final client = await openSmtp(
      account.smtp!,
      account.smtpUser ?? account.imapUser ?? account.email,
      credential,
    );
    try {
      final response = await client
          .sendMessageText(text, em.MailAddress(null, from.email), [
            for (final to in mail.recipients) em.MailAddress(null, to.email),
          ])
          .timeout(const Duration(minutes: 2));
      if (!response.isOkStatus) throw StateError(response.errorMessage);
    } finally {
      try {
        await client.quit().timeout(const Duration(seconds: 5));
      } catch (_) {
        // 보낸 뒤 연결을 닫다가 난 오류는 결과에 영향이 없다.
      }
    }
    if (savesSentMail) return;
    try {
      await _run((client) async {
        final sent = await _folder(client, _Folder.sent);
        if (_selected == null) await _selectInbox(client);
        await client.appendMessageText(
          text,
          targetMailboxPath: sent,
          flags: [em.MessageFlags.seen],
        );
      }, retry: false);
    } catch (_) {
      // 메일은 이미 보냈다. 보낸편지함에 사본을 넣지 못한 것은 알리지 않는다.
    }
  }
}

enum _Folder {
  archive('보관함', ['archive', 'archives', '보관', '보관함', '보관메일함']),
  trash('휴지통', [
    'trash',
    'deleted messages',
    'deleted items',
    '휴지통',
    '지운편지함',
    '지운 편지함',
  ]),
  sent('보낸편지함', [
    'sent',
    'sent messages',
    'sent items',
    'sent mail',
    '보낸편지함',
    '보낸메일함',
    '보낸 메일함',
  ]);

  const _Folder(this.label, this.names);

  final String label;
  final List<String> names;
}

/// 어느 시점의 받은편지함 상태. 증분 동기화의 비교 기준으로 쓴다.
class _Snapshot {
  const _Snapshot({
    required this.validity,
    required this.since,
    required this.uids,
    required this.unseen,
  });

  factory _Snapshot.decode(String cursor) {
    final json = jsonDecode(cursor) as Map<String, dynamic>;
    return _Snapshot(
      validity: json['validity'] as int,
      since: DateTime.fromMillisecondsSinceEpoch(json['since'] as int),
      uids: _parse(json['uids'] as String),
      unseen: _parse(json['unseen'] as String),
    );
  }

  final int validity;
  final DateTime since;
  final Set<int> uids;
  final Set<int> unseen;

  String encode() => jsonEncode({
    'validity': validity,
    'since': since.millisecondsSinceEpoch,
    'uids': _render(uids),
    'unseen': _render(unseen),
  });

  /// `1:50,53`처럼 이어진 번호를 줄여 적는다.
  static String _render(Set<int> values) {
    final sorted = values.toList()..sort();
    final ranges = <String>[];
    for (var i = 0; i < sorted.length;) {
      var end = i;
      while (end + 1 < sorted.length && sorted[end + 1] == sorted[end] + 1) {
        end++;
      }
      ranges.add(end == i ? '${sorted[i]}' : '${sorted[i]}:${sorted[end]}');
      i = end + 1;
    }
    return ranges.join(',');
  }

  static Set<int> _parse(String text) => {
    if (text.isNotEmpty)
      for (final range in text.split(','))
        if (range.split(':') case [final start, final end])
          for (var uid = int.parse(start); uid <= int.parse(end); uid++) uid
        else
          int.parse(range),
  };
}

extension on String {
  /// 글자가 깨지지 않게 앞에서 [count]자만 남긴다.
  String characters(int count) =>
      runes.length <= count ? this : String.fromCharCodes(runes.take(count));
}
