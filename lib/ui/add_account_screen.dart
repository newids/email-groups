import 'package:material_ui/material_ui.dart';

import '../accounts/mail_account.dart';
import '../accounts/mail_providers.dart';
import '../data/imap/imap_connection.dart';
import '../data/mail_source.dart';
import '../domain/compose.dart';
import 'session_scope.dart';

/// 계정 추가 화면을 연다.
Future<void> showAddAccount(BuildContext context) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    fullscreenDialog: true,
    builder: (_) => const _AddAccountScreen(),
  ),
);

/// 로그인이 만료된 계정에 다시 로그인한다.
Future<void> showSignInAgain(BuildContext context, MailAccount account) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => account.kind == AccountKind.imap
            ? ImapAccountScreen(
                provider: providerById(account.providerId),
                existing: account,
              )
            : _AddAccountScreen(only: providerById(account.providerId)),
      ),
    );

class _AddAccountScreen extends StatelessWidget {
  const _AddAccountScreen({this.only});

  final MailProvider? only;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(only == null ? '메일 계정 추가' : '다시 로그인')),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: ProviderList(
                only: only,
                onAdded: () => Navigator.of(context).pop(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 연결할 메일 서비스를 고르는 목록.
class ProviderList extends StatefulWidget {
  const ProviderList({super.key, this.onAdded, this.only});

  /// 계정을 추가한 뒤에도 이 화면이 남아 있으면 부른다.
  final VoidCallback? onAdded;

  /// 지정하면 이 서비스만 보여준다. 다시 로그인할 때 쓴다.
  final MailProvider? only;

  @override
  State<ProviderList> createState() => _ProviderListState();
}

class _ProviderListState extends State<ProviderList> {
  MailProvider? _busy;
  String? _error;

  Future<void> _pick(MailProvider provider) async {
    if (!provider.kind.usesOAuth) {
      final added = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => ImapAccountScreen(provider: provider),
        ),
      );
      if (added == true && mounted) widget.onAdded?.call();
      return;
    }
    final session = SessionScope.of(context);
    setState(() {
      _busy = provider;
      _error = null;
    });
    try {
      final added = await session.addWithSignIn(provider);
      if (added && mounted) widget.onAdded?.call();
    } catch (error) {
      if (mounted) setState(() => _error = '로그인하지 못했습니다.\n$error');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final session = SessionScope.of(context);
    final providers = widget.only == null ? mailProviders : [widget.only!];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          shape: RoundedRectangleBorder(
            side: BorderSide(color: scheme.outlineVariant),
            borderRadius: BorderRadius.circular(12),
          ),
          clipBehavior: Clip.antiAlias,
          color: scheme.surface,
          child: Column(
            children: [
              for (final (index, provider) in providers.indexed) ...[
                if (index > 0) const Divider(),
                _tile(
                  provider,
                  // 다시 로그인할 때는 이미 있는 계정이라 개수 제한을 보지 않는다.
                  widget.only != null
                      ? null
                      : session.unavailableReason(provider.kind),
                ),
              ],
            ],
          ),
        ),
        if (_busy != null) ...[
          const SizedBox(height: 16),
          Text(
            '브라우저에서 로그인을 끝내면 이 화면이 바뀝니다.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          if (session.canCancelSignIn)
            TextButton(
              onPressed: session.cancelSignIn,
              child: const Text('로그인 취소'),
            ),
        ],
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(
              error,
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.error),
            ),
          ),
      ],
    );
  }

  Widget _tile(MailProvider provider, String? unavailable) {
    final busy = _busy?.id == provider.id;
    final description =
        unavailable ??
        switch (provider.kind) {
          AccountKind.google ||
          AccountKind.microsoft => provider.help ?? 'Google 로그인으로 연결',
          _ when provider.id == 'custom' => '서버 주소를 직접 입력',
          _ => 'IMAP으로 연결 (${provider.passwordLabel})',
        };
    return ListTile(
      leading: CircleAvatar(
        radius: 16,
        child: Text(
          provider.badge,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
        ),
      ),
      title: Text(provider.name),
      subtitle: Text(description),
      enabled: unavailable == null && _busy == null,
      trailing: busy
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.chevron_right),
      onTap: () => _pick(provider),
    );
  }
}

/// 비밀번호로 연결하는 메일 계정의 정보를 입력한다.
class ImapAccountScreen extends StatefulWidget {
  const ImapAccountScreen({super.key, required this.provider, this.existing});

  final MailProvider provider;

  /// 비밀번호만 다시 입력할 계정.
  final MailAccount? existing;

  @override
  State<ImapAccountScreen> createState() => _ImapAccountScreenState();
}

class _ImapAccountScreenState extends State<ImapAccountScreen> {
  final _form = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.existing?.email);
  final _password = TextEditingController();
  late final _user = TextEditingController(text: widget.existing?.imapUser);
  late final _imap = _ServerFields(
    widget.existing?.imap ??
        widget.provider.imap ??
        const ServerConfig('', 993),
  );
  late final _smtp = _ServerFields(
    widget.existing?.smtp ??
        widget.provider.smtp ??
        const ServerConfig('', 465),
  );
  bool _busy = false;
  String? _error;

  bool get _custom => widget.provider.imap == null;

  @override
  void dispose() {
    for (final controller in [_email, _password, _user]) {
      controller.dispose();
    }
    _imap.dispose();
    _smtp.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    if (!_form.currentState!.validate()) return;
    final session = SessionScope.of(context);
    final email = _email.text.trim();
    final user = _user.text.trim();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await session.addWithPassword(
        MailAccount(
          id: 'imap:${email.toLowerCase()}',
          kind: AccountKind.imap,
          providerId: widget.provider.id,
          email: email,
          imap: _imap.config,
          smtp: _smtp.config,
          imapUser: user.isEmpty ? null : user,
        ),
        _password.text,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = switch (error) {
          AuthRequiredException() =>
            '로그인하지 못했습니다. 메일 주소, 비밀번호, '
                '메일 서비스의 IMAP 사용 설정을 확인하세요.',
          MailConnectionException() => '$error',
          _ => '계정을 연결하지 못했습니다.\n$error',
        },
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final provider = widget.provider;
    const gap = SizedBox(height: 16);
    return Scaffold(
      appBar: AppBar(title: Text(provider.name)),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (provider.help case final help?) ...[
                      Text(help, style: theme.textTheme.bodyMedium),
                      gap,
                    ],
                    TextFormField(
                      controller: _email,
                      enabled: !_busy && widget.existing == null,
                      keyboardType: TextInputType.emailAddress,
                      autocorrect: false,
                      decoration: InputDecoration(
                        labelText: '메일 주소',
                        hintText: provider.domains.isEmpty
                            ? null
                            : 'name@${provider.domains.first}',
                        border: const OutlineInputBorder(),
                      ),
                      validator: (value) => isValidEmail((value ?? '').trim())
                          ? null
                          : '메일 주소를 입력하세요.',
                    ),
                    gap,
                    TextFormField(
                      controller: _password,
                      enabled: !_busy,
                      obscureText: true,
                      enableSuggestions: false,
                      autocorrect: false,
                      decoration: InputDecoration(
                        labelText: provider.passwordLabel,
                        border: const OutlineInputBorder(),
                      ),
                      onFieldSubmitted: _custom ? null : (_) => _connect(),
                      validator: (value) =>
                          (value ?? '').isEmpty ? '비밀번호를 입력하세요.' : null,
                    ),
                    gap,
                    if (_custom) ...[
                      TextFormField(
                        controller: _user,
                        enabled: !_busy,
                        autocorrect: false,
                        decoration: const InputDecoration(
                          labelText: '아이디 (메일 주소와 다를 때만)',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      gap,
                      _imap.build('받는 서버 (IMAP)', enabled: !_busy),
                      gap,
                      _smtp.build('보내는 서버 (SMTP)', enabled: !_busy),
                      gap,
                    ],
                    if (_error case final error?) ...[
                      Text(error, style: TextStyle(color: scheme.error)),
                      gap,
                    ],
                    FilledButton(
                      onPressed: _busy ? null : _connect,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(_busy ? '서버에 연결하는 중' : '연결'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '비밀번호는 이 기기에만 보관하고 메일 서버에 로그인할 때만 씁니다.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 서버 주소, 포트, 보안 방식을 입력하는 칸.
class _ServerFields {
  _ServerFields(ServerConfig initial)
    : _host = TextEditingController(text: initial.host),
      _port = TextEditingController(text: '${initial.port}'),
      _security = initial.security;

  final TextEditingController _host;
  final TextEditingController _port;
  ConnectionSecurity _security;

  ServerConfig get config =>
      ServerConfig(_host.text.trim(), int.parse(_port.text.trim()), _security);

  void dispose() {
    _host.dispose();
    _port.dispose();
  }

  Widget build(String label, {required bool enabled}) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextFormField(
        controller: _host,
        enabled: enabled,
        autocorrect: false,
        keyboardType: TextInputType.url,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
        ),
        validator: (value) =>
            RegExp(r'^[^\s/:@]+$').hasMatch((value ?? '').trim())
            ? null
            : '서버 주소를 입력하세요.',
      ),
      const SizedBox(height: 8),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: TextFormField(
              controller: _port,
              enabled: enabled,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '포트',
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                final port = int.tryParse((value ?? '').trim());
                return port != null && port > 0 && port < 65536
                    ? null
                    : '포트 번호를 입력하세요.';
              },
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: DropdownButtonFormField<ConnectionSecurity>(
              initialValue: _security,
              decoration: const InputDecoration(
                labelText: '보안',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(
                  value: ConnectionSecurity.tls,
                  child: Text('TLS'),
                ),
                DropdownMenuItem(
                  value: ConnectionSecurity.startTls,
                  child: Text('STARTTLS'),
                ),
              ],
              onChanged: enabled ? (value) => _security = value! : null,
            ),
          ),
        ],
      ),
    ],
  );
}
