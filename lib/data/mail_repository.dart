import 'package:drift/drift.dart';

import '../domain/mail_message.dart';
import 'database.dart';
import 'mail_source.dart';

/// 메일 소스에서 받은 내용을 로컬 DB에 반영하고, 화면이 쓸 조회 기능을 제공한다.
class MailRepository {
  MailRepository({required this.db, required this.source});

  final AppDatabase db;
  final MailSource source;

  /// 기본 동기화 기간.
  static const Duration defaultSyncWindow = Duration(days: 365);

  String get accountId => source.accountId;
  String get accountLabel => source.accountLabel;

  /// 저장된 메일이 없을 때만 첫 동기화를 한다.
  Future<void> syncIfEmpty() async {
    if (await db.messageCount(accountId) == 0) {
      await syncInitial();
    }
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

  Stream<List<DaySummary>> watchDaySummaries() =>
      db.watchDaySummaries(accountId);

  /// 현지 날짜 [day] 하루 동안 받은 메일.
  Stream<List<Message>> watchMessagesOfDay(DateTime day) {
    final start = DateTime(day.year, day.month, day.day);
    final end = DateTime(day.year, day.month, day.day + 1);
    return db.watchMessagesBetween(accountId, start, end);
  }

  Stream<List<SenderSummary>> watchSenderSummaries(SenderSort sort) =>
      db.watchSenderSummaries(accountId, sort);

  Stream<List<Message>> watchMessagesFromSender(String senderEmail) =>
      db.watchMessagesFromSender(accountId, senderEmail);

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
