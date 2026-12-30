import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/database.dart';
import '../data/mail_source.dart';
import '../domain/labels.dart';
import '../domain/mail_message.dart';
import 'message_commands.dart';
import 'pane_scope.dart';
import 'repository_scope.dart';
import 'widgets.dart';

/// 메일 한 통의 내용을 보여준다.
class MessageScreen extends StatefulWidget {
  const MessageScreen({super.key, required this.message, this.onClose});

  /// 지정하면 넓은 화면의 구획 안에 넣는 형태로 그리고,
  /// 닫기 버튼을 누르거나 메일을 정리했을 때 이 함수를 부른다.
  final VoidCallback? onClose;

  final Message message;

  @override
  State<MessageScreen> createState() => MessageScreenState();
}

class MessageScreenState extends State<MessageScreen> {
  Future<MailBody>? _body;

  /// 원격 이미지를 불러올지. 추적을 막기 위해 처음에는 끈다.
  bool _showImages = false;

  /// 본문에서 고른 글.
  String _selection = '';

  /// 메일의 최신 상태. 읽음 표시가 바뀌면 버튼도 바뀐다.
  late Stream<Message?> _latest;
  late Message _current;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_body == null) _load();
  }

  @override
  void didUpdateWidget(MessageScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.message.id != widget.message.id) _load();
  }

  void _load() {
    final repository = RepositoryScope.of(context).repository;
    _current = widget.message;
    _showImages = false;
    _selection = '';
    _latest = repository.watchMessage(widget.message.id);
    _body = repository.loadBody(widget.message.id);
    // 메일을 열면 읽은 것으로 처리한다. 실패해도 화면에는 알리지 않는다.
    repository
        .applyAction([widget.message], MailAction.markRead)
        .catchError((_) => null);
  }

  /// 이 메일에 [command]를 실행한다. 보관하거나 삭제했으면 목록으로 돌아간다.
  Future<void> run(MessageCommand command) async {
    final navigator = Navigator.of(context);
    final message = _current;
    final removed = await runMessageCommand(
      context,
      command,
      message,
      remoteImages: _showImages,
    );
    // 넓은 화면에서는 MessageOpenScope가 알림을 받아 닫는다.
    if (removed && mounted && widget.onClose == null) navigator.pop();
  }

  Future<bool> _open(Uri uri) async {
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('링크를 열지 못했습니다.')));
    }
    return opened;
  }

  /// 본문의 글을 고를 수 있게 하고, 고른 글의 메뉴에 일정용 복사를 더한다.
  Widget _selectable(Widget child) => SelectionArea(
    onSelectionChanged: (content) => _selection = content?.plainText ?? '',
    contextMenuBuilder: (_, region) => AdaptiveTextSelectionToolbar.buttonItems(
      anchors: region.contextMenuAnchors,
      buttonItems: [
        ...region.contextMenuButtonItems,
        if (_selection.trim().isNotEmpty)
          ContextMenuButtonItem(
            label: '일정용으로 복사',
            onPressed: () {
              final selection = _selection;
              region.hideToolbar();
              copyForCalendar(context, _current, selection: selection);
            },
          ),
      ],
    ),
    child: child,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final scope = RepositoryScope.of(context);
    final now = scope.now();
    final message = widget.message;
    final at = DateTime.fromMillisecondsSinceEpoch(message.receivedAt);
    final onClose = widget.onClose;
    final appBar = AppBar(
      primary: onClose == null,
      automaticallyImplyLeading: onClose == null,
      leading: onClose == null
          ? null
          : IconButton(
              tooltip: '닫기',
              icon: const Icon(Icons.close),
              onPressed: onClose,
            ),
      titleSpacing: 0,
      title: StreamBuilder<Message?>(
        stream: _latest,
        builder: (context, snapshot) {
          _current = snapshot.data?.id == message.id ? snapshot.data! : message;
          return MessageToolbar(message: _current, onCommand: run);
        },
      ),
      actions: const [SizedBox(width: 8)],
    );
    final body = ListView(
      // 다른 메일을 열면 처음 위치에서 시작한다.
      key: ValueKey(message.id),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      children: [
        Text(
          message.subject,
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            SenderAvatar(
              email: message.senderEmail,
              name: message.senderName,
              radius: 20,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(message.senderName, style: theme.textTheme.bodyLarge),
                  Text(
                    message.senderEmail,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Text(
              '${dayLabel(at, now)} ${timeLabel(at)}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        const Divider(),
        const SizedBox(height: 16),
        FutureBuilder<MailBody>(
          future: _body,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Text('본문을 불러오지 못했습니다.\n${snapshot.error}');
            }
            final body = snapshot.data;
            if (body == null) {
              return const Center(child: CircularProgressIndicator());
            }
            final html = body.html;
            if (html == null) {
              return _selectable(
                Text(
                  body.text,
                  style: theme.textTheme.bodyLarge?.copyWith(height: 1.6),
                ),
              );
            }
            final hasImages = RegExp(
              r'''<img\b|background(-image)?\s*:[^;"']*url\(''',
              caseSensitive: false,
            ).hasMatch(html);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (hasImages && !_showImages)
                  _ImageNotice(
                    onShow: () => setState(() => _showImages = true),
                  ),
                _selectable(
                  HtmlWidget(
                    html,
                    // 이미지 표시 여부가 바뀌면 처음부터 다시 그린다.
                    key: ValueKey((message.id, _showImages)),
                    factoryBuilder: () => _MailWidgetFactory(_showImages),
                    onTapUrl: (url) {
                      final uri = Uri.tryParse(url);
                      if (uri == null ||
                          !const {
                            'http',
                            'https',
                            'mailto',
                          }.contains(uri.scheme)) {
                        return true;
                      }
                      return _open(uri);
                    },
                    textStyle: theme.textTheme.bodyLarge?.copyWith(height: 1.5),
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
    return onClose == null
        ? Scaffold(appBar: appBar, body: body)
        : PaneFrame(appBar: appBar, body: body);
  }
}

/// 원격 이미지를 막았다는 안내와 표시 버튼.
class _ImageNotice extends StatelessWidget {
  const _ImageNotice({required this.onShow});

  final VoidCallback onShow;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(
            Icons.image_not_supported_outlined,
            size: 18,
            color: scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '이미지를 불러오지 않았습니다.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          TextButton(onPressed: onShow, child: const Text('이미지 표시')),
        ],
      ),
    );
  }
}

/// 원격 이미지를 불러올지 정하는 HTML 위젯 구성.
/// 메일을 열었다는 사실이 발신자에게 전달되지 않도록 기본은 차단이다.
class _MailWidgetFactory extends WidgetFactory {
  _MailWidgetFactory(this.allowRemoteImages);

  final bool allowRemoteImages;

  @override
  ImageProvider? imageProviderFromNetwork(String url) =>
      allowRemoteImages ? super.imageProviderFromNetwork(url) : null;
}
