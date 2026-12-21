import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/labels.dart';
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
  const SenderTab({super.key});

  @override
  State<SenderTab> createState() => _SenderTabState();
}

class _SenderTabState extends State<SenderTab> {
  SenderSort _sort = SenderSort.recent;
  Stream<List<SenderSummary>>? _senders;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _senders ??= _watch();
  }

  Stream<List<SenderSummary>> _watch() =>
      RepositoryScope.of(context).repository.watchSenderSummaries(_sort);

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
          trailing: PopupMenuButton<SenderSort>(
            tooltip: '정렬 기준',
            initialValue: _sort,
            onSelected: (sort) => setState(() {
              _sort = sort;
              _senders = _watch();
            }),
            itemBuilder: (context) => [
              for (final entry in _sortLabels.entries)
                PopupMenuItem(value: entry.key, child: Text(entry.value)),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.sort, size: 18, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 4),
                  Text(
                    _sortLabels[_sort]!,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: StreamBuilder<List<SenderSummary>>(
            stream: _senders,
            builder: (context, snapshot) {
              final senders = snapshot.data;
              if (senders == null) {
                return const Center(child: CircularProgressIndicator());
              }
              if (senders.isEmpty) {
                return const EmptyNotice('받은편지함에 메일이 없습니다.');
              }
              return RefreshIndicator(
                onRefresh: RepositoryScope.of(context).repository.sync,
                child: ListView.separated(
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: senders.length,
                  separatorBuilder: (_, _) => const Divider(indent: 68),
                  itemBuilder: (context, index) {
                    final sender = senders[index];
                    return ListTile(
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
                      subtitle: Text(
                        '${sender.email}\n${sender.count}통 · 최근 '
                        '${shortDateLabel(sender.lastReceivedAt, now)}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      isThreeLine: true,
                      trailing: sender.unread > 0
                          ? UnreadBadge(sender.unread)
                          : null,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => SenderDetailScreen(sender: sender),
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
