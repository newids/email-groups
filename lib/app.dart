import 'package:material_ui/material_ui.dart';

import 'data/mail_repository.dart';
import 'ui/home_screen.dart';
import 'ui/repository_scope.dart';

class EmailGroupsApp extends StatelessWidget {
  const EmailGroupsApp({super.key, required this.repository, this.now});

  final MailRepository repository;

  /// 시험에서 현재 시각을 고정할 때 쓴다.
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context) {
    return RepositoryScope(
      repository: repository,
      now: now ?? DateTime.now,
      child: MaterialApp(
        title: '메일 묶어보기',
        debugShowCheckedModeBanner: false,
        locale: const Locale('ko'),
        supportedLocales: const [Locale('ko'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        home: const HomeScreen(),
      ),
    );
  }

  ThemeData _theme(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF3B5BDB),
      brightness: brightness,
    );
    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      scaffoldBackgroundColor: scheme.surface,
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        space: 1,
        thickness: 1,
      ),
    );
  }
}
