import 'dart:async';

import 'package:drift/native.dart';
import 'package:email_groups/ai/ai_provider.dart';
import 'package:email_groups/app.dart';
import 'package:email_groups/auth/session_controller.dart';
import 'package:email_groups/data/database.dart';
import 'package:email_groups/data/fake_mail_source.dart';
import 'package:email_groups/data/mail_repository.dart';
import 'package:email_groups/settings/preferences.dart';
import 'package:email_groups/ui/swipe_area.dart';
import 'package:email_groups/ui/widgets.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeAi implements AiProvider {
  final List<AiRequest> requests = [];
  StreamController<String>? current;

  @override
  int get inputLimit => 8000;

  @override
  Stream<String> complete(AiRequest request) {
    requests.add(request);
    return (current = StreamController<String>()).stream;
  }

  @override
  Future<List<String>> listModels() async => ['fake'];
}

void main() {
  final now = DateTime(2026, 12, 21, 15);
  late AppDatabase db;
  late MailRepository repository;
  late SessionController session;
  const phone = Size(400, 860);

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<List<Message>> start(
    WidgetTester tester, {
    Size size = phone,
    int count = 3000,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    db = AppDatabase(NativeDatabase.memory());
    repository = MailRepository(
      db: db,
      source: FakeMailSource(messageCount: count, now: now),
    );
    session = SessionController.withRepository(repository);
    await tester.runAsync(repository.syncInitial);
    await tester.pumpWidget(EmailGroupsApp(session: session, now: () => now));
    await settle(tester);
    return (await tester.runAsync(
      () => repository.watchMessagesOfDay(now).first,
    ))!;
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(db.close);
  }

  Future<Message> reload(WidgetTester tester, Message m) async =>
      (await tester.runAsync(() => repository.watchMessage(m.id).first))!;

  Iterable<Message> singles(List<Message> today) => today.where(
    (m) => today.where((o) => o.senderEmail == m.senderEmail).length == 1,
  );

  Finder rowOf(Message m) =>
      find.byWidgetPredicate((w) => w is MessageRow && w.message.id == m.id);

  /// 손을 멈춘 뒤 떼어 튕기는 속도가 생기지 않게 민다.
  Future<void> swipe(
    WidgetTester tester,
    Finder row,
    double dx, {
    double from = 200,
    PointerDeviceKind kind = PointerDeviceKind.touch,
  }) async {
    final y = tester.getCenter(row).dy;
    final gesture = await tester.startGesture(Offset(from, y), kind: kind);
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(Offset(dx / 10, 0));
      await tester.pump(const Duration(milliseconds: 30));
    }
    await tester.pump(const Duration(milliseconds: 200));
    await gesture.up();
    await settle(tester);
  }

  testWidgets('왼쪽으로 밀면 삭제, 오른쪽으로 밀면 읽음 표시가 바뀐다', (tester) async {
    final today = await start(tester);
    final message = singles(today).firstWhere((m) => m.isUnread);
    final row = rowOf(message);
    await tester.ensureVisible(row);
    await tester.pump();

    await swipe(tester, row, 180);
    expect((await reload(tester, message)).isUnread, isFalse);
    expect(row, findsOneWidget);

    // 짧게 밀거나, 화면 끝에서 시작하거나, 마우스로 끌면 아무 일도 없다.
    await swipe(tester, row, -110);
    await swipe(tester, row, -300, from: 390);
    await swipe(tester, row, -180, kind: PointerDeviceKind.mouse);
    await tester.fling(row, const Offset(-100, 0), 3000);
    await settle(tester);
    expect((await reload(tester, message)).inInbox, isTrue);
    expect(find.text('삭제'), findsNothing);

    await swipe(tester, row, -180);
    expect((await reload(tester, message)).inInbox, isFalse);
    expect(row, findsNothing);
    await finish(tester);
  });

  testWidgets('이어서 밀어 지운 메일은 한 번에 되돌린다', (tester) async {
    final today = await start(tester);
    final targets = singles(today).take(2).toList();
    for (final message in targets) {
      await tester.ensureVisible(rowOf(message));
      await tester.pump();
      await swipe(tester, rowOf(message), -180);
    }
    expect(find.text('메일 2통을 휴지통으로 옮겼습니다.'), findsOneWidget);
    await tester.tap(find.text('실행 취소'));
    await settle(tester);
    for (final message in targets) {
      expect((await reload(tester, message)).inInbox, isTrue);
    }
    await finish(tester);
  });

  testWidgets('실행 취소 안내는 6초 뒤에 닫힌다', (tester) async {
    final today = await start(tester);
    await swipe(tester, rowOf(singles(today).first), -180);
    expect(find.text('실행 취소'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('실행 취소'), findsNothing);
    await finish(tester);
  });

  testWidgets('설정에서 왼쪽 밀기를 바꾸고, 묶음도 밀 수 있다', (tester) async {
    final today = await start(tester);
    await tester.tap(find.text('설정'));
    await settle(tester);
    expect(find.text('삭제'), findsOneWidget);
    await tester.tap(find.text('왼쪽으로 밀기'));
    await settle(tester);
    await tester.tap(find.text('보관'));
    await settle(tester);
    expect(session.preferences.swipeLeft, SwipeAction.archive);
    await tester.tap(find.text('날짜별').last);
    await settle(tester);

    final email = today
        .map((m) => m.senderEmail)
        .firstWhere((e) => today.where((m) => m.senderEmail == e).length > 1);
    final group = find.byKey(ValueKey('group:$email'));
    await tester.ensureVisible(group);
    await tester.pump();
    final size = today.where((m) => m.senderEmail == email).length;
    final gesture = await tester.startGesture(tester.getCenter(group));
    await gesture.moveBy(const Offset(-30, 0));
    await gesture.moveBy(const Offset(-30, 0));
    await tester.pump();
    expect(find.text('보관 $size통'), findsOneWidget);
    await gesture.up();
    await settle(tester);
    expect(group, findsOneWidget);

    await swipe(tester, group, -180);
    expect(find.text('메일 $size통을 보관했습니다.'), findsOneWidget);
    expect(group, findsNothing);
    await finish(tester);
  });

  testWidgets('넓은 화면에서는 밀리지 않는다', (tester) async {
    await start(tester, size: const Size(1400, 900));
    expect(find.byType(SwipeArea), findsNothing);
    await finish(tester);
  });

  testWidgets('동의를 받은 뒤 묶음을 요약하고, 번호로 원본을 연다', (tester) async {
    final today = await start(tester, size: const Size(1400, 900), count: 300);
    final ai = _FakeAi();
    session.preferences.testProvider = ai;
    await tester.tap(find.byTooltip('묶음 정리').last);
    await settle(tester);
    await tester.tap(find.text('AI로 요약'));
    await settle(tester);
    expect(find.textContaining('api.anthropic.com'), findsOneWidget);
    expect(ai.requests, isEmpty);
    await tester.tap(find.text('취소'));
    await settle(tester);
    expect(ai.requests, isEmpty);

    await tester.tap(find.byTooltip('묶음 정리').last);
    await settle(tester);
    await tester.tap(find.text('AI로 요약'));
    await settle(tester);
    await tester.tap(find.text('동의'));
    await settle(tester);
    expect(ai.requests.single.prompt, contains(today.first.subject));
    expect(find.text('메일 ${today.length}통을 요약합니다.'), findsOneWidget);
    ai.current!.add('- 확인할 메일이 있습니다 [1] [99]');
    unawaited(ai.current!.close());
    await settle(tester);
    expect(find.textContaining('[99]', findRichText: true), findsNothing);
    await tester.tapOnText(find.textRange.ofSubstring('[1]'));
    await settle(tester);
    expect(find.text('오늘 요약'), findsNothing);
    expect(find.byTooltip('답장'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('AI 초안은 본문 앞에만 들어가고, 오류가 나면 쓰던 글로 돌아간다', (tester) async {
    final today = await start(tester, size: const Size(1400, 900), count: 300);
    final ai = _FakeAi();
    session.preferences.testProvider = ai;
    await tester.runAsync(
      () => session.preferences.setAiAllowed(session.active!.id, true),
    );
    await tester.tap(find.text(singles(today).first.subject).first);
    await settle(tester);
    await tester.tap(find.byTooltip('답장'));
    await settle(tester);
    EditableText field(int i) =>
        tester.widgetList<EditableText>(find.byType(EditableText)).toList()[i];
    final count = find.byType(EditableText).evaluate().length;
    String body() => field(count - 1).controller.text;
    final to = field(count - 4).controller.text;
    final original = body();

    Future<void> ask(String direction) async {
      await tester.tap(find.byTooltip('AI로 초안 쓰기'));
      await settle(tester);
      await tester.enterText(
        find.widgetWithText(TextField, '답장 방향'),
        direction,
      );
      await tester.tap(find.text('초안 쓰기'));
      await settle(tester);
    }

    await ask('금요일 제안');
    expect(ai.requests.last.prompt, contains('답장 방향: 금요일 제안'));
    ai.current!.add('안녕하세요.');
    unawaited(ai.current!.close());
    await settle(tester);
    expect(body(), '안녕하세요.$original');
    expect(field(count - 4).controller.text, to);

    // 다시 쓰면 앞의 초안을 바꾼다.
    await ask('짧게');
    ai.current!.add('네.');
    unawaited(ai.current!.close());
    await settle(tester);
    expect(body(), '네.$original');

    await ask('');
    ai.current!.add('쓰다 만 글');
    ai.current!.addError(const AiException('모델 오류'));
    unawaited(ai.current!.close());
    await settle(tester);
    expect(body(), '네.$original');
    expect(find.text('모델 오류'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('일정용 복사는 처음에 안내하고 받은 시각을 넣는다', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    final today = await start(tester, size: const Size(1400, 900), count: 300);
    final message = singles(today).first;
    Future<void> copy() async {
      await tester.tap(
        find.text(message.subject).first,
        buttons: kSecondaryMouseButton,
      );
      await settle(tester);
      await tester.tap(find.text('일정용으로 복사'));
      await settle(tester);
    }

    await copy();
    expect(copied, isNull);
    await tester.tap(find.text('복사'));
    await settle(tester);
    expect(copied, startsWith('[메일] ${message.subject}\n'));
    expect(copied, contains('받은 시각: 2026-12-21'));
    copied = null;
    await copy();
    expect(copied, isNotNull);
    await finish(tester);
  });
}
