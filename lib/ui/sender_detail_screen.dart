import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/grouping.dart';
import '../domain/labels.dart';
import 'repository_scope.dart';
import 'widgets.dart';

/// 한 발신자가 보낸 메일을 날짜 구분과 함께 보여준다.
class SenderDetailScreen extends StatefulWidget {
  const SenderDetailScreen({super.key, required this.sender});

  final SenderSummary sender;

  @override
  State<SenderDetailScreen> createState() => _SenderDetailScreenState();
}

class _SenderDetailScreenState extends State<SenderDetailScreen> {
  Stream<List<Message>>? _messages;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messages ??= RepositoryScope.of(context).repository
        .watchMessagesFromSender(widget.sender.email);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final now = RepositoryScope.of(context).now();
    final sender = widget.sender;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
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
                    sender.email,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
          ],
        ),
      ),
      body: StreamBuilder<List<Message>>(
        stream: _messages,
        builder: (context, snapshot) {
          final messages = snapshot.data;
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
                    '받은 메일 ${countLabel(messages.length, unread)}',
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
              return MessageRow(
                message: item as Message,
                showSender: false,
                showAvatar: false,
                timeOnly: true,
              );
            },
          );
        },
      ),
    );
  }
}
