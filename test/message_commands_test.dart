import 'package:drift/native.dart';
import 'package:email_groups/app.dart';
import 'package:email_groups/auth/session_controller.dart';
import 'package:email_groups/data/database.dart';
import 'package:email_groups/data/fake_mail_source.dart';
import 'package:email_groups/data/mail_repository.dart';
import 'package:email_groups/ui/widgets.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final now = DateTime(2026, 12, 21, 15);
  late AppDatabase db;
  late MailRepository repository;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<List<Message>> start(
    WidgetTester tester,
    Size size, {
    int count = 300,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    db = AppDatabase(NativeDatabase.memory());
    repository = MailRepository(
      db: db,
      source: FakeMailSource(messageCount: count, now: now),
    );
    await tester.runAsync(repository.syncInitial);
    await tester.pumpWidget(
      EmailGroupsApp(
        session: SessionController.withRepository(repository),
        now: () => now,
      ),
    );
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

  Message single(List<Message> today) => today.firstWhere(
    (m) => today.where((o) => o.senderEmail == m.senderEmail).length == 1,
  );

  Finder highlighted(String subject) => find.ancestor(
    of: find.text(subject),
    matching: find.byWidgetPredicate((w) => w is SelectionTile && w.selected),
  );

  testWidgets('오른쪽 버튼 메뉴로 읽음 상태를 바꾸고 보관한다', (tester) async {
    final message = single(await start(tester, const Size(1400, 900)));
    await tester.tap(find.text(message.subject).first);
    await settle(tester);
    expect(highlighted(message.subject), findsOneWidget);

    // 열면 읽음이 되므로 메뉴에는 반대 동작이 나온다.
    await tester.tap(
      find.text(message.subject).first,
      buttons: kSecondaryMouseButton,
    );
    await settle(tester);
    for (final label in ['답장', '전체 답장', '전달', '보관', '삭제', '출력', '내보내기']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    await tester.tap(find.text('읽지 않음으로 표시'));
    await settle(tester);
    final row = await tester.runAsync(
      () => repository.watchMessage(message.id).first,
    );
    expect(row!.isUnread, isTrue);
    expect(find.byTooltip('읽음으로 표시'), findsOneWidget);

    // 열려 있는 메일을 목록에서 보관하면 상세 구획도 닫힌다.
    await tester.tap(
      find.text(message.subject).first,
      buttons: kSecondaryMouseButton,
    );
    await settle(tester);
    await tester.tap(find.text('보관'));
    await settle(tester);
    expect(find.text('메일을 고르면 여기에 내용이 나옵니다.'), findsOneWidget);
    expect(find.text(message.subject), findsNothing);
    await finish(tester);
  });

  testWidgets('묶음을 펼치면 연결선이 보이고, 접으면 묶음 줄에 열린 메일을 표시한다', (tester) async {
    final today = await start(tester, const Size(1400, 900), count: 3000);
    final group = today.firstWhere(
      (m) => today.where((o) => o.senderEmail == m.senderEmail).length > 1,
    );
    final size = today.where((m) => m.senderEmail == group.senderEmail).length;
    expect(find.byType(ThreadLine), findsNothing);
    await tester.tap(find.text(group.senderName).first);
    await settle(tester);
    expect(find.byType(ThreadLine), findsNWidgets(size + 1));

    await tester.tap(
      find
          .byType(MessageRow)
          .hitTestable()
          .at(
            tester
                .widgetList<MessageRow>(find.byType(MessageRow).hitTestable())
                .toList()
                .indexWhere((w) => w.message.id == group.id),
          ),
    );
    await settle(tester);
    expect(
      find.byWidgetPredicate((w) => w is SelectionTile && w.selected),
      findsOneWidget,
    );
    await tester.tap(find.byIcon(Icons.expand_less).first);
    await settle(tester);
    expect(find.byType(ThreadLine), findsNothing);
    expect(
      find.byWidgetPredicate((w) => w is SelectionTile && w.selected),
      findsOneWidget,
    );
    await finish(tester);
  });

  testWidgets('단축키로 답장을 열고, 샘플 계정에서는 보낼 수 없다', (tester) async {
    final message = single(await start(tester, const Size(1400, 900)));
    // 검색란에 초점이 있던 상태에서 메일을 열어도 단축키가 듣는다.
    await tester.tap(find.byType(TextField).first);
    await settle(tester);
    await tester.tap(find.text(message.subject).first);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await settle(tester);
    expect(find.text('받는 사람'), findsOneWidget);
    expect(find.textContaining(message.senderEmail), findsWidgets);
    expect(find.text('샘플 데이터에서는 메일을 보낼 수 없습니다.'), findsOneWidget);
    final send = tester.widget<ButtonStyleButton>(
      find.ancestor(
        of: find.text('보내기'),
        matching: find.bySubtype<ButtonStyleButton>(),
      ),
    );
    expect(send.onPressed, isNull);
    // 바로 쓸 수 있도록 본문 맨 앞에 커서가 있다.
    final focused = tester
        .widgetList<EditableText>(find.byType(EditableText))
        .singleWhere((w) => w.focusNode.hasFocus);
    expect(focused.controller.text, contains('작성:'));
    expect(focused.controller.selection.baseOffset, 0);
    await tester.tap(find.byTooltip('닫기').last);
    await settle(tester);
    expect(find.text('받는 사람'), findsNothing);
    await finish(tester);
  });

  testWidgets('900px 창과 휴대폰 너비에서도 버튼이 넘치지 않는다', (tester) async {
    final message = single(await start(tester, const Size(900, 700)));
    await tester.tap(find.text(message.subject).first);
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.byTooltip('더 보기'), findsOneWidget);
    expect(find.byTooltip('답장'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('휴대폰에서 길게 누르면 메뉴가 뜨고, 계정 버튼으로 계정을 고른다', (tester) async {
    final message = single(await start(tester, const Size(390, 844)));
    await tester.scrollUntilVisible(
      find.text(message.subject),
      200,
      scrollable: find.byType(Scrollable).hitTestable().last,
    );
    await tester.longPress(find.text(message.subject));
    await settle(tester);
    expect(find.text('답장'), findsOneWidget);
    expect(find.text('내보내기'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await settle(tester);

    await tester.tap(find.byTooltip('계정 선택').first);
    await settle(tester);
    expect(find.text('메일 계정'), findsWidgets);
    await tester.tap(find.text('계정 추가').last);
    await settle(tester);
    for (final name in ['Gmail', 'iCloud 메일', 'Outlook', '네이버 메일']) {
      expect(find.text(name), findsOneWidget, reason: name);
    }
    await tester.tap(find.text('iCloud 메일'));
    await settle(tester);
    await tester.tap(find.text('연결'));
    await settle(tester);
    expect(find.text('메일 주소를 입력하세요.'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await finish(tester);
  });
}
