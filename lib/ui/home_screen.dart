import 'package:material_ui/material_ui.dart';

import '../data/mail_repository.dart';
import '../data/mail_source.dart';
import '../domain/mail_message.dart';
import 'account_widgets.dart';
import 'add_account_screen.dart';
import 'date_tab.dart';
import 'filter_bar.dart';
import 'pane_scope.dart';
import 'repository_scope.dart';
import 'sender_tab.dart';
import 'session_scope.dart';
import 'settings_tab.dart';
import 'wide_home.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _index = 0;
  final _filter = ValueNotifier(const MailFilter());
  MailRepository? _repository;
  Stream<int>? _count;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_repository == null) {
      final repository = RepositoryScope.of(context).repository;
      _repository = repository;
      _count = repository.watchMessageCount();
      // 앱을 열 때마다 서버와 맞춘다. 결과는 status로 전달된다.
      repository.sync();
    }
  }

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final repository = _repository!;
    return ValueListenableBuilder<SyncStatus>(
      valueListenable: repository.status,
      builder: (context, status, _) => StreamBuilder<int>(
        stream: _count,
        builder: (context, snapshot) {
          final count = snapshot.data;
          // 보여줄 메일이 아직 없으면 전체 화면으로 진행 상황이나 오류를 알린다.
          if (count == null || (count == 0 && status.syncing)) {
            return Scaffold(
              body: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 16),
                    const Text('메일 목록을 불러오는 중입니다'),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () => showAccountSheet(context),
                      child: const Text('계정 선택'),
                    ),
                  ],
                ),
              ),
            );
          }
          if (count == 0 && status.error != null) {
            return _SyncErrorScreen(
              error: status.error!,
              onRetry: repository.sync,
            );
          }
          final wide = MediaQuery.sizeOf(context).width >= wideLayoutBreakpoint;
          final banner = status.syncing
              ? const LinearProgressIndicator(minHeight: 2)
              : status.error != null
              ? _SyncErrorBar(error: status.error!, onRetry: repository.sync)
              : null;
          if (wide) {
            return Scaffold(
              body: SafeArea(
                child: Column(
                  children: [
                    ?banner,
                    Expanded(child: WideHome(filter: _filter)),
                  ],
                ),
              ),
            );
          }
          return Scaffold(
            body: SafeArea(
              bottom: false,
              child: Column(
                children: [
                  ?banner,
                  Expanded(
                    child: FilterScope(
                      filter: _filter,
                      child: IndexedStack(
                        index: _index,
                        children: const [DateTab(), SenderTab(), SettingsTab()],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            bottomNavigationBar: NavigationBar(
              selectedIndex: _index,
              onDestinationSelected: (i) => setState(() => _index = i),
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.calendar_today_outlined),
                  selectedIcon: Icon(Icons.calendar_today),
                  label: '날짜별',
                ),
                NavigationDestination(
                  icon: Icon(Icons.people_outline),
                  selectedIcon: Icon(Icons.people),
                  label: '발신자별',
                ),
                NavigationDestination(
                  icon: Icon(Icons.settings_outlined),
                  selectedIcon: Icon(Icons.settings),
                  label: '설정',
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

String _describe(Object error) => error is AuthRequiredException
    ? '로그인이 만료되었거나 거절되었습니다. 다시 로그인해 주세요.'
    : '메일을 불러오지 못했습니다.\n$error';

class _SyncErrorScreen extends StatelessWidget {
  const _SyncErrorScreen({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final account = SessionScope.of(context).active!;
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_describe(error), textAlign: TextAlign.center),
              const SizedBox(height: 16),
              if (error is AuthRequiredException)
                FilledButton(
                  onPressed: () => showSignInAgain(context, account),
                  child: const Text('다시 로그인'),
                )
              else
                FilledButton(onPressed: onRetry, child: const Text('다시 시도')),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => showAccountSheet(context),
                child: const Text('계정 선택'),
              ),
              TextButton(
                onPressed: () => confirmRemoveAccount(context, account),
                child: const Text('이 계정 빼기'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SyncErrorBar extends StatelessWidget {
  const _SyncErrorBar({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                _describe(error),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: scheme.onErrorContainer),
              ),
            ),
            if (error is AuthRequiredException)
              TextButton(
                onPressed: () =>
                    showSignInAgain(context, SessionScope.of(context).active!),
                child: const Text('다시 로그인'),
              )
            else
              TextButton(onPressed: onRetry, child: const Text('다시 시도')),
          ],
        ),
      ),
    );
  }
}
