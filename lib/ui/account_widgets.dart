import 'package:material_ui/material_ui.dart';

import '../accounts/mail_account.dart';
import '../accounts/mail_providers.dart';
import 'add_account_screen.dart';
import 'mail_actions.dart';
import 'session_scope.dart';
import 'widgets.dart';

/// 메일 서비스 표시가 붙은 계정 아이콘.
class AccountAvatar extends StatelessWidget {
  const AccountAvatar(this.account, {super.key, this.radius = 18});

  final MailAccount account;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        SenderAvatar(email: account.email, name: account.email, radius: radius),
        Positioned(
          right: -4,
          bottom: -4,
          child: Container(
            width: 18,
            height: 18,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: scheme.surface,
              shape: BoxShape.circle,
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: Text(
              providerById(account.providerId).badge,
              style: TextStyle(
                fontSize: 10,
                height: 1,
                fontWeight: FontWeight.w700,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 계정을 바꾼다. 열지 못하면 안내를 띄운다.
Future<void> _select(BuildContext context, MailAccount account) async {
  final session = SessionScope.of(context);
  final messenger = ScaffoldMessenger.of(context);
  try {
    await session.select(account.id);
  } catch (error) {
    messenger.showSnackBar(SnackBar(content: Text('계정을 열지 못했습니다.\n$error')));
  }
}

/// 왼쪽 사이드바 위쪽의 계정 목록.
class AccountRail extends StatelessWidget {
  const AccountRail({super.key});

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      children: [
        for (final account in session.accounts)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Tooltip(
              message: account.email,
              child: Semantics(
                selected: account.id == session.active?.id,
                button: true,
                child: Material(
                  color: account.id == session.active?.id
                      ? scheme.secondaryContainer
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: account.id == session.active?.id
                        ? null
                        : () => _select(context, account),
                    onSecondaryTapDown: (details) =>
                        _showMenu(context, details.globalPosition, account),
                    child: SizedBox(
                      width: 68,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
                        child: Column(
                          children: [
                            AccountAvatar(account),
                            const SizedBox(height: 8),
                            Text(
                              account.email.split('@').first,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontWeight: account.id == session.active?.id
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        IconButton(
          tooltip: '계정 추가',
          icon: const Icon(Icons.add),
          onPressed: () => showAddAccount(context),
        ),
        const SizedBox(width: 48, child: Divider(height: 16)),
      ],
    );
  }

  Future<void> _showMenu(
    BuildContext context,
    Offset position,
    MailAccount account,
  ) async {
    final remove = await showMenu<bool>(
      context: context,
      position: menuPosition(context, position),
      items: const [
        PopupMenuItem(
          value: true,
          height: 40,
          child: MenuLabel(Icons.logout, '계정 빼기'),
        ),
      ],
    );
    if (remove == true && context.mounted) {
      await confirmRemoveAccount(context, account);
    }
  }
}

/// 좁은 화면의 제목 줄에 두는 계정 버튼. 누르면 계정 목록을 띄운다.
class AccountButton extends StatelessWidget {
  const AccountButton({super.key});

  @override
  Widget build(BuildContext context) {
    final active = SessionScope.of(context).active;
    if (active == null) return const SizedBox.shrink();
    return IconButton(
      tooltip: '계정 선택',
      onPressed: () => showAccountSheet(context),
      icon: AccountAvatar(active, radius: 15),
    );
  }
}

/// 계정을 고르거나 추가하는 시트.
Future<void> showAccountSheet(BuildContext context) async {
  final session = SessionScope.of(context);
  final choice = await showModalBottomSheet<Object>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 480),
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetTitle('메일 계정'),
            for (final account in session.accounts)
              ListTile(
                leading: AccountAvatar(account),
                title: Text(account.email),
                subtitle: Text(providerById(account.providerId).name),
                selected: account.id == session.active?.id,
                trailing: account.id == session.active?.id
                    ? const Icon(Icons.check)
                    : null,
                onTap: () => Navigator.of(context).pop(account),
              ),
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('계정 추가'),
              onTap: () => Navigator.of(context).pop('add'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    ),
  );
  if (!context.mounted) return;
  if (choice is MailAccount) {
    if (choice.id != session.active?.id) await _select(context, choice);
  } else if (choice != null) {
    await showAddAccount(context);
  }
}

/// 확인을 받고 계정을 앱에서 뺀다.
Future<void> confirmRemoveAccount(
  BuildContext context,
  MailAccount account,
) async {
  final session = SessionScope.of(context);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('계정 빼기'),
      content: Text(
        '${account.email} 계정을 이 앱에서 뺍니다. 이 기기에 저장한 메일 목록과 '
        '로그인 정보를 지우며, 메일 서버의 메일은 그대로 남습니다.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('빼기'),
        ),
      ],
    ),
  );
  if (confirmed == true) await session.remove(account.id);
}
