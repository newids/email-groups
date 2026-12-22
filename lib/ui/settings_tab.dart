import 'package:material_ui/material_ui.dart';

import '../data/mail_repository.dart';
import 'repository_scope.dart';
import 'session_scope.dart';
import 'widgets.dart';

class SettingsTab extends StatefulWidget {
  const SettingsTab({super.key});

  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<SettingsTab> {
  Stream<int>? _count;
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _count ??= RepositoryScope.of(context).repository.watchMessageCount();
  }

  Future<void> _resync(MailRepository repository) async {
    setState(() => _busy = true);
    try {
      await repository.resetAndSync();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final repository = RepositoryScope.of(context).repository;
    final session = SessionScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const TabHeader(title: '설정'),
        Expanded(
          child: ListView(
            children: [
              ListTile(
                leading: const Icon(Icons.account_circle_outlined),
                title: const Text('계정'),
                subtitle: Text(repository.accountLabel),
              ),
              StreamBuilder<int>(
                stream: _count,
                builder: (context, snapshot) => ListTile(
                  leading: const Icon(Icons.storage_outlined),
                  title: const Text('기기에 저장된 메일'),
                  subtitle: Text('${snapshot.data ?? 0}통'),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.history),
                title: const Text('동기화 기간'),
                subtitle: Text(
                  '최근 ${MailRepository.defaultSyncWindow.inDays}일',
                ),
              ),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.refresh),
                title: const Text('저장된 메일을 지우고 다시 불러오기'),
                enabled: !_busy,
                trailing: _busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : null,
                onTap: () => _resync(repository),
              ),
              ListTile(
                leading: const Icon(Icons.logout),
                title: Text(session.isSampleAccount ? '샘플 데이터 닫기' : '로그아웃'),
                subtitle: const Text('이 기기에 저장한 메일 목록도 함께 지웁니다'),
                enabled: !_busy,
                onTap: session.signOut,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
