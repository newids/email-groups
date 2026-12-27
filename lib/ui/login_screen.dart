import 'package:material_ui/material_ui.dart';

import 'add_account_screen.dart';
import 'session_scope.dart';

/// 연결한 계정이 없을 때 보이는 첫 화면.
class LoginScreen extends StatelessWidget {
  const LoginScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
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
                    '받은 메일을 수신일별, 발신자별로 묶어서 보여줍니다.\n'
                    '연결할 메일 계정을 고르세요.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 24),
                  const ProviderList(),
                  const SizedBox(height: 16),
                  OutlinedButton(
                    onPressed: SessionScope.of(context).useSampleData,
                    child: const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text('샘플 데이터로 둘러보기'),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '메일은 이 기기에만 저장합니다. AI 기능은 설정에서 켠 경우에만 쓰며, '
                    '그때 고른 AI 서버로 메일 내용을 보냅니다.',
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
    );
  }
}
