import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/ai_provider.dart';
import '../ai/mail_prompts.dart';
import '../data/database.dart';
import '../domain/compose.dart';
import '../settings/preferences.dart';
import 'ai_settings_screen.dart';
import 'message_screen.dart';
import 'pane_scope.dart';
import 'repository_scope.dart';
import 'session_scope.dart';

/// 좁은 화면에서는 새 화면으로, 넓은 화면에서는 대화 상자로 [child]를 연다.
Future<void> showPanel(BuildContext context, Widget child) {
  if (MediaQuery.sizeOf(context).width < wideLayoutBreakpoint) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => child),
    );
  }
  return showDialog<void>(
    context: context,
    builder: (_) => Dialog(
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 640),
        child: child,
      ),
    ),
  );
}

/// 메일 내용을 어디로 보내는지 알리고 동의를 받는다. 동의한 내용은 저장한다.
Future<bool> askAiConsent(
  BuildContext context,
  String accountId,
  String email,
) async {
  final preferences = SessionScope.of(context).preferences;
  final destination = preferences.aiDestination;
  if (destination == null) return false;
  final cloud = preferences.aiKind == AiKind.claude;
  final agreed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('메일 내용을 AI로 보내기'),
      content: SingleChildScrollView(
        child: Text(
          '$email 계정에서 AI 기능을 쓰면 아래 내용을 보냅니다.\n\n'
          '받는 곳: ${cloud ? 'Anthropic의 Claude API ($destination)' : '직접 입력한 모델 서버 ($destination)'}\n'
          '보내는 내용: 발신자 이름과 주소, 제목, 받은 시각, 본문. '
          '답장 초안을 쓸 때는 내 메일 주소와 적은 답장 방향도 보냅니다.\n'
          '보내는 때: 요약이나 답장 초안을 요청할 때\n\n'
          '첨부 파일은 보내지 않습니다.'
          '${cloud ? ' 사용료는 API 키의 주인에게 청구됩니다.' : ''} '
          '동의는 AI 설정에서 언제든지 끌 수 있습니다.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('동의'),
        ),
      ],
    ),
  );
  if (agreed != true) return false;
  await preferences.setAiAllowed(accountId, true);
  return true;
}

/// AI를 쓸 준비가 됐는지 확인한다. 설정이 없으면 설정 화면을 열고, 이 계정에서
/// 처음 쓰면 동의를 받는다. 쓰지 않기로 하면 null을 돌려준다.
Future<AiProvider?> prepareAi(BuildContext context) async {
  final session = SessionScope.of(context);
  final preferences = session.preferences;
  final account = session.active;
  if (account == null) return null;
  if (preferences.aiProvider == null) {
    await showPanel(context, const AiSettingsScreen());
    if (preferences.aiProvider == null || !context.mounted) return null;
  }
  if (!preferences.aiAllowed(account.id)) {
    if (!await askAiConsent(context, account.id, account.email)) return null;
  }
  return preferences.aiProvider;
}

/// 묶음에 든 메일의 요약을 보여준다.
Future<void> showSummary(
  BuildContext context, {
  required String title,
  required Future<List<Message>> Function() load,
}) async {
  final navigator = Navigator.of(context);
  final onOpen = context
      .getInheritedWidgetOfExactType<MessageOpenScope>()
      ?.onOpen;
  final provider = await prepareAi(context);
  if (provider == null || !context.mounted) return;
  await showPanel(
    context,
    SummaryScreen(
      title: title,
      load: load,
      provider: provider,
      onOpen: (message) {
        if (onOpen != null) {
          navigator.pop();
          onOpen(message);
        } else {
          navigator.push(
            MaterialPageRoute<void>(
              builder: (_) => MessageScreen(message: message),
            ),
          );
        }
      },
    ),
  );
}

class SummaryScreen extends StatefulWidget {
  const SummaryScreen({
    super.key,
    required this.title,
    required this.load,
    required this.provider,
    required this.onOpen,
  });

  final String title;
  final Future<List<Message>> Function() load;
  final AiProvider provider;

  /// 근거로 표시된 메일을 연다.
  final ValueChanged<Message> onOpen;

  @override
  State<SummaryScreen> createState() => _SummaryScreenState();
}

class _SummaryScreenState extends State<SummaryScreen> {
  StreamSubscription<String>? _subscription;

  /// 시작할 때마다 바뀌는 번호. 멈춘 요청의 늦은 결과를 버리는 데 쓴다.
  int _run = 0;
  bool _busy = false;
  String _text = '';
  String? _error;

  /// 요청에 넣은 메일. 번호는 이 순서를 따른다.
  List<Message> _mails = const [];
  String _scope = '';
  final List<TapGestureRecognizer> _links = [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_run == 0) _start();
  }

  @override
  void dispose() {
    _run++;
    _subscription?.cancel();
    _clearLinks();
    super.dispose();
  }

  void _clearLinks() {
    for (final link in _links) {
      link.dispose();
    }
    _links.clear();
  }

  Future<void> _start() async {
    final run = ++_run;
    final scope = RepositoryScope.of(context);
    setState(() {
      _busy = true;
      _text = '';
      _error = null;
    });
    try {
      final all = await widget.load();
      final plan = planSummary(all.length, widget.provider.inputLimit);
      if (all.isEmpty) throw const AiException('요약할 메일이 없습니다.');
      final mails = all.take(plan.mails).toList();
      final prompts = <PromptMail>[];
      var clipped = 0;
      var missing = 0;
      // 메일 서버에 한꺼번에 요청하지 않도록 네 통씩 본문을 받는다.
      for (var i = 0; i < mails.length; i += 4) {
        prompts.addAll(
          await Future.wait([
            for (final message in mails.skip(i).take(4))
              () async {
                String text;
                try {
                  text = (await scope.repository.loadBody(message.id)).text;
                } catch (_) {
                  missing++;
                  text = message.snippet;
                }
                final clean = cleanMailText(text);
                if (clean.length > plan.charsPerMail) clipped++;
                return PromptMail(
                  from: MailAddress(message.senderEmail, message.senderName),
                  subject: message.subject,
                  at: DateTime.fromMillisecondsSinceEpoch(message.receivedAt),
                  text: clipText(clean, plan.charsPerMail),
                );
              }(),
          ]),
        );
        if (run != _run) return;
      }
      setState(() {
        _mails = mails;
        _scope = [
          mails.length < all.length
              ? '메일 ${all.length}통 가운데 최근 ${mails.length}통을 요약합니다.'
              : '메일 ${all.length}통을 요약합니다.',
          if (clipped > 0) '본문이 긴 $clipped통은 앞부분만 보냅니다.',
          if (missing > 0) '본문을 받지 못한 $missing통은 미리보기 글만 보냅니다.',
        ].join(' ');
      });
      _subscription = widget.provider
          .complete(summaryRequest(prompts, now: scope.now()))
          .listen(
            (piece) => setState(() => _text += piece),
            onError: (Object error) => setState(() {
              if (error is! AiException || !error.keepsText) _text = '';
              _error = '$error';
            }),
            onDone: () => setState(() {
              _busy = false;
              if (_text.trim().isEmpty) _error ??= '모델이 빈 답을 보냈습니다.';
            }),
          );
    } catch (error) {
      if (run != _run) return;
      setState(() {
        _busy = false;
        _error = '$error';
      });
    }
  }

  void _stop() {
    _run++;
    _subscription?.cancel();
    setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    _clearLinks();
    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.title} 요약'),
        leading: IconButton(
          tooltip: '닫기',
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.of(context).pop(),
        ),
        actions: [
          if (_busy)
            TextButton(onPressed: _stop, child: const Text('중지'))
          else ...[
            if (_text.isNotEmpty)
              IconButton(
                tooltip: '복사',
                icon: const Icon(Icons.content_copy, size: 20),
                onPressed: () => Clipboard.setData(ClipboardData(text: _text)),
              ),
            IconButton(
              tooltip: '다시 요약',
              icon: const Icon(Icons.refresh),
              onPressed: _start,
            ),
          ],
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_busy) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_scope.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Text(
                        _scope,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  if (_error case final error?)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Text(error, style: TextStyle(color: scheme.error)),
                    ),
                  if (_text.isNotEmpty)
                    SelectionArea(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            for (final part in splitCitations(
                              _text,
                              _mails.length,
                            ))
                              TextSpan(
                                text: part.text,
                                style: part.mail == null
                                    ? null
                                    : TextStyle(color: scheme.primary),
                                recognizer: part.mail == null
                                    ? null
                                    : _link(_mails[part.mail!]),
                              ),
                          ],
                        ),
                        style: theme.textTheme.bodyLarge?.copyWith(height: 1.6),
                      ),
                    )
                  else if (_busy)
                    const Text('요약을 만드는 중입니다'),
                  if (_text.isNotEmpty && !_busy)
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: Text(
                        'AI가 만든 요약이라 틀릴 수 있습니다. 번호를 누르면 원본 메일이 열립니다.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  TapGestureRecognizer _link(Message message) {
    final link = TapGestureRecognizer()..onTap = () => widget.onOpen(message);
    _links.add(link);
    return link;
  }
}
