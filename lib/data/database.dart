import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:path_provider/path_provider.dart';

import '../domain/mail_message.dart';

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

/// 한 번 받아 온 메일 본문을 기기에 보관한다.
class MessageBodies extends Table {
  TextColumn get accountId => text()();
  TextColumn get id => text()();
  TextColumn get body => text()();
  TextColumn get html => text().nullable()();

  @override
  Set<Column> get primaryKey => {accountId, id};
}

/// 이 앱에 연결한 메일 계정. 비밀번호와 토큰은 여기에 두지 않는다.
@DataClassName('AccountRow')
class Accounts extends Table {
  TextColumn get id => text()();
  TextColumn get kind => text()();
  TextColumn get providerId => text()();
  TextColumn get email => text()();

  /// 서버 주소 같은 설정(JSON).
  TextColumn get settings => text()();
  IntColumn get addedAt => integer()();
  IntColumn get lastUsedAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

/// 이 기기의 앱 설정. API 키 같은 비밀 값은 여기에 두지 않는다.
@DataClassName('SettingRow')
class Settings extends Table {
  TextColumn get name => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {name};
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
    this.isDomain = false,
    this.senderCount = 1,
  });

  /// 발신자 주소. 도메인 묶음이면 도메인.
  final String email;
  final String name;
  final String domain;
  final int count;
  final int unread;
  final DateTime lastReceivedAt;

  /// 주소가 아니라 도메인 단위로 묶은 것인지.
  final bool isDomain;

  /// 이 묶음에 들어 있는 발신자 주소 수.
  final int senderCount;

  /// 이름 아래에 보여줄 주소 설명.
  String get addressLabel => !isDomain
      ? email
      : senderCount > 1
      ? '@$email · 발신자 $senderCount명'
      : '@$email';
}

enum SenderSort { recent, count, unread, name }

@DriftDatabase(
  tables: [
    Messages,
    SyncStates,
    PendingActions,
    MessageBodies,
    Accounts,
    Settings,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _open());

  static QueryExecutor _open() => driftDatabase(
    name: 'email_groups',
    native: const DriftNativeOptions(
      databaseDirectory: getApplicationSupportDirectory,
    ),
  );

  @override
  int get schemaVersion => 4;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (m, from, to) async {
      if (from < 2) await m.createTable(messageBodies);
      if (from < 3) await m.createTable(accounts);
      if (from < 4) await m.createTable(settings);
    },
  );

  /// 계정과 [filter]에 맞는 받은편지함 메일을 고르는 WHERE 절.
  static ({String sql, List<Variable> variables}) _where(
    String accountId,
    MailFilter filter,
  ) {
    final sql = StringBuffer('account_id = ? AND in_inbox = 1');
    final variables = <Variable>[Variable.withString(accountId)];
    if (filter.unreadOnly) sql.write(' AND is_unread = 1');
    if (filter.attachmentOnly) sql.write(' AND has_attachment = 1');
    if (filter.category case final category?) {
      sql.write(' AND category = ?');
      variables.add(Variable.withString(category.name));
    }
    if (filter.withinDays case final days?) {
      sql.write(' AND received_at >= ?');
      variables.add(
        Variable.withInt(
          DateTime.now().subtract(Duration(days: days)).millisecondsSinceEpoch,
        ),
      );
    }
    final query = filter.query.trim();
    if (query.isNotEmpty) {
      final pattern =
          '%${query.replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}')}%';
      sql.write(
        " AND (sender_name LIKE ? ESCAPE '\\' OR sender_email LIKE ? "
        "ESCAPE '\\' OR subject LIKE ? ESCAPE '\\')",
      );
      for (var i = 0; i < 3; i++) {
        variables.add(Variable.withString(pattern));
      }
    }
    return (sql: sql.toString(), variables: variables);
  }

  Stream<List<Message>> _watchMessages(String where, List<Variable> variables) {
    return customSelect(
      'SELECT * FROM messages WHERE $where ORDER BY received_at DESC',
      variables: variables,
      readsFrom: {messages},
    ).watch().map((rows) => [for (final row in rows) messages.map(row.data)]);
  }

  /// 받은편지함 메일을 현지 날짜별로 집계한다. 최신 날짜가 먼저 온다.
  Stream<List<DaySummary>> watchDaySummaries(
    String accountId, [
    MailFilter filter = const MailFilter(),
  ]) {
    final where = _where(accountId, filter);
    return customSelect(
      "SELECT date(received_at / 1000, 'unixepoch', 'localtime') AS day, "
      'COUNT(*) AS c, SUM(is_unread) AS u '
      'FROM messages WHERE ${where.sql} '
      'GROUP BY day ORDER BY day DESC',
      variables: where.variables,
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
    DateTime end, [
    MailFilter filter = const MailFilter(),
  ]) {
    final where = _where(accountId, filter);
    return _watchMessages(
      '${where.sql} AND received_at >= ? AND received_at < ?',
      [
        ...where.variables,
        Variable.withInt(start.millisecondsSinceEpoch),
        Variable.withInt(end.millisecondsSinceEpoch),
      ],
    );
  }

  /// 받은편지함 메일을 발신자 주소별로 집계한다.
  /// 표시 이름은 그 발신자의 가장 최근 메일에 적힌 이름을 쓴다.
  ///
  /// [byDomain]이 true면 같은 도메인의 발신자를 하나로 묶는다.
  /// 단, [publicMailDomains]의 발신자는 주소별로 둔다.
  Stream<List<SenderSummary>> watchSenderSummaries(
    String accountId,
    SenderSort sort, {
    MailFilter filter = const MailFilter(),
    bool byDomain = false,
  }) {
    final where = _where(accountId, filter);
    final variables = <Variable>[];
    var isDomain = '0';
    if (byDomain) {
      final marks = List.filled(publicMailDomains.length, '?').join(', ');
      isDomain = "(sender_domain != '' AND sender_domain NOT IN ($marks))";
      variables.addAll(publicMailDomains.map(Variable.withString));
    }
    final orderBy = switch (sort) {
      SenderSort.recent => 'last DESC',
      SenderSort.count => 'c DESC, last DESC',
      SenderSort.unread => 'u DESC, last DESC',
      SenderSort.name => 'label COLLATE NOCASE ASC',
    };
    // SQLite는 MAX()가 하나뿐인 집계에서 나머지 열을 최댓값이 있는 행에서 가져온다.
    return customSelect(
      'SELECT is_domain, k, sender_domain, '
      // 발신자가 한 명뿐인 도메인은 도메인 대신 그 발신자의 이름을 보여준다.
      'CASE WHEN is_domain AND COUNT(DISTINCT sender_email) > 1 '
      'THEN k ELSE sender_name END AS label, '
      'COUNT(*) AS c, SUM(is_unread) AS u, MAX(received_at) AS last, '
      'COUNT(DISTINCT sender_email) AS senders '
      'FROM (SELECT *, $isDomain AS is_domain, '
      'CASE WHEN $isDomain THEN sender_domain ELSE sender_email END AS k '
      'FROM messages WHERE ${where.sql}) '
      'GROUP BY is_domain, k ORDER BY $orderBy',
      variables: [...variables, ...variables, ...where.variables],
      readsFrom: {messages},
    ).watch().map(
      (rows) => [
        for (final row in rows)
          SenderSummary(
            email: row.read<String>('k'),
            name: row.read<String>('label'),
            domain: row.read<String>('sender_domain'),
            count: row.read<int>('c'),
            unread: row.read<int>('u'),
            lastReceivedAt: DateTime.fromMillisecondsSinceEpoch(
              row.read<int>('last'),
            ),
            isDomain: row.read<int>('is_domain') == 1,
            senderCount: row.read<int>('senders'),
          ),
      ],
    );
  }

  /// 한 발신자(또는 [byDomain]이면 한 도메인)가 보낸 받은편지함 메일. 최신순.
  Stream<List<Message>> watchMessagesFromSender(
    String accountId,
    String sender, {
    MailFilter filter = const MailFilter(),
    bool byDomain = false,
  }) {
    final where = _where(accountId, filter);
    return _watchMessages(
      '${where.sql} AND ${byDomain ? 'sender_domain' : 'sender_email'} = ?',
      [...where.variables, Variable.withString(sender)],
    );
  }

  Future<MessageBody?> cachedBody(String accountId, String id) {
    return (select(messageBodies)
          ..where((b) => b.accountId.equals(accountId) & b.id.equals(id)))
        .getSingleOrNull();
  }

  Future<void> cacheBody(MessageBody body) =>
      into(messageBodies).insertOnConflictUpdate(body);

  Stream<Message?> watchMessage(String accountId, String id) {
    return (select(messages)
          ..where((m) => m.accountId.equals(accountId) & m.id.equals(id)))
        .watchSingleOrNull();
  }

  Future<List<AccountRow>> allAccounts() =>
      (select(accounts)..orderBy([(a) => OrderingTerm.asc(a.addedAt)])).get();

  Future<void> saveAccount(AccountRow row) =>
      into(accounts).insertOnConflictUpdate(row);

  Future<void> touchAccount(String id, DateTime at) =>
      (update(accounts)..where((a) => a.id.equals(id))).write(
        AccountsCompanion(lastUsedAt: Value(at.millisecondsSinceEpoch)),
      );

  Future<void> deleteAccount(String id) =>
      (delete(accounts)..where((a) => a.id.equals(id))).go();

  Future<Map<String, String>> allSettings() async => {
    for (final row in await select(settings).get()) row.name: row.value,
  };

  /// 설정 하나를 저장한다. [value]가 null이면 지운다.
  Future<void> saveSetting(String name, String? value) => value == null
      ? (delete(settings)..where((s) => s.name.equals(name))).go()
      : into(settings)
            .insertOnConflictUpdate(SettingRow(name: name, value: value));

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
      await (delete(messageBodies)..where(
            (b) =>
                b.accountId.equals(accountId) & b.id.isIn(ids.sublist(i, end)),
          ))
          .go();
    }
  }

  /// 메일 여러 통의 읽음·받은편지함 상태를 바꾼다. null인 항목은 그대로 둔다.
  Future<void> setFlags(
    String accountId,
    List<String> ids, {
    bool? isUnread,
    bool? inInbox,
  }) async {
    final changes = MessagesCompanion(
      isUnread: isUnread == null ? const Value.absent() : Value(isUnread),
      inInbox: inInbox == null ? const Value.absent() : Value(inInbox),
    );
    await transaction(() async {
      for (var i = 0; i < ids.length; i += 500) {
        final end = i + 500 > ids.length ? ids.length : i + 500;
        await (update(messages)..where(
              (m) =>
                  m.accountId.equals(accountId) &
                  m.id.isIn(ids.sublist(i, end)),
            ))
            .write(changes);
      }
    });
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
        messageBodies,
      )..where((b) => b.accountId.equals(accountId))).go();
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
