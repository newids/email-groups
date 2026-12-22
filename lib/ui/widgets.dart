import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/labels.dart';
import 'mail_actions.dart';
import 'message_screen.dart';
import 'pane_scope.dart';
import 'repository_scope.dart';

/// 발신자 이름 첫 글자를 넣은 원형 표시. 색은 주소에서 정해진다.
class SenderAvatar extends StatelessWidget {
  const SenderAvatar({
    super.key,
    required this.email,
    required this.name,
    this.radius = 18,
  });

  final String email;
  final String name;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final hue = (email.hashCode % 360).abs().toDouble();
    final background = HSLColor.fromAHSL(
      1,
      hue,
      0.45,
      dark ? 0.30 : 0.88,
    ).toColor();
    final foreground = HSLColor.fromAHSL(
      1,
      hue,
      0.55,
      dark ? 0.85 : 0.30,
    ).toColor();
    final initial = name.isEmpty ? '?' : name.characters.first.toUpperCase();
    return CircleAvatar(
      radius: radius,
      backgroundColor: background,
      child: Text(
        initial,
        style: TextStyle(
          color: foreground,
          fontSize: radius * 0.85,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// 안 읽은 메일 수를 보여주는 작은 배지.
class UnreadBadge extends StatelessWidget {
  const UnreadBadge(this.count, {super.key});

  final int count;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: scheme.primary,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        '$count',
        style: TextStyle(
          color: scheme.onPrimary,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// 메일 한 통을 보여주는 목록 줄.
class MessageRow extends StatelessWidget {
  const MessageRow({
    super.key,
    required this.message,
    this.showSender = true,
    this.showAvatar = true,
    this.timeOnly = false,
    this.indent = 0,
    this.selected = false,
    this.onTap,
    this.onLongPress,
  });

  final Message message;

  /// 발신자 이름을 첫 줄에 보여줄지 여부. 발신자 묶음 안에서는 끈다.
  final bool showSender;
  final bool showAvatar;

  /// 날짜 묶음 안에서는 시각만 보여준다.
  final bool timeOnly;
  final double indent;

  /// 선택 모드에서 선택된 줄인지.
  final bool selected;

  /// 지정하지 않으면 누를 때 메일을 열고, 길게 누를 때 동작 시트를 띄운다.
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final now = RepositoryScope.of(context).now();
    final at = DateTime.fromMillisecondsSinceEpoch(message.receivedAt);
    final pane = MessageOpenScope.maybeOf(context);
    final isOpen = pane?.openId == message.id;
    final weight = message.isUnread ? FontWeight.w700 : FontWeight.w400;
    final titleColor = message.isUnread
        ? scheme.onSurface
        : scheme.onSurfaceVariant;

    return Material(
      color: selected
          ? scheme.secondaryContainer
          : isOpen
          ? scheme.surfaceContainerHigh
          : Colors.transparent,
      child: InkWell(
        onTap:
            onTap ??
            () {
              // 넓은 화면에서는 오른쪽 구획에, 좁은 화면에서는 새 화면으로 연다.
              if (pane != null) {
                pane.onOpen(message);
              } else {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => MessageScreen(message: message),
                  ),
                );
              }
            },
        onLongPress:
            onLongPress ??
            () => showMailActionSheet(
              context,
              title: message.subject,
              count: 1,
              unread: message.isUnread ? 1 : 0,
              load: () async => [message],
            ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(16 + indent, 10, 16, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (selected) ...[
                Icon(Icons.check_circle, color: scheme.primary, size: 22),
                const SizedBox(width: 12),
              ],
              if (showAvatar) ...[
                SenderAvatar(
                  email: message.senderEmail,
                  name: message.senderName,
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            showSender ? message.senderName : message.subject,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              fontWeight: weight,
                              color: titleColor,
                            ),
                          ),
                        ),
                        if (message.hasAttachment)
                          Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: Icon(
                              Icons.attach_file,
                              size: 15,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        const SizedBox(width: 8),
                        Text(
                          timeOnly ? timeLabel(at) : shortDateLabel(at, now),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: message.isUnread
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                            fontWeight: weight,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    if (showSender)
                      Text(
                        message.subject,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: weight,
                          color: titleColor,
                        ),
                      ),
                    Text(
                      message.snippet,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 내용이 없을 때 화면 가운데에 보여주는 안내.
class EmptyNotice extends StatelessWidget {
  const EmptyNotice(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

/// 탭 화면 상단의 제목 줄.
class TabHeader extends StatelessWidget {
  const TabHeader({super.key, required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: Theme.of(context).textTheme.headlineSmall
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}
