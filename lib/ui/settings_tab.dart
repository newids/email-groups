import 'package:material_ui/material_ui.dart';

import '../accounts/mail_providers.dart';
import '../data/mail_repository.dart';
import 'account_widgets.dart';
import 'add_account_screen.dart';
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
              const _SectionTitle('메일 계정'),
              for (final account in session.accounts)
                ListTile(
                  leading: AccountAvatar(account),
                  title: Text(account.email),
                  subtitle: Text(
                    account.id == session.active?.id
                        ? '${providerById(account.providerId).name} · 보고 있는 계정'
                        : providerById(account.providerId).name,
                  ),
                  onTap: account.id == session.active?.id
                      ? null
                      : () => session.select(account.id),
                  trailing: IconButton(
                    tooltip: '계정 빼기',
                    icon: const Icon(Icons.logout),
                    onPressed: _busy
                        ? null
                        : () => confirmRemoveAccount(context, account),
                  ),
                ),
              ListTile(
                leading: const Icon(Icons.add),
                title: const Text('계정 추가'),
                onTap: () => showAddAccount(context),
              ),
              const Divider(),
              _SectionTitle(repository.accountLabel),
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
            ],
          ),
        ),
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Text(
      text,
      style: Theme.of(context).textTheme.labelLarge
          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}
