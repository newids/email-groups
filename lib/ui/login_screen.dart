import 'package:material_ui/material_ui.dart';

import 'session_scope.dart';

/// 계정을 고르는 첫 화면.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  bool _busy = false;
  String? _error;

  Future<void> _signIn() async {
    final session = SessionScope.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await session.signInWithGoogle();
    } catch (error) {
      if (mounted) setState(() => _error = '로그인하지 못했습니다.\n$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final session = SessionScope.of(context);
    final auth = session.auth;

    final String? unavailable = !auth.isSupported
        ? '이 기기에서는 Google 로그인을 지원하지 않습니다.'
        : !auth.isConfigured
        ? '이 빌드에는 Google 클라이언트 ID가 들어 있지 않습니다. '
              'docs/GMAIL_SETUP.md를 참고해 다시 빌드해 주세요.'
        : null;
    final waitingForBrowser = _busy && auth.canCancelSignIn;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(Icons.mail_outline, size: 48, color: scheme.primary),
                  const SizedBox(height: 16),
                  Text(
                    '메일 묶어보기',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '받은 메일을 수신일별, 발신자별로\n묶어서 보여줍니다.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 32),
                  FilledButton(
                    onPressed: unavailable != null || _busy ? null : _signIn,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(_busy ? '로그인하는 중' : 'Google 계정으로 로그인'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (waitingForBrowser)
                    OutlinedButton(
                      onPressed: auth.cancelSignIn,
                      child: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Text('로그인 취소'),
                      ),
                    )
                  else
                    OutlinedButton(
                      onPressed: _busy ? null : session.useSampleData,
                      child: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Text('샘플 데이터로 둘러보기'),
                      ),
                    ),
                  const SizedBox(height: 16),
                  Text(
                    _error ??
                        unavailable ??
                        (waitingForBrowser
                            ? '브라우저에서 로그인을 끝내면 이 화면이 바뀝니다.'
                            : '메일은 이 기기에만 저장하며 다른 서버로 보내지 않습니다.'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: _error != null
                          ? scheme.error
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
