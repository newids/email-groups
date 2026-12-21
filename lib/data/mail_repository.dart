import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;

import '../domain/mail_message.dart';
import 'database.dart';
import 'mail_source.dart';

/// 동기화 진행 상태.
class SyncStatus {
  const SyncStatus({this.syncing = false, this.error});

  final bool syncing;

  /// 마지막 동기화가 실패했으면 그 오류.
  final Object? error;
}

/// 메일 소스에서 받은 내용을 로컬 DB에 반영하고, 화면이 쓸 조회 기능을 제공한다.
class MailRepository {
  MailRepository({required this.db, required this.source});

  final AppDatabase db;
  final MailSource source;

  /// 화면이 지켜보는 동기화 상태.
  final ValueNotifier<SyncStatus> status = ValueNotifier(const SyncStatus());

  Future<void>? _running;

  /// 기본 동기화 기간.
  static const Duration defaultSyncWindow = Duration(days: 365);

  String get accountId => source.accountId;
  String get accountLabel => source.accountLabel;

  /// 서버와 맞춘다. 첫 동기화를 끝낸 적이 있으면 바뀐 부분만 받고,
  /// 없으면 처음부터 받는다. 이미 진행 중이면 그 작업이 끝나기를 기다린다.
  /// 실패해도 예외를 던지지 않고 [status]에 오류를 남긴다.
  Future<void> sync() {
    return _running ??= _runSync().whenComplete(() => _running = null);
  }

  Future<void> _runSync() async {
    status.value = const SyncStatus(syncing: true);
    try {
      final cursor = await db.syncCursor(accountId);
      if (cursor == null) {
        await syncInitial();
      } else {
        try {
          await syncIncremental(cursor);
        } on CursorExpiredException {
          await resetAndSync();
        }
      }
      status.value = const SyncStatus();
    } catch (error) {
      status.value = SyncStatus(error: error);
    }
  }

  /// [cursor] 이후에 바뀐 내용만 받아 반영한다.
  Future<void> syncIncremental(String cursor) async {
    final delta = await source.listChanges(cursor);
    await db.transaction(() async {
      await db.upsertMessages([for (final m in delta.upserted) _toRow(m)]);
      await db.deleteMessages(accountId, delta.removedIds);
      await (db.update(db.syncStates)
            ..where((s) => s.accountId.equals(accountId)))
          .write(SyncStatesCompanion(cursor: Value(delta.cursor)));
    });
  }

  /// [since] 이후의 메일을 끝 페이지까지 받아 저장한다.
  Future<void> syncInitial({DateTime? since}) async {
    final from = since ?? DateTime.now().subtract(defaultSyncWindow);
    String? pageToken;
    String? cursor;
    do {
      final page = await source.listMessages(since: from, pageToken: pageToken);
      await db.upsertMessages([for (final m in page.messages) _toRow(m)]);
      pageToken = page.nextPageToken;
      cursor = page.cursor ?? cursor;
    } while (pageToken != null);

    await db
        .into(db.syncStates)
        .insertOnConflictUpdate(
          SyncStatesCompanion.insert(
            accountId: accountId,
            cursor: Value(cursor),
            oldestSyncedAt: Value(from.millisecondsSinceEpoch),
          ),
        );
  }

  /// 로컬 데이터를 지우고 처음부터 다시 받는다.
  Future<void> resetAndSync() async {
    await db.deleteAccountData(accountId);
    await syncInitial();
  }

  Stream<List<DaySummary>> watchDaySummaries([
    MailFilter filter = const MailFilter(),
  ]) => db.watchDaySummaries(accountId, filter);

  /// 현지 날짜 [day] 하루 동안 받은 메일.
  Stream<List<Message>> watchMessagesOfDay(
    DateTime day, [
    MailFilter filter = const MailFilter(),
  ]) {
    final start = DateTime(day.year, day.month, day.day);
    final end = DateTime(day.year, day.month, day.day + 1);
    return db.watchMessagesBetween(accountId, start, end, filter);
  }

  Stream<List<SenderSummary>> watchSenderSummaries(
    SenderSort sort, {
    MailFilter filter = const MailFilter(),
    bool byDomain = false,
  }) => db.watchSenderSummaries(
    accountId,
    sort,
    filter: filter,
    byDomain: byDomain,
  );

  Stream<List<Message>> watchMessagesFromSender(
    String sender, {
    MailFilter filter = const MailFilter(),
    bool byDomain = false,
  }) => db.watchMessagesFromSender(
    accountId,
    sender,
    filter: filter,
    byDomain: byDomain,
  );

  /// 메일 본문. 한 번 받은 본문은 기기에 보관해 두고 다시 쓴다.
  Future<MailBody> loadBody(String messageId) async {
    final cached = await db.cachedBody(accountId, messageId);
    if (cached != null) return MailBody(text: cached.body, html: cached.html);
    final body = await source.fetchBody(messageId);
    await db.cacheBody(
      MessageBody(
        accountId: accountId,
        id: messageId,
        body: body.text,
        html: body.html,
      ),
    );
    return body;
  }

  Stream<int> watchMessageCount() => db.watchMessageCount(accountId);

  MessagesCompanion _toRow(MailMessage m) {
    final email = normalizeEmail(m.senderEmail);
    return MessagesCompanion.insert(
      id: m.id,
      accountId: accountId,
      threadId: m.threadId,
      senderEmail: email,
      senderName: m.senderName.trim().isEmpty ? email : m.senderName.trim(),
      senderDomain: domainOf(email),
      subject: m.subject,
      snippet: m.snippet,
      receivedAt: m.receivedAt.millisecondsSinceEpoch,
      isUnread: m.isUnread,
      inInbox: m.inInbox,
      hasAttachment: m.hasAttachment,
      category: m.category.name,
    );
  }
}
