import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/grouping.dart';
import '../domain/labels.dart';
import '../domain/mail_message.dart';
import 'mail_actions.dart';
import 'pane_scope.dart';
import 'repository_scope.dart';
import 'widgets.dart';

/// 한 발신자가 보낸 메일을 날짜 구분과 함께 보여준다.
/// 메일을 길게 누르면 여러 통을 골라 한 번에 정리할 수 있다.
class SenderDetailScreen extends StatefulWidget {
  const SenderDetailScreen({
    super.key,
    required this.sender,
    this.filter = const MailFilter(),
    this.embedded = false,
  });

  /// 넓은 화면의 구획 안에 넣는 형태로 그릴지.
  final bool embedded;

  final SenderSummary sender;

  /// 목록 화면에서 쓰던 조건. 이 화면에도 그대로 적용한다.
  final MailFilter filter;

  @override
  State<SenderDetailScreen> createState() => _SenderDetailScreenState();
}

class _SenderDetailScreenState extends State<SenderDetailScreen> {
  Stream<List<Message>>? _messages;

  /// 선택한 메일의 id. 비어 있지 않으면 선택 모드다.
  final Set<String> _selected = {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messages ??= RepositoryScope.of(context).repository
        .watchMessagesFromSender(
          widget.sender.email,
          filter: widget.filter,
          byDomain: widget.sender.isDomain,
        );
  }

  void _toggle(String id) {
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
  }

  Future<void> _run(MailAction action, List<Message> targets) async {
    final done = await performMailAction(context, action, () async => targets);
    if (done && mounted) setState(_selected.clear);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final now = RepositoryScope.of(context).now();
    final sender = widget.sender;
    return StreamBuilder<List<Message>>(
      stream: _messages,
      builder: (context, snapshot) {
        final messages = snapshot.data;
        // 목록에서 사라진 메일은 선택에서도 뺀다.
        final selected = [
          for (final m in messages ?? const <Message>[])
            if (_selected.contains(m.id)) m,
        ];
        final selecting = selected.isNotEmpty;
        final appBar = selecting
            ? AppBar(
                primary: !widget.embedded,
                backgroundColor: scheme.surfaceContainer,
                leading: IconButton(
                  tooltip: '선택 해제',
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(_selected.clear),
                ),
                title: Text('${selected.length}통 선택'),
                actions: [
                  for (final action in MailAction.values)
                    IconButton(
                      tooltip: actionLabel(action),
                      icon: Icon(actionIcons[action]),
                      onPressed: () => _run(action, selected),
                    ),
                  const SizedBox(width: 4),
                ],
              )
            : AppBar(
                primary: !widget.embedded,
                automaticallyImplyLeading: !widget.embedded,
                titleSpacing: widget.embedded ? 16 : 0,
                title: Row(
                  children: [
                    SenderAvatar(email: sender.email, name: sender.name),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            sender.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium,
                          ),
                          Text(
                            sender.addressLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                actions: [
                  if (messages != null && messages.isNotEmpty)
                    IconButton(
                      tooltip: '묶음 정리',
                      icon: const Icon(Icons.more_vert),
                      onPressed: () => showMailActionSheet(
                        context,
                        title: sender.name,
                        count: messages.length,
                        unread: messages.where((m) => m.isUnread).length,
                        load: () async => messages,
                      ),
                    ),
                  const SizedBox(width: 4),
                ],
              );
        final body = _buildBody(context, messages, now, selecting);
        if (widget.embedded) return PaneFrame(appBar: appBar, body: body);
        return PopScope(
          canPop: !selecting,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) setState(_selected.clear);
          },
          child: Scaffold(appBar: appBar, body: body),
        );
      },
    );
  }

  Widget _buildBody(
    BuildContext context,
    List<Message>? messages,
    DateTime now,
    bool selecting,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (messages == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (messages.isEmpty) {
      return const EmptyNotice('이 발신자가 보낸 메일이 없습니다.');
    }
    final unread = messages.where((m) => m.isUnread).length;
    // 날짜 제목과 메일 줄을 한 목록으로 펼친다.
    final items = <Object>[
      for (final (day, dayMessages) in groupByDay(messages)) ...[
        day,
        ...dayMessages,
      ],
    ];
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: items.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Text(
              '${widget.filter.isActive ? '조건에 맞는 메일' : '받은 메일'} '
              '${countLabel(messages.length, unread)}',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          );
        }
        final item = items[index - 1];
        if (item is DateTime) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(
              dayLabel(item, now),
              style: theme.textTheme.labelLarge?.copyWith(
                color: scheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          );
        }
        final message = item as Message;
        return MessageRow(
          key: ValueKey(message.id),
          message: message,
          swipeable: !selecting,
          // 도메인 묶음에서는 발신자가 여럿이므로 이름을 보여준다.
          showSender: widget.sender.isDomain,
          showAvatar: false,
          timeOnly: true,
          selected: _selected.contains(message.id),
          // 선택 모드에서는 누르면 선택이 바뀌고, 아니면 메일을 연다.
          onTap: selecting ? () => _toggle(message.id) : null,
          onLongPress: () => _toggle(message.id),
        );
      },
    );
  }
}
