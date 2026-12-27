import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../data/mail_repository.dart';
import '../domain/compose.dart';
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
    final ready = _draft != null;
    final canSend = _repository.source.canSend;
    final notices = [
      if (!canSend) '샘플 데이터에서는 메일을 보낼 수 없습니다.',
      if (widget.kind == ComposeKind.forward && widget.message.hasAttachment)
        '원본의 첨부 파일은 함께 전달되지 않습니다.',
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
              if (_sending || (!ready && _error == null))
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
