import 'package:drift/native.dart';
import 'package:email_groups/data/database.dart';
import 'package:email_groups/data/fake_mail_source.dart';
import 'package:email_groups/data/mail_repository.dart';
import 'package:email_groups/domain/mail_message.dart';
import 'package:flutter_test/flutter_test.dart';

/// 요청을 기록하고, 원하면 실패하게 할 수 있는 시험용 소스.
class _RecordingSource extends FakeMailSource {
  _RecordingSource({required super.now}) : super(messageCount: 200);

  final List<String> calls = [];
  bool fail = false;

  @override
  Future<void> applyAction(List<String> messageIds, MailAction action) async {
    if (fail) throw StateError('연결 실패');
    calls.add('apply:${action.name}:${messageIds.length}');
    await super.applyAction(messageIds, action);
  }

  @override
  Future<void> undoAction(List<String> messageIds, MailAction action) async {
    if (fail) throw StateError('연결 실패');
    calls.add('undo:${action.name}:${messageIds.length}');
    await super.undoAction(messageIds, action);
  }
}

void main() {
  final now = DateTime(2026, 12, 21, 15);
  late AppDatabase db;
  late _RecordingSource source;
  late MailRepository repository;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    source = _RecordingSource(now: now);
    repository = MailRepository(db: db, source: source);
    await repository.syncInitial(
      since: now.subtract(const Duration(days: 400)),
    );
  });
  tearDown(() => db.close());

  Future<List<Message>> inbox() async {
    final all = await db.select(db.messages).get();
    return all.where((m) => m.inInbox).toList();
  }

  test('읽음 처리는 안 읽은 메일만 바꾸고, 실행 취소하면 그 메일만 되돌린다', () async {
    final before = await inbox();
    final unreadBefore = before.where((m) => m.isUnread).length;
    expect(unreadBefore, greaterThan(0));
    expect(unreadBefore, lessThan(before.length));

    final applied = await repository.applyAction(before, MailAction.markRead);
    expect(applied!.count, unreadBefore);
    expect((await inbox()).where((m) => m.isUnread), isEmpty);
    expect(source.calls, ['apply:markRead:$unreadBefore']);

    // 바뀔 메일이 없으면 요청도 보내지 않는다.
    expect(
      await repository.applyAction(await inbox(), MailAction.markRead),
      isNull,
    );
    expect(source.calls, hasLength(1));

    await repository.undoAction(applied);
    expect((await inbox()).where((m) => m.isUnread).length, unreadBefore);
    expect(source.calls.last, 'undo:markRead:$unreadBefore');
  });

  test('보관과 삭제는 받은편지함에서 빼고, 실행 취소하면 돌아온다', () async {
    final before = await inbox();
    final targets = before.take(30).toList();

    final archived = await repository.applyAction(targets, MailAction.archive);
    expect(archived!.count, 30);
    expect(await inbox(), hasLength(before.length - 30));

    await repository.undoAction(archived);
    expect(await inbox(), hasLength(before.length));

    final trashed = await repository.applyAction(
      (await inbox()).take(5).toList(),
      MailAction.trash,
    );
    expect(trashed!.action, MailAction.trash);
    expect(await inbox(), hasLength(before.length - 5));

    // 다시 받아도 지운 메일은 돌아오지 않는다.
    await repository.resetAndSync();
    expect(await db.messageCount('fake'), lessThan(before.length));
  });

  test('요청이 실패하면 화면에 먼저 반영한 변경을 되돌린다', () async {
    final before = await inbox();
    source.fail = true;
    await expectLater(
      repository.applyAction(before.take(10).toList(), MailAction.archive),
      throwsStateError,
    );
    expect(await inbox(), hasLength(before.length));
    expect(await db.select(db.pendingActions).get(), isEmpty);

    source.fail = false;
    final applied = await repository.applyAction(
      before.take(10).toList(),
      MailAction.archive,
    );
    source.fail = true;
    await expectLater(repository.undoAction(applied!), throwsStateError);
    expect(await inbox(), hasLength(before.length - 10));
  });

  test('보내다 만 동작은 다음 동기화 때 다시 보낸다', () async {
    await db
        .into(db.pendingActions)
        .insert(
          PendingActionsCompanion.insert(
            accountId: 'fake',
            type: 'apply:archive',
            messageIds: '["fake-1","fake-2"]',
            createdAt: 0,
            status: 'pending',
          ),
        );
    await repository.sync();
    expect(repository.status.value.error, isNull);
    expect(source.calls, ['apply:archive:2']);
    expect(await db.select(db.pendingActions).get(), isEmpty);
  });
}
