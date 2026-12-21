import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/labels.dart';
import 'repository_scope.dart';
import 'widgets.dart';

/// 메일 한 통의 내용을 보여준다.
class MessageScreen extends StatefulWidget {
  const MessageScreen({super.key, required this.message});

  final Message message;

  @override
  State<MessageScreen> createState() => _MessageScreenState();
}

class _MessageScreenState extends State<MessageScreen> {
  Future<String>? _body;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _body ??= RepositoryScope.of(context).repository.source
        .fetchBody(widget.message.id);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final now = RepositoryScope.of(context).now();
    final message = widget.message;
    final at = DateTime.fromMillisecondsSinceEpoch(message.receivedAt);
    return Scaffold(
      appBar: AppBar(),
      body: ListView(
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
          FutureBuilder<String>(
            future: _body,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Text('본문을 불러오지 못했습니다.\n${snapshot.error}');
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              return SelectableText(
                snapshot.data!,
                style: theme.textTheme.bodyLarge?.copyWith(height: 1.6),
              );
            },
          ),
        ],
      ),
    );
  }
}
