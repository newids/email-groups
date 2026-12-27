import 'package:material_ui/material_ui.dart';

import '../accounts/mail_providers.dart';
import '../ai/claude_provider.dart';
import '../data/mail_repository.dart';
import '../settings/preferences.dart';
import 'account_widgets.dart';
import 'add_account_screen.dart';
import 'ai_settings_screen.dart';
import 'ai_widgets.dart';
import 'pane_scope.dart';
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
    final preferences = session.preferences;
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
              // 넓은 화면에서는 밀기 대신 마우스와 단축키를 쓴다.
              if (MediaQuery.sizeOf(context).width < wideLayoutBreakpoint) ...[
                const _SectionTitle('메일을 옆으로 밀 때'),
                _SwipeTile(
                  title: '오른쪽으로 밀기',
                  icon: Icons.arrow_forward,
                  value: preferences.swipeRight,
                  onChanged: preferences.setSwipeRight,
                ),
                _SwipeTile(
                  title: '왼쪽으로 밀기',
                  icon: Icons.arrow_back,
                  value: preferences.swipeLeft,
                  onChanged: preferences.setSwipeLeft,
                ),
                const Divider(),
              ],
              const _SectionTitle('AI'),
              ListTile(
                leading: const Icon(Icons.auto_awesome_outlined),
                title: const Text('AI 설정'),
                subtitle: Text(_aiLabel(preferences)),
                onTap: () => showPanel(context, const AiSettingsScreen()),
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

String _aiLabel(Preferences preferences) => switch (preferences.aiKind) {
  AiKind.claude =>
    preferences.hasApiKey
        ? 'API 키 · ${claudeModels[preferences.claudeModel]}'
        : '설정하지 않음',
  AiKind.local =>
    preferences.localModel == null
        ? '설정하지 않음'
        : '로컬 모델 · ${preferences.localModel} '
              '(${preferences.localAddress?.authority})',
};

/// 한 방향으로 밀었을 때의 동작을 고르는 줄.
class _SwipeTile extends StatelessWidget {
  const _SwipeTile({
    required this.title,
    required this.icon,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final IconData icon;
  final SwipeAction value;
  final ValueChanged<SwipeAction> onChanged;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon),
    title: Text(title),
    subtitle: Text(value.label),
    onTap: () async {
      final choice = await showDialog<SwipeAction>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text(title),
          children: [
            for (final action in SwipeAction.values)
              ListTile(
                selected: action == value,
                title: Text(action.label),
                trailing: action == value ? const Icon(Icons.check) : null,
                onTap: () => Navigator.of(context).pop(action),
              ),
          ],
        ),
      );
      if (choice != null) onChanged(choice);
    },
  );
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
