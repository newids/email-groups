import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../ai/ai_provider.dart';
import '../ai/mail_prompts.dart';
import '../data/database.dart';
import '../data/mail_repository.dart';
import '../domain/compose.dart';
import 'ai_widgets.dart';
import 'mail_actions.dart';
import 'pane_scope.dart';
import 'repository_scope.dart';

enum ComposeKind {
  reply('답장'),
  replyAll('전체 답장'),
  forward('전달');

  const ComposeKind(this.label);

  final String label;
}

/// 답장이나 전달을 쓰는 화면을 연다. 넓은 화면에서는 대화 상자로 띄운다.
Future<void> showCompose(
  BuildContext context,
  Message message,
  ComposeKind kind,
) {
  if (MediaQuery.sizeOf(context).width < wideLayoutBreakpoint) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => ComposeScreen(message: message, kind: kind),
      ),
    );
  }
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => Dialog(
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 640),
        child: ComposeScreen(message: message, kind: kind),
      ),
    ),
  );
}

/// 답장이나 전달할 메일을 쓴다. 보내기를 눌러야 메일이 나간다.
class ComposeScreen extends StatefulWidget {
  const ComposeScreen({super.key, required this.message, required this.kind});

  final Message message;
  final ComposeKind kind;

  @override
  State<ComposeScreen> createState() => _ComposeScreenState();
}

class _ComposeScreenState extends State<ComposeScreen> {
  final _to = TextEditingController();
  final _cc = TextEditingController();
  final _subject = TextEditingController();
  final _text = TextEditingController();
  final _toFocus = FocusNode();
  final _textFocus = FocusNode();
  late MailRepository _repository;

  /// 원본을 바탕으로 만든 초안. 불러오는 중이면 null.
  OutgoingMail? _draft;
  bool _started = false;

  /// AI가 초안을 쓰는 중이면 그 구독.
  StreamSubscription<String>? _writing;

  /// AI가 넣은 초안. 다시 쓰면 이 부분을 바꾼다.
  String _aiText = '';

  /// 원본이 길어 AI에 앞부분만 보냈는지.
  bool _clipped = false;
  bool _sending = false;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _repository = RepositoryScope.of(context).repository;
    _load();
  }

  @override
  void dispose() {
    _writing?.cancel();
    for (final controller in [_to, _cc, _subject, _text]) {
      controller.dispose();
    }
    _toFocus.dispose();
    _textFocus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final original = await _repository.loadForQuote(widget.message);
      final draft = switch (widget.kind) {
        ComposeKind.forward => forwardDraft(original),
        _ => replyDraft(
          original,
          self: _repository.accountLabel,
          all: widget.kind == ComposeKind.replyAll,
        ),
      };
      if (!mounted) return;
      _to.text = draft.to.join(', ');
      _cc.text = draft.cc.join(', ');
      _subject.text = draft.subject;
      _text.value = TextEditingValue(
        text: draft.text,
        selection: const TextSelection.collapsed(offset: 0),
      );
      setState(() => _draft = draft);
      // 입력란은 초안이 준비된 뒤에 켜지므로 그다음에 커서를 옮긴다.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        (widget.kind == ComposeKind.forward ? _toFocus : _textFocus)
            .requestFocus();
      });
    } catch (error) {
      if (mounted) setState(() => _error = '원본 메일을 불러오지 못했습니다.\n$error');
    }
  }

  /// 답장 방향을 묻고 AI가 쓴 초안을 본문 맨 앞에 넣는다.
  /// 받는 사람과 제목은 바꾸지 않으며, 보내기는 사용자가 누른다.
  Future<void> _writeWithAi() async {
    final now = RepositoryScope.of(context).now();
    final provider = await prepareAi(context);
    if (provider == null || !mounted) return;
    final direction = await showDialog<String>(
      context: context,
      builder: (_) => const _DirectionDialog(),
    );
    if (direction == null || !mounted) return;

    final before = _text.text;
    // 이전에 넣은 초안을 고치지 않았으면 새 초안으로 바꾼다.
    final rest = _aiText.isNotEmpty && before.startsWith(_aiText)
        ? before.substring(_aiText.length)
        : before;
    void show(String draft) {
      _text.value = TextEditingValue(
        text: '$draft$rest',
        selection: TextSelection.collapsed(offset: draft.length),
      );
    }

    final message = widget.message;
    setState(() => _error = null);
    try {
      final body = await _repository.loadBody(message.id);
      if (!mounted) return;
      var draft = '';
      final original = cleanMailText(body.text);
      final request = replyRequest(
        PromptMail(
          from: MailAddress(message.senderEmail, message.senderName),
          subject: message.subject,
          at: DateTime.fromMillisecondsSinceEpoch(message.receivedAt),
          text: clipText(original, provider.inputLimit),
        ),
        self: _repository.accountLabel,
        direction: direction,
        now: now,
      );
      final subscription = provider
          .complete(request)
          .listen(
            (piece) {
              draft += piece;
              show(draft);
            },
            onError: (Object error) {
              if (error is! AiException || !error.keepsText) {
                draft = '';
                _text.text = before;
              }
              setState(() => _error = '$error');
            },
            onDone: () {
              if (draft.isNotEmpty) _aiText = draft;
              setState(() => _writing = null);
              _textFocus.requestFocus();
            },
          );
      setState(() {
        _writing = subscription;
        _clipped = original.length > provider.inputLimit;
      });
    } catch (error) {
      if (mounted) setState(() => _error = '초안을 만들지 못했습니다.\n$error');
    }
  }

  /// 초안 쓰기를 멈춘다. 그때까지 받은 글은 남긴다.
  void _stopWriting() {
    _writing?.cancel();
    setState(() {
      _aiText = '';
      _writing = null;
    });
  }

  bool get _changed {
    final draft = _draft;
    return draft != null &&
        (_text.text != draft.text ||
            _subject.text != draft.subject ||
            _to.text != draft.to.join(', ') ||
            _cc.text != draft.cc.join(', '));
  }

  Future<void> _close() async {
    if (_sending) return;
    if (_writing != null) _stopWriting();
    if (_changed) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          content: const Text('작성한 내용을 버릴까요?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('계속 쓰기'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('버리기'),
            ),
          ],
        ),
      );
      if (discard != true || !mounted) return;
    }
    Navigator.of(context).pop();
  }

  Future<void> _send() async {
    final draft = _draft!;
    final List<MailAddress> to, cc;
    try {
      to = parseAddressList(_to.text);
      cc = parseAddressList(_cc.text);
    } on FormatException catch (error) {
      setState(() => _error = error.message);
      return;
    }
    if (to.isEmpty && cc.isEmpty) {
      setState(() => _error = '받는 사람을 입력하세요.');
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final wide = MediaQuery.sizeOf(context).width >= wideLayoutBreakpoint;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await _repository.source.send(
        OutgoingMail(
          to: to,
          cc: cc,
          subject: _subject.text,
          text: _text.text,
          inReplyTo: draft.inReplyTo,
          references: draft.references,
          threadId: draft.threadId,
        ),
      );
      showNotice(messenger, '메일을 보냈습니다.', wide: wide);
      if (mounted) navigator.pop();
    } catch (error) {
      if (!mounted) return;
      // 응답을 받기 전에 끊기면 메일이 나갔는지 알 수 없다.
      final uncertain =
          error is TimeoutException ||
          error is SocketException ||
          error is http.ClientException;
      setState(() {
        _sending = false;
        _error = uncertain
            ? '메일이 나갔는지 확인하지 못했습니다. '
                  '다시 보내기 전에 보낸편지함을 확인하세요.\n$error'
            : '메일을 보내지 못했습니다.\n$error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ready = _draft != null && _writing == null;
    final canSend = _repository.source.canSend;
    final notices = [
      if (!canSend) '샘플 데이터에서는 메일을 보낼 수 없습니다.',
      if (widget.kind == ComposeKind.forward && widget.message.hasAttachment)
        '원본의 첨부 파일은 함께 전달되지 않습니다.',
      if (_clipped) '원본 메일이 길어 AI에는 앞부분만 보냈습니다.',
    ];

    Widget field(TextEditingController controller, String label) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: TextField(
        controller: controller,
        focusNode: controller == _to ? _toFocus : null,
        enabled: ready && !_sending,
        keyboardType: controller == _subject
            ? TextInputType.text
            : TextInputType.emailAddress,
        decoration: InputDecoration(
          labelText: label,
          isDense: true,
          border: const OutlineInputBorder(),
        ),
      ),
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.kind.label),
          leading: IconButton(
            tooltip: '닫기',
            icon: const Icon(Icons.close),
            onPressed: _sending ? null : _close,
          ),
          actions: [
            if (_writing != null)
              TextButton(onPressed: _stopWriting, child: const Text('초안 중지'))
            else if (widget.kind != ComposeKind.forward)
              IconButton(
                tooltip: 'AI로 초안 쓰기',
                icon: const Icon(Icons.auto_awesome_outlined),
                onPressed: ready && !_sending ? _writeWithAi : null,
              ),
            const SizedBox(width: 4),
            FilledButton.icon(
              onPressed: ready && canSend && !_sending ? _send : null,
              icon: const Icon(Icons.send, size: 18),
              label: Text(_sending ? '보내는 중' : '보내기'),
            ),
            const SizedBox(width: 16),
          ],
        ),
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_sending || _writing != null || (!ready && _error == null))
                const LinearProgressIndicator(minHeight: 2),
              if (_error case final error?)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Text(error, style: TextStyle(color: scheme.error)),
                ),
              for (final notice in notices)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Text(
                    notice,
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ),
              const SizedBox(height: 4),
              field(_to, '받는 사람'),
              field(_cc, '참조'),
              field(_subject, '제목'),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: TextField(
                    controller: _text,
                    enabled: ready && !_sending,
                    focusNode: _textFocus,
                    expands: true,
                    maxLines: null,
                    textAlignVertical: TextAlignVertical.top,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      hintText: '내용',
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 어떤 답장을 쓸지 묻는 대화 상자.
class _DirectionDialog extends StatefulWidget {
  const _DirectionDialog();

  @override
  State<_DirectionDialog> createState() => _DirectionDialogState();
}

class _DirectionDialogState extends State<_DirectionDialog> {
  final _direction = TextEditingController();

  @override
  void dispose() {
    _direction.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop(_direction.text);

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('AI로 초안 쓰기'),
    content: SizedBox(
      width: 400,
      child: TextField(
        controller: _direction,
        autofocus: true,
        minLines: 2,
        maxLines: 5,
        decoration: const InputDecoration(
          labelText: '답장 방향',
          hintText: '예: 목요일 오후는 어렵고 금요일 오전을 제안',
          helperText: '비워 두면 받은 메일에 맞춰 짧게 씁니다.',
          border: OutlineInputBorder(),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('취소'),
      ),
      FilledButton(onPressed: _submit, child: const Text('초안 쓰기')),
    ],
  );
}
