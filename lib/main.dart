import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'auth/session_controller.dart';
import 'data/database.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final session = SessionController(db: AppDatabase())..restore();
  runApp(EmailGroupsApp(session: session));
}
