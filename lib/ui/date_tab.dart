import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/grouping.dart';
import '../domain/labels.dart';
import '../domain/mail_message.dart';
import 'filter_bar.dart';
import 'mail_actions.dart';
import 'pane_scope.dart';
import 'repository_scope.dart';
import 'swipe_area.dart';
import 'widgets.dart';

/// 받은 메일을 수신일별로 묶어 보여주는 탭.
class DateTab extends StatefulWidget {
  const DateTab({super.key, this.selectedDay, this.onSelectDay});

  /// 넓은 화면에서 고른 날짜.
  final DateTime? selectedDay;

  /// 지정하면 날짜를 눌렀을 때 그 자리에서 펼치지 않고 이 함수로 알린다.
  /// 넓은 화면에서 가운데 구획에 그 날짜의 메일을 보여줄 때 쓴다.
  final ValueChanged<DateTime>? onSelectDay;

  @override
  State<DateTab> createState() => _DateTabState();
}

class _DateTabState extends State<DateTab> {
  Stream<List<DaySummary>>? _days;
  MailFilter? _filter;

  /// 펼친 구획의 키. 날짜는 'd:2026-12-21', 월은 'm:2026-12' 형식.
  final Set<String> _expanded = {};
  bool _defaultsApplied = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final filter = FilterScope.of(context).value;
    if (_days == null || filter != _filter) {
      _filter = filter;
      _days = RepositoryScope.of(context).repository.watchDaySummaries(filter);
    }
  }

  static String _dayKey(DateTime day) =>
      'd:${day.year}-${day.month}-${day.day}';

  static String _monthKey(int year, int month) => 'm:$year-$month';

  void _toggle(String key) {
    setState(() {
      if (!_expanded.remove(key)) _expanded.add(key);
    });
  }

  @override
  Widget build(BuildContext context) {
    final now = RepositoryScope.of(context).now();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const TabHeader(title: '날짜별'),
        const FilterBar(),
        Expanded(
          child: StreamBuilder<List<DaySummary>>(
            stream: _days,
            builder: (context, snapshot) {
              final days = snapshot.data;
              if (days == null) {
                return const Center(child: CircularProgressIndicator());
              }
              if (days.isEmpty) {
                return EmptyNotice(
                  _filter!.isActive ? '조건에 맞는 메일이 없습니다.' : '받은편지함에 메일이 없습니다.',
                );
              }
              final sections = buildDateSections(days, now);
              final first = sections.first;
              final onSelectDay = widget.onSelectDay;
              if (onSelectDay != null) {
                // 고른 날짜가 없으면 가장 최근 날짜를 고른다.
                if (widget.selectedDay == null) {
                  final day = first is DaySection
                      ? first.day
                      : (first as MonthSection).days.first.day;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && widget.selectedDay == null) onSelectDay(day);
                  });
                }
              } else if (!_defaultsApplied) {
                // 처음에는 가장 최근 날짜 하나를 펼쳐 둔다.
                _defaultsApplied = true;
                if (first is DaySection) _expanded.add(_dayKey(first.day));
              }
              return RefreshIndicator(
                onRefresh: RepositoryScope.of(context).repository.sync,
                child: ListView.builder(
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: sections.length,
                  itemBuilder: (context, index) {
                    final section = sections[index];
                    return switch (section) {
                      DaySection() => _buildDay(section, now),
                      MonthSection() => _buildMonth(section, now),
                    };
                  },
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  /// [oldest]부터 [newest]까지 받은 메일 가운데 조건에 맞는 메일.
  Future<List<Message>> _loadDays(DateTime oldest, DateTime newest) =>
      RepositoryScope.of(context).repository.messagesBetween(
        oldest,
        DateTime(newest.year, newest.month, newest.day + 1),
        _filter!,
      );

  Widget _buildDay(DaySection section, DateTime now, {bool nested = false}) {
    final key = _dayKey(section.day);
    final onSelectDay = widget.onSelectDay;
    final expanded = onSelectDay == null && _expanded.contains(key);
    return Column(
      key: ValueKey(key),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionHeader(
          title: dayLabel(section.day, now),
          count: section.count,
          unread: section.unread,
          expanded: expanded,
          nested: nested,
          selectable: onSelectDay != null,
          selected: onSelectDay != null && widget.selectedDay == section.day,
          onTap: onSelectDay == null
              ? () => _toggle(key)
              : () => onSelectDay(section.day),
          onSecondaryTapDown: (details) => showGroupMenu(
            context,
            details.globalPosition,
            title: dayLabel(section.day, now),
            count: section.count,
            unread: section.unread,
            load: () => _loadDays(section.day, section.day),
          ),
          onMore: () => showMailActionSheet(
            context,
            title: dayLabel(section.day, now),
            count: section.count,
            unread: section.unread,
            load: () => _loadDays(section.day, section.day),
          ),
        ),
        if (expanded)
          DayMessages(
            key: ValueKey(_filter),
            day: section.day,
            filter: _filter!,
          ),
      ],
    );
  }

  Widget _buildMonth(MonthSection section, DateTime now) {
    final key = _monthKey(section.year, section.month);
    final expanded = _expanded.contains(key);
    return Column(
      key: ValueKey(key),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionHeader(
          title: monthLabel(section.year, section.month),
          count: section.count,
          unread: section.unread,
          expanded: expanded,
          onTap: () => _toggle(key),
          // 이 묶음에 들어 있는 날짜(최근 7일보다 오래된 날짜)만 대상으로 한다.
          onSecondaryTapDown: (details) => showGroupMenu(
            context,
            details.globalPosition,
            title: monthLabel(section.year, section.month),
            count: section.count,
            unread: section.unread,
            load: () =>
                _loadDays(section.days.last.day, section.days.first.day),
          ),
          onMore: () => showMailActionSheet(
            context,
            title: monthLabel(section.year, section.month),
            count: section.count,
            unread: section.unread,
            load: () =>
                _loadDays(section.days.last.day, section.days.first.day),
          ),
        ),
        if (expanded)
          for (final day in section.days) _buildDay(day, now, nested: true),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    required this.count,
    required this.unread,
    required this.expanded,
    required this.onTap,
    required this.onMore,
    required this.onSecondaryTapDown,
    this.nested = false,
    this.selectable = false,
    this.selected = false,
  });

  final String title;
  final int count;
  final int unread;
  final bool expanded;
  final bool nested;

  /// 누르면 펼치는 대신 고르는 줄인지, 그리고 지금 골라져 있는지.
  final bool selectable;
  final bool selected;
  final VoidCallback onTap;

  /// 이 묶음 전체에 실행할 동작을 고르는 시트를 연다.
  final VoidCallback onMore;
  final GestureTapDownCallback onSecondaryTapDown;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(nested ? 24 : 12, 4, 12, 4),
      child: Material(
        color: selected
            ? scheme.secondaryContainer
            : nested
            ? scheme.surfaceContainerLow
            : scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onMore,
          onSecondaryTapDown: onSecondaryTapDown,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 0, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style:
                        (nested
                                ? theme.textTheme.titleSmall
                                : theme.textTheme.titleMedium)
                            ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                Text(
                  '$count통',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (unread > 0) ...[
                  const SizedBox(width: 8),
                  UnreadBadge(unread),
                ],
                const SizedBox(width: 4),
                if (!selectable)
                  Icon(
                    expanded ? Icons.expand_less : Icons.expand_more,
                    color: scheme.onSurfaceVariant,
                  ),
                IconButton(
                  tooltip: '묶음 정리',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.more_vert, size: 20),
                  color: scheme.onSurfaceVariant,
                  onPressed: onMore,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 하루치 메일을 발신자별로 다시 묶어 보여준다.
class DayMessages extends StatefulWidget {
  const DayMessages({super.key, required this.day, required this.filter});

  final DateTime day;
  final MailFilter filter;

  @override
  State<DayMessages> createState() => _DayMessagesState();
}

class _DayMessagesState extends State<DayMessages> {
  Stream<List<Message>>? _messages;
  final Set<String> _openSenders = {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messages ??= RepositoryScope.of(context).repository
        .watchMessagesOfDay(widget.day, widget.filter);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Message>>(
      stream: _messages,
      builder: (context, snapshot) {
        final messages = snapshot.data;
        if (messages == null) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final groups = groupBySender(messages);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final group in groups)
              if (group.messages.length == 1)
                MessageRow(
                  key: ValueKey(group.messages.single.id),
                  message: group.messages.single,
                  timeOnly: true,
                )
              else ...[
                _SenderGroupRow(
                  key: ValueKey('group:${group.senderEmail}'),
                  group: group,
                  open: _openSenders.contains(group.senderEmail),
                  onTap: () => setState(() {
                    if (!_openSenders.remove(group.senderEmail)) {
                      _openSenders.add(group.senderEmail);
                    }
                  }),
                ),
                if (_openSenders.contains(group.senderEmail))
                  for (final message in group.messages)
                    ThreadLine.item(
                      key: ValueKey(message.id),
                      isLast: message == group.messages.last,
                      child: MessageRow(
                        message: message,
                        showSender: false,
                        showAvatar: false,
                        timeOnly: true,
                        indent: 48,
                      ),
                    ),
              ],
            const SizedBox(height: 8),
          ],
        );
      },
    );
  }
}

/// 같은 날 같은 발신자가 보낸 메일 여러 통을 한 줄로 접어 보여준다.
class _SenderGroupRow extends StatelessWidget {
  const _SenderGroupRow({
    super.key,
    required this.group,
    required this.open,
    required this.onTap,
  });

  final SenderGroup group;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final unread = group.unread;
    final weight = unread > 0 ? FontWeight.w700 : FontWeight.w400;
    // 접혀 있으면 안에 열린 메일이 있는지 이 줄에서 알 수 있게 한다.
    final openId = MessageOpenScope.maybeOf(context)?.openId;
    final row = SelectionTile(
      selected: !open && group.messages.any((m) => m.id == openId),
      swipe: SwipeActions.of(context, group.messages),
      onTap: onTap,
      onSecondaryTapDown: (details) => showGroupMenu(
        context,
        details.globalPosition,
        title: group.senderName,
        count: group.messages.length,
        unread: unread,
        load: () async => group.messages,
      ),
      onLongPress: () => showMailActionSheet(
        context,
        title: group.senderName,
        count: group.messages.length,
        unread: unread,
        load: () async => group.messages,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            SenderAvatar(email: group.senderEmail, name: group.senderName),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    group.senderName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: weight,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    group.messages.first.subject,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                border: Border.all(color: scheme.outlineVariant),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                countLabel(group.messages.length, unread),
                style: theme.textTheme.labelMedium?.copyWith(
                  color: unread > 0 ? scheme.primary : scheme.onSurfaceVariant,
                ),
              ),
            ),
            Icon(
              open ? Icons.expand_less : Icons.expand_more,
              color: scheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
    return open ? ThreadLine.start(child: row) : row;
  }
}
