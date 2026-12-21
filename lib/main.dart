import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'data/database.dart';
import 'data/fake_mail_source.dart';
import 'data/mail_repository.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Gmail 연결(1단계) 전까지는 샘플 데이터 소스를 쓴다.
  final repository = MailRepository(
    db: AppDatabase(),
    source: FakeMailSource(),
  );
  runApp(EmailGroupsApp(repository: repository));
}
