import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/labels.dart';
import '../domain/mail_message.dart';
import 'filter_bar.dart';
import 'mail_actions.dart';
import 'repository_scope.dart';
import 'sender_detail_screen.dart';
import 'widgets.dart';

const _sortLabels = {
  SenderSort.recent: '최근 수신순',
  SenderSort.count: '메일 많은 순',
  SenderSort.unread: '안 읽은 메일 많은 순',
  SenderSort.name: '이름순',
};

/// 받은 메일을 발신자별로 묶어 보여주는 탭.
class SenderTab extends StatefulWidget {
  const SenderTab({super.key, this.selected, this.onSelectSender});

  /// 넓은 화면에서 고른 발신자.
  final SenderSummary? selected;

  /// 지정하면 발신자를 눌렀을 때 새 화면을 열지 않고 이 함수로 알린다.
  final ValueChanged<SenderSummary>? onSelectSender;

  @override
  State<SenderTab> createState() => _SenderTabState();
}

class _SenderTabState extends State<SenderTab> {
  SenderSort _sort = SenderSort.recent;
  bool _byDomain = false;
  MailFilter? _filter;
  Stream<List<SenderSummary>>? _senders;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final filter = FilterScope.of(context).value;
    if (_senders == null || filter != _filter) {
      _filter = filter;
      _senders = _watch();
    }
  }

  Stream<List<SenderSummary>> _watch() =>
      RepositoryScope.of(context).repository
          .watchSenderSummaries(_sort, filter: _filter!, byDomain: _byDomain);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final now = RepositoryScope.of(context).now();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TabHeader(
          title: '발신자별',
          trailing: PopupMenuButton<Object>(
            tooltip: '정렬과 묶는 기준',
            onSelected: (value) => setState(() {
              if (value is SenderSort) {
                _sort = value;
              } else {
                _byDomain = !_byDomain;
              }
              _senders = _watch();
            }),
            itemBuilder: (context) => [
              for (final entry in _sortLabels.entries)
                CheckedPopupMenuItem<Object>(
                  value: entry.key,
                  checked: entry.key == _sort,
                  child: Text(entry.value),
                ),
              const PopupMenuDivider(),
              CheckedPopupMenuItem<Object>(
                value: 'domain',
                checked: _byDomain,
                child: const Text('도메인으로 묶기'),
              ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.sort, size: 18, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 4),
                  Text(
                    _byDomain
                        ? '${_sortLabels[_sort]!} · 도메인'
                        : _sortLabels[_sort]!,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const FilterBar(),
        Expanded(
          child: StreamBuilder<List<SenderSummary>>(
            stream: _senders,
            builder: (context, snapshot) {
              final senders = snapshot.data;
              if (senders == null) {
                return const Center(child: CircularProgressIndicator());
              }
              if (senders.isEmpty) {
                return EmptyNotice(
                  _filter!.isActive ? '조건에 맞는 메일이 없습니다.' : '받은편지함에 메일이 없습니다.',
                );
              }
              return RefreshIndicator(
                onRefresh: RepositoryScope.of(context).repository.sync,
                child: ListView.separated(
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: senders.length,
                  separatorBuilder: (_, _) => const Divider(indent: 68),
                  itemBuilder: (context, index) {
                    final sender = senders[index];
                    final onSelect = widget.onSelectSender;
                    final picked = widget.selected;
                    Future<List<Message>> load() => RepositoryScope.of(context)
                        .repository
                        .watchMessagesFromSender(
                          sender.email,
                          filter: _filter!,
                          byDomain: sender.isDomain,
                        )
                        .first;
                    return GestureDetector(
                      onSecondaryTapDown: (details) => showGroupMenu(
                        context,
                        details.globalPosition,
                        title: sender.name,
                        count: sender.count,
                        unread: sender.unread,
                        load: load,
                      ),
                      child: ListTile(
                        selected:
                            picked != null &&
                            picked.email == sender.email &&
                            picked.isDomain == sender.isDomain,
                        selectedTileColor: scheme.secondaryContainer,
                        selectedColor: scheme.onSecondaryContainer,
                        leading: SenderAvatar(
                          email: sender.email,
                          name: sender.name,
                          radius: 20,
                        ),
                        title: Text(
                          sender.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: sender.unread > 0
                                ? FontWeight.w700
                                : FontWeight.w400,
                          ),
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              sender.addressLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              '${sender.count}통 · 최근 '
                              '${shortDateLabel(sender.lastReceivedAt, now)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                        isThreeLine: true,
                        trailing: sender.unread > 0
                            ? UnreadBadge(sender.unread)
                            : null,
                        onLongPress: () => showMailActionSheet(
                          context,
                          title: sender.name,
                          count: sender.count,
                          unread: sender.unread,
                          load: load,
                        ),
                        onTap: onSelect != null
                            ? () => onSelect(sender)
                            : () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => SenderDetailScreen(
                                    sender: sender,
                                    filter: _filter!,
                                  ),
                                ),
                              ),
                      ),
                    );
                  },
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
