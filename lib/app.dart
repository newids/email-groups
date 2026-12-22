import 'package:material_ui/material_ui.dart';

import 'auth/session_controller.dart';
import 'ui/home_screen.dart';
import 'ui/login_screen.dart';
import 'ui/repository_scope.dart';
import 'ui/session_scope.dart';

class EmailGroupsApp extends StatelessWidget {
  const EmailGroupsApp({super.key, required this.session, this.now});

  final SessionController session;

  /// 시험에서 현재 시각을 고정할 때 쓴다.
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context) {
    return SessionScope(
      controller: session,
      child: ListenableBuilder(
        listenable: session,
        builder: (context, _) {
          final repository = session.repository;
          return MaterialApp(
            title: '메일 묶어보기',
            debugShowCheckedModeBanner: false,
            locale: const Locale('ko'),
            supportedLocales: const [Locale('ko'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: _theme(Brightness.light),
            darkTheme: _theme(Brightness.dark),
            // 계정이 바뀌면 열려 있던 화면을 모두 닫고 새로 시작한다.
            key: ValueKey(repository?.accountId),
            builder: (context, child) => repository == null
                ? child!
                : RepositoryScope(
                    repository: repository,
                    now: now ?? DateTime.now,
                    child: child!,
                  ),
            home: session.restoring
                ? const Scaffold(
                    body: Center(child: CircularProgressIndicator()),
                  )
                : repository == null
                ? const LoginScreen()
                : const HomeScreen(),
          );
        },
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
