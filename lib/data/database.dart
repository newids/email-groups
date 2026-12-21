import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:path_provider/path_provider.dart';

part 'database.g.dart';

@TableIndex(name: 'idx_messages_received', columns: {#receivedAt})
@TableIndex(name: 'idx_messages_sender', columns: {#senderEmail})
class Messages extends Table {
  TextColumn get id => text()();
  TextColumn get accountId => text()();
  TextColumn get threadId => text()();
  TextColumn get senderEmail => text()();
  TextColumn get senderName => text()();
  TextColumn get senderDomain => text()();
  TextColumn get subject => text()();
  TextColumn get snippet => text()();

  /// 수신 시각, UTC 기준 epoch 밀리초.
  IntColumn get receivedAt => integer()();
  BoolColumn get isUnread => boolean()();
  BoolColumn get inInbox => boolean()();
  BoolColumn get hasAttachment => boolean()();
  TextColumn get category => text()();

  @override
  Set<Column> get primaryKey => {accountId, id};
}

class SyncStates extends Table {
  TextColumn get accountId => text()();
  TextColumn get cursor => text().nullable()();
  IntColumn get oldestSyncedAt => integer().nullable()();

  @override
  Set<Column> get primaryKey => {accountId};
}

/// 실행 취소와 실패 시 재시도에 쓰는 동작 기록. 3단계(묶음 정리)에서 사용한다.
class PendingActions extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get accountId => text()();
  TextColumn get type => text()();
  TextColumn get messageIds => text()();
  IntColumn get createdAt => integer()();
  TextColumn get status => text()();
}

/// 하루치 메일 집계.
class DaySummary {
  const DaySummary({
    required this.day,
    required this.count,
    required this.unread,
  });

  /// 현지 시간대 기준 날짜(시각은 0시).
  final DateTime day;
  final int count;
  final int unread;
}

/// 발신자 한 명의 메일 집계.
class SenderSummary {
  const SenderSummary({
    required this.email,
    required this.name,
    required this.domain,
    required this.count,
    required this.unread,
    required this.lastReceivedAt,
  });

  final String email;
  final String name;
  final String domain;
  final int count;
  final int unread;
  final DateTime lastReceivedAt;
}

enum SenderSort { recent, count, unread, name }

@DriftDatabase(tables: [Messages, SyncStates, PendingActions])
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _open());

  static QueryExecutor _open() => driftDatabase(
    name: 'email_groups',
    native: const DriftNativeOptions(
      databaseDirectory: getApplicationSupportDirectory,
    ),
  );

  @override
  int get schemaVersion => 1;

  /// 받은편지함 메일을 현지 날짜별로 집계한다. 최신 날짜가 먼저 온다.
  Stream<List<DaySummary>> watchDaySummaries(String accountId) {
    return customSelect(
      "SELECT date(received_at / 1000, 'unixepoch', 'localtime') AS day, "
      'COUNT(*) AS c, SUM(is_unread) AS u '
      'FROM messages WHERE account_id = ? AND in_inbox = 1 '
      'GROUP BY day ORDER BY day DESC',
      variables: [Variable.withString(accountId)],
      readsFrom: {messages},
    ).watch().map(
      (rows) => [
        for (final row in rows)
          DaySummary(
            day: _parseDay(row.read<String>('day')),
            count: row.read<int>('c'),
            unread: row.read<int>('u'),
          ),
      ],
    );
  }

  /// [start] 이상 [end] 미만에 받은 받은편지함 메일. 최신순.
  Stream<List<Message>> watchMessagesBetween(
    String accountId,
    DateTime start,
    DateTime end,
  ) {
    final query = select(messages)
      ..where(
        (m) =>
            m.accountId.equals(accountId) &
            m.inInbox.equals(true) &
            m.receivedAt.isBiggerOrEqualValue(start.millisecondsSinceEpoch) &
            m.receivedAt.isSmallerThanValue(end.millisecondsSinceEpoch),
      )
      ..orderBy([(m) => OrderingTerm.desc(m.receivedAt)]);
    return query.watch();
  }

  /// 받은편지함 메일을 발신자 주소별로 집계한다.
  /// 표시 이름은 그 발신자의 가장 최근 메일에 적힌 이름을 쓴다.
  Stream<List<SenderSummary>> watchSenderSummaries(
    String accountId,
    SenderSort sort,
  ) {
    final orderBy = switch (sort) {
      SenderSort.recent => 'last DESC',
      SenderSort.count => 'c DESC, last DESC',
      SenderSort.unread => 'u DESC, last DESC',
      SenderSort.name => 'sender_name COLLATE NOCASE ASC',
    };
    // SQLite는 MAX()가 하나뿐인 집계에서 나머지 열을 최댓값이 있는 행에서 가져온다.
    return customSelect(
      'SELECT sender_email, sender_name, sender_domain, '
      'COUNT(*) AS c, SUM(is_unread) AS u, MAX(received_at) AS last '
      'FROM messages WHERE account_id = ? AND in_inbox = 1 '
      'GROUP BY sender_email ORDER BY $orderBy',
      variables: [Variable.withString(accountId)],
      readsFrom: {messages},
    ).watch().map(
      (rows) => [
        for (final row in rows)
          SenderSummary(
            email: row.read<String>('sender_email'),
            name: row.read<String>('sender_name'),
            domain: row.read<String>('sender_domain'),
            count: row.read<int>('c'),
            unread: row.read<int>('u'),
            lastReceivedAt: DateTime.fromMillisecondsSinceEpoch(
              row.read<int>('last'),
            ),
          ),
      ],
    );
  }

  Stream<List<Message>> watchMessagesFromSender(
    String accountId,
    String senderEmail,
  ) {
    final query = select(messages)
      ..where(
        (m) =>
            m.accountId.equals(accountId) &
            m.inInbox.equals(true) &
            m.senderEmail.equals(senderEmail),
      )
      ..orderBy([(m) => OrderingTerm.desc(m.receivedAt)]);
    return query.watch();
  }

  Stream<int> watchMessageCount(String accountId) {
    final count = messages.id.count();
    final query = selectOnly(messages)
      ..addColumns([count])
      ..where(messages.accountId.equals(accountId));
    return query.watchSingle().map((row) => row.read(count) ?? 0);
  }

  Future<int> messageCount(String accountId) =>
      watchMessageCount(accountId).first;

  Future<void> upsertMessages(List<MessagesCompanion> rows) async {
    await batch((b) => b.insertAllOnConflictUpdate(messages, rows));
  }

  Future<void> deleteMessages(String accountId, List<String> ids) async {
    // SQLite의 변수 개수 제한을 넘지 않게 나눠서 지운다.
    for (var i = 0; i < ids.length; i += 500) {
      final end = i + 500 > ids.length ? ids.length : i + 500;
      await (delete(messages)..where(
            (m) =>
                m.accountId.equals(accountId) & m.id.isIn(ids.sublist(i, end)),
          ))
          .go();
    }
  }

  Future<String?> syncCursor(String accountId) async {
    final state = await (select(
      syncStates,
    )..where((s) => s.accountId.equals(accountId))).getSingleOrNull();
    return state?.cursor;
  }

  Future<void> deleteAccountData(String accountId) async {
    await transaction(() async {
      await (delete(
        messages,
      )..where((m) => m.accountId.equals(accountId))).go();
      await (delete(
        syncStates,
      )..where((s) => s.accountId.equals(accountId))).go();
      await (delete(
        pendingActions,
      )..where((p) => p.accountId.equals(accountId))).go();
    });
  }

  static DateTime _parseDay(String day) {
    final parts = day.split('-');
    return DateTime(
      int.parse(parts[0]),
      int.parse(parts[1]),
      int.parse(parts[2]),
    );
  }
}
