import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/labels.dart';
import '../domain/mail_message.dart';
import 'date_tab.dart';
import 'filter_bar.dart';
import 'account_widgets.dart';
import 'mail_actions.dart';
import 'message_commands.dart';
import 'message_screen.dart';
import 'pane_scope.dart';
import 'repository_scope.dart';
import 'sender_detail_screen.dart';
import 'sender_tab.dart';
import 'settings_tab.dart';
import 'widgets.dart';

/// 넓은 화면용 3단 배치.
/// 왼쪽에 묶음 목록, 가운데에 고른 묶음의 메일, 오른쪽에 메일 내용을 둔다.
///
/// 단축키: `/` 검색, `Esc` 메일 닫기, `R` 답장, `A` 전체 답장, `F` 전달,
/// `U` 읽음/읽지 않음, `E` 보관, `Delete` 삭제, `Ctrl+P`(`⌘P`) 출력.
class WideHome extends StatefulWidget {
  const WideHome({super.key, required this.filter});

  final ValueNotifier<MailFilter> filter;

  @override
  State<WideHome> createState() => _WideHomeState();
}

class _WideHomeState extends State<WideHome> {
  final _searchFocus = FocusNode(debugLabel: 'search');
  final _rootFocus = FocusNode(debugLabel: 'wide-home');

  int _index = 0;
  DateTime? _day;
  SenderSummary? _sender;
  Message? _message;

  @override
  void dispose() {
    _searchFocus.dispose();
    _rootFocus.dispose();
    super.dispose();
  }

  void _close() => setState(() => _message = null);

  final _detail = GlobalKey<MessageScreenState>();

  static final _commandKeys = {
    LogicalKeyboardKey.keyR: MessageCommand.reply,
    LogicalKeyboardKey.keyA: MessageCommand.replyAll,
    LogicalKeyboardKey.keyF: MessageCommand.forward,
    LogicalKeyboardKey.keyU: MessageCommand.toggleRead,
    LogicalKeyboardKey.keyE: MessageCommand.archive,
    LogicalKeyboardKey.delete: MessageCommand.trash,
  };

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final typing =
        FocusManager.instance.primaryFocus?.context?.widget is EditableText;
    if (typing) {
      // 글자를 입력하는 중에는 Esc로 입력란을 벗어나는 것만 처리한다.
      if (key == LogicalKeyboardKey.escape) {
        _rootFocus.requestFocus();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed) {
      if (key == LogicalKeyboardKey.keyP &&
          _message != null &&
          !keyboard.isAltPressed) {
        _detail.currentState?.run(MessageCommand.print);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.slash && _index != 2) {
      _searchFocus.requestFocus();
      return KeyEventResult.handled;
    }
    if (_message == null) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.escape) {
      _close();
      return KeyEventResult.handled;
    }
    if (_commandKeys[key] case final command?) {
      _detail.currentState?.run(command);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final message = _message;
    return Focus(
      focusNode: _rootFocus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: FilterScope(
        filter: widget.filter,
        searchFocus: _searchFocus,
        child: MessageOpenScope(
          openId: message?.id,
          onOpen: (m) {
            // 검색란에 있던 초점을 옮겨 단축키가 바로 듣게 한다.
            _rootFocus.requestFocus();
            setState(() => _message = m);
          },
          onRemoved: (ids) {
            if (mounted && ids.contains(_message?.id)) _close();
          },
          child: LayoutBuilder(
            builder: (context, constraints) => Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                NavigationRail(
                  selectedIndex: _index,
                  onDestinationSelected: (i) => setState(() {
                    _index = i;
                    _message = null;
                  }),
                  labelType: NavigationRailLabelType.all,
                  scrollable: true,
                  leadingAtTop: false,
                  leading: const AccountRail(),
                  destinations: const [
                    NavigationRailDestination(
                      icon: Icon(Icons.calendar_today_outlined),
                      selectedIcon: Icon(Icons.calendar_today),
                      label: Text('날짜별'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.people_outline),
                      selectedIcon: Icon(Icons.people),
                      label: Text('발신자별'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.settings_outlined),
                      selectedIcon: Icon(Icons.settings),
                      label: Text('설정'),
                    ),
                  ],
                ),
                const VerticalDivider(width: 1),
                if (_index == 2)
                  const Expanded(
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: SizedBox(width: 520, child: SettingsTab()),
                    ),
                  )
                else ...[
                  SizedBox(
                    // 창이 좁으면 목록을 줄여 메일 내용이 보일 자리를 남긴다.
                    width: (constraints.maxWidth * 0.26).clamp(240, 340),
                    child: _index == 0
                        ? DateTab(
                            selectedDay: _day,
                            onSelectDay: (day) => setState(() => _day = day),
                          )
                        : SenderTab(
                            selected: _sender,
                            onSelectSender: (sender) =>
                                setState(() => _sender = sender),
                          ),
                  ),
                  const VerticalDivider(width: 1),
                  SizedBox(
                    width: (constraints.maxWidth * 0.31).clamp(280, 400),
                    child: ValueListenableBuilder<MailFilter>(
                      valueListenable: widget.filter,
                      builder: (context, filter, _) => _buildMessages(filter),
                    ),
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: message == null
                        ? const EmptyNotice('메일을 고르면 여기에 내용이 나옵니다.')
                        : MessageScreen(
                            key: _detail,
                            message: message,
                            onClose: _close,
                          ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 가운데 구획: 고른 날짜나 발신자의 메일 목록.
  Widget _buildMessages(MailFilter filter) {
    if (_index == 0) {
      final day = _day;
      if (day == null) return const EmptyNotice('날짜를 고르세요.');
      return _DayPane(key: ValueKey((day, filter)), day: day, filter: filter);
    }
    final sender = _sender;
    if (sender == null) return const EmptyNotice('발신자를 고르세요.');
    return SenderDetailScreen(
      key: ValueKey((sender.email, sender.isDomain, filter)),
      sender: sender,
      filter: filter,
      embedded: true,
    );
  }
}

/// 하루치 메일을 제목 줄과 함께 보여주는 가운데 구획.
class _DayPane extends StatefulWidget {
  const _DayPane({super.key, required this.day, required this.filter});

  final DateTime day;
  final MailFilter filter;

  @override
  State<_DayPane> createState() => _DayPaneState();
}

class _DayPaneState extends State<_DayPane> {
  Stream<List<Message>>? _messages;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messages ??= RepositoryScope.of(context).repository
        .watchMessagesOfDay(widget.day, widget.filter);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final now = RepositoryScope.of(context).now();
    final title = dayLabel(widget.day, now);
    return StreamBuilder<List<Message>>(
      stream: _messages,
      builder: (context, snapshot) {
        final messages = snapshot.data ?? const <Message>[];
        final unread = messages.where((m) => m.isUnread).length;
        return PaneFrame(
          appBar: AppBar(
            primary: false,
            automaticallyImplyLeading: false,
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleMedium),
                Text(
                  countLabel(messages.length, unread),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            actions: [
              if (messages.isNotEmpty)
                IconButton(
                  tooltip: '묶음 정리',
                  icon: const Icon(Icons.more_vert),
                  onPressed: () => showMailActionSheet(
                    context,
                    title: title,
                    count: messages.length,
                    unread: unread,
                    load: () async => messages,
                  ),
                ),
              const SizedBox(width: 4),
            ],
          ),
          body: snapshot.hasData && messages.isEmpty
              ? EmptyNotice(
                  widget.filter.isActive
                      ? '조건에 맞는 메일이 없습니다.'
                      : '이 날짜에 받은 메일이 없습니다.',
                )
              : SingleChildScrollView(
                  child: DayMessages(day: widget.day, filter: widget.filter),
                ),
        );
      },
    );
  }
}
