import 'package:drift/native.dart';
import 'package:email_groups/app.dart';
import 'package:email_groups/auth/session_controller.dart';
import 'package:email_groups/data/database.dart';
import 'package:email_groups/data/fake_mail_source.dart';
import 'package:email_groups/data/mail_repository.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('날짜별 화면에서 발신자별 화면으로 이동한다', (tester) async {
    final now = DateTime(2026, 12, 21, 15);
    final db = AppDatabase(NativeDatabase.memory());
    final repository = MailRepository(
      db: db,
      source: FakeMailSource(messageCount: 300, now: now),
    );
    await tester.runAsync(repository.syncInitial);

    await tester.pumpWidget(
      EmailGroupsApp(
        session: SessionController.withRepository(repository),
        now: () => now,
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }

    expect(find.text('오늘'), findsOneWidget);

    await tester.tap(find.text('발신자별').last);
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    expect(find.text('최근 수신순'), findsOneWidget);
    expect(find.text('코드허브'), findsWidgets);

    // drift가 스트림 정리에 쓰는 타이머가 끝나도록 화면을 내리고 시간을 흘려보낸다.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(db.close);
  });
}
