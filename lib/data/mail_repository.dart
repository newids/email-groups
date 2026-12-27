import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;

import '../domain/compose.dart';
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

/// 실행한 동작을 되돌리는 데 필요한 정보.
class AppliedAction {
  const AppliedAction(this.action, this.messageIds);

  final MailAction action;

  /// 실제로 상태가 바뀐 메일. 이미 읽은 메일의 읽음 처리처럼 바뀔 것이 없던 메일은 빠진다.
  final List<String> messageIds;

  int get count => messageIds.length;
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

  /// 계정을 뺄 때 부른다. 진행 중인 동기화가 더 저장하지 않도록 멈춘다.
  Future<void> close() async {
    _closed = true;
    await _running;
    await source.close();
  }

  bool _closed = false;

  Future<void> _runSync() async {
    status.value = const SyncStatus(syncing: true);
    try {
      await _retryPendingActions();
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
    if (_closed) return;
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
      if (_closed) return;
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

  /// [start] 이상 [end] 미만에 받은 메일을 한 번 조회한다.
  Future<List<Message>> messagesBetween(
    DateTime start,
    DateTime end, [
    MailFilter filter = const MailFilter(),
  ]) => db.watchMessagesBetween(accountId, start, end, filter).first;

  /// [targets]에 [action]을 실행한다.
  ///
  /// 화면에 바로 보이도록 로컬 DB를 먼저 바꾸고 메일 서비스에 요청한다.
  /// 요청이 실패하면 로컬 DB를 되돌리고 예외를 다시 던진다.
  /// 바뀔 메일이 없으면 null을 돌려준다.
  Future<AppliedAction?> applyAction(
    List<Message> targets,
    MailAction action,
  ) async {
    final ids = [
      for (final m in targets)
        if (m.inInbox &&
            switch (action) {
              MailAction.markRead => m.isUnread,
              MailAction.markUnread => !m.isUnread,
              MailAction.archive || MailAction.trash => true,
            })
          m.id,
    ];
    if (ids.isEmpty) return null;
    final applied = AppliedAction(action, ids);
    await _run(applied, undo: false);
    return applied;
  }

  /// [applied]를 되돌린다. 실패하면 되돌리기 전 상태로 두고 예외를 던진다.
  Future<void> undoAction(AppliedAction applied) => _run(applied, undo: true);

  Future<void> _run(AppliedAction applied, {required bool undo}) async {
    await _setLocal(applied, undone: undo);
    // 요청 도중 앱이 꺼져도 다음 동기화 때 다시 보낼 수 있게 기록해 둔다.
    final pendingId = await db
        .into(db.pendingActions)
        .insert(
          PendingActionsCompanion.insert(
            accountId: accountId,
            type: '${undo ? 'undo' : 'apply'}:${applied.action.name}',
            messageIds: jsonEncode(applied.messageIds),
            createdAt: DateTime.now().millisecondsSinceEpoch,
            status: 'pending',
          ),
        );
    try {
      if (undo) {
        await source.undoAction(applied.messageIds, applied.action);
      } else {
        await source.applyAction(applied.messageIds, applied.action);
      }
    } catch (_) {
      await _setLocal(applied, undone: !undo);
      rethrow;
    } finally {
      await (db.delete(
        db.pendingActions,
      )..where((p) => p.id.equals(pendingId))).go();
    }
  }

  Future<void> _setLocal(AppliedAction applied, {required bool undone}) {
    return switch (applied.action) {
      MailAction.markRead || MailAction.markUnread => db.setFlags(
        accountId,
        applied.messageIds,
        isUnread: (applied.action == MailAction.markUnread) != undone,
      ),
      MailAction.archive || MailAction.trash => db.setFlags(
        accountId,
        applied.messageIds,
        inInbox: undone,
      ),
    };
  }

  /// 지난 실행에서 메일 서비스에 보내다 만 동작을 다시 보낸다.
  Future<void> _retryPendingActions() async {
    final pending =
        await (db.select(db.pendingActions)
              ..where((p) => p.accountId.equals(accountId))
              ..orderBy([(p) => OrderingTerm.asc(p.id)]))
            .get();
    for (final row in pending) {
      final parts = row.type.split(':');
      final action = MailAction.values.byName(parts[1]);
      final ids = (jsonDecode(row.messageIds) as List).cast<String>();
      try {
        if (parts[0] == 'undo') {
          await source.undoAction(ids, action);
        } else {
          await source.applyAction(ids, action);
        }
      } on AuthRequiredException {
        rethrow;
      } catch (_) {
        // 다시 보내도 실패하는 동작이 동기화를 계속 막지 않도록 기록을 지운다.
      }
      await (db.delete(
        db.pendingActions,
      )..where((p) => p.id.equals(row.id))).go();
    }
  }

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

  /// 메일 한 통의 현재 상태. 기기에서 지워지면 null.
  Stream<Message?> watchMessage(String messageId) =>
      db.watchMessage(accountId, messageId);

  /// 답장이나 전달의 바탕이 될 원본 메일을 모은다.
  Future<QuotedMail> loadForQuote(Message message) async {
    final (body, headers) = await (
      loadBody(message.id),
      source.fetchHeaders(message.id),
    ).wait;
    return QuotedMail(
      from: MailAddress(message.senderEmail, message.senderName),
      subject: message.subject,
      text: body.text,
      at: DateTime.fromMillisecondsSinceEpoch(message.receivedAt),
      headers: headers,
      threadId: message.threadId,
    );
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
