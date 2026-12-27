import 'package:material_ui/material_ui.dart';

import '../ai/ai_provider.dart';
import '../ai/claude_provider.dart';
import '../ai/local_provider.dart';
import '../settings/preferences.dart';
import 'ai_widgets.dart';
import 'session_scope.dart';

/// AI 요청을 처리할 곳과 계정별 사용 여부를 정한다.
class AiSettingsScreen extends StatefulWidget {
  const AiSettingsScreen({super.key});

  @override
  State<AiSettingsScreen> createState() => _AiSettingsScreenState();
}

class _AiSettingsScreenState extends State<AiSettingsScreen> {
  final _key = TextEditingController();
  final _address = TextEditingController();
  late Preferences _preferences;
  bool _started = false;
  bool _checking = false;

  /// 마지막 확인 결과.
  String? _result;
  bool _failed = false;

  /// 모델 서버에서 받은 모델 이름.
  List<String> _localModels = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _preferences = SessionScope.of(context).preferences;
    if (_started) return;
    _started = true;
    _address.text = _preferences.localAddress?.toString() ?? '';
    if (_preferences.localModel case final model?) _localModels = [model];
  }

  @override
  void dispose() {
    _key.dispose();
    _address.dispose();
    super.dispose();
  }

  Future<void> _check(Future<String> Function() body) async {
    setState(() {
      _checking = true;
      _result = null;
    });
    String result;
    var failed = false;
    try {
      result = await body();
    } on FormatException catch (error) {
      result = error.message;
      failed = true;
    } on AiException catch (error) {
      result = error.message;
      failed = true;
    }
    if (!mounted) return;
    setState(() {
      _checking = false;
      _result = result;
      _failed = failed;
    });
  }

  /// 새로 적은 키는 확인된 뒤에만 저장한다.
  Future<void> _saveKey() => _check(() async {
    final key = _key.text.trim();
    if (key.isEmpty || key.contains(RegExp(r'[^\x21-\x7e]'))) {
      throw const FormatException('API 키를 입력하세요.');
    }
    await ClaudeProvider(
      apiKey: key,
      model: _preferences.claudeModel,
    ).listModels();
    await _preferences.setApiKey(key);
    _key.clear();
    return 'API 키를 확인하고 저장했습니다.';
  });

  Future<void> _connectLocal() => _check(() async {
    final address = parseLocalAddress(_address.text);
    final models = await LocalProvider(
      address: address,
      model: '',
    ).listModels();
    final current = _preferences.localModel;
    final model = models.contains(current) ? current : models.firstOrNull;
    await _preferences.setLocal(address, model);
    if (mounted) {
      setState(() => _localModels = models);
      _address.text = '$address';
    }
    if (models.isEmpty) {
      throw const FormatException('서버에 연결했지만 받아 둔 모델이 없습니다.');
    }
    return '서버에 연결했습니다. 모델 ${models.length}개를 쓸 수 있습니다.';
  });

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final note = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final cloud = _preferences.aiKind == AiKind.claude;
    const gap = SizedBox(height: 12);

    return Scaffold(
      appBar: AppBar(title: const Text('AI 설정')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              '메일 묶음을 요약하고 답장 초안을 쓸 때 사용할 모델을 정합니다. '
              '요청할 때만 메일 내용을 보내며, AI가 메일을 직접 보내거나 지우지는 않습니다.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            SegmentedButton<AiKind>(
              segments: const [
                ButtonSegment(value: AiKind.claude, label: Text('API 키')),
                ButtonSegment(value: AiKind.local, label: Text('로컬 모델')),
              ],
              selected: {_preferences.aiKind},
              onSelectionChanged: _checking
                  ? null
                  : (value) {
                      setState(() => _result = null);
                      _preferences.setAiKind(value.single);
                    },
            ),
            const SizedBox(height: 16),
            if (cloud) ...[
              DropdownButtonFormField<String>(
                initialValue: _preferences.claudeModel,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: '모델',
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final MapEntry(:key, :value) in claudeModels.entries)
                    DropdownMenuItem(value: key, child: Text(value)),
                ],
                onChanged: (v) => _preferences.setClaudeModel(v!),
              ),
              gap,
              TextField(
                controller: _key,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: _preferences.hasApiKey
                      ? '다른 API 키로 바꾸기'
                      : 'Claude API 키',
                  border: const OutlineInputBorder(),
                ),
                onSubmitted: (_) => _saveKey(),
              ),
              gap,
              Row(
                children: [
                  FilledButton(
                    onPressed: _checking ? null : _saveKey,
                    child: const Text('확인하고 저장'),
                  ),
                  const SizedBox(width: 8),
                  if (_preferences.hasApiKey)
                    TextButton(
                      onPressed: _checking
                          ? null
                          : () {
                              _preferences.setApiKey(null);
                              setState(() => _result = null);
                            },
                      child: const Text('저장된 키 지우기'),
                    ),
                ],
              ),
              gap,
              Text(
                '키는 Claude Console(platform.claude.com)에서 발급하며, 사용한 만큼 '
                '그 계정에 요금이 청구됩니다. 키는 이 기기에만 저장합니다. '
                'Claude Opus 5.6은 보낸 내용을 Anthropic이 30일 동안 보관하는 '
                '조건으로 제공됩니다.',
                style: note,
              ),
            ] else ...[
              TextField(
                controller: _address,
                autocorrect: false,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: '서버 주소',
                  hintText: 'my-mac:11434',
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (_) => _connectLocal(),
              ),
              gap,
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton(
                  onPressed: _checking ? null : _connectLocal,
                  child: const Text('연결하고 모델 찾기'),
                ),
              ),
              if (_localModels.isNotEmpty) ...[
                gap,
                DropdownButtonFormField<String>(
                  key: ValueKey(_localModels.join('\n')),
                  initialValue: _localModels.contains(_preferences.localModel)
                      ? _preferences.localModel
                      : null,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: '모델',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final model in _localModels)
                      DropdownMenuItem(value: model, child: Text(model)),
                  ],
                  onChanged: (v) =>
                      _preferences.setLocal(_preferences.localAddress!, v),
                ),
              ],
              gap,
              Text(
                'Ollama, LM Studio, llama.cpp처럼 /v1/chat/completions를 지원하는 '
                '서버에 연결합니다. 같은 컴퓨터면 localhost:11434를 적습니다. '
                '휴대폰이나 다른 컴퓨터에서는 두 기기를 같은 Tailscale 네트워크에 '
                '연결하고 모델이 있는 컴퓨터의 Tailscale 이름이나 100.x.y.z 주소를 '
                '적습니다. 이때 Ollama에는 다른 기기의 접속을 허용하는 '
                'OLLAMA_HOST 설정이 필요합니다.',
                style: note,
              ),
            ],
            if (_checking) ...[gap, const LinearProgressIndicator()],
            if (_result case final result?) ...[
              gap,
              Text(
                result,
                style: TextStyle(
                  color: _failed ? scheme.error : scheme.primary,
                ),
              ),
            ],
            const SizedBox(height: 24),
            Text('AI를 쓸 계정', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text('켜면 요청할 때 그 계정의 메일 내용을 위에서 정한 곳으로 보냅니다.', style: note),
            for (final account in session.accounts)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(account.email),
                value: _preferences.aiAllowed(account.id),
                onChanged: _preferences.aiDestination == null
                    ? null
                    : (on) => on
                          ? askAiConsent(context, account.id, account.email)
                          : _preferences.setAiAllowed(account.id, false),
              ),
          ],
        ),
      ),
    );
  }
}
